---
paths:
  - "backend/src/Security/**"
  - "backend/tests/Security/**"
  - "frontend/src/*/account/**"
  - "docker/nginx/**"
  - "k8s/base/backend-nginx.conf"
---

# Backend — `Security/User`

> Moved verbatim from `.claude/CLAUDE.md` (#346), section « Architecture › Backend architecture › `Security/User/` ». The index of every rule is at the top of `.claude/CLAUDE.md`. Split by sub-domain in #732 (point 7, procedure of #605): the two parts moved verbatim are listed in « Where the rest of this area went ».

- **`Security/User/`** — the `CpgUser` aggregate. Two creation paths (see ADR 0001): the CLI command
  (`app:user:create`, bootstrap — notably the first `ROLE_SUPER`) and **invitation from the backoffice**
  (`CpgUserInviter`, `POST /api/backoffice/users`). Login identifier is a plain `username`; an `email` **is**
  stored for invited accounts (nullable, unique, `ROLE_SUPER`-only, never exposed before authentication —
  Goal #9 still holds). Invited accounts are created "pending activation" (empty password) and the person sets
  their own password via an emailed link.
  - `Domain/Entity/CpgUser.php` (+ `email`, `invitedAt`, `activatedAt`, `isPendingActivation()`),
    `Domain/Entity/PasswordSetupToken.php` (SHA-256 of the token only, 48h expiry, single-use, FK `ON DELETE CASCADE`),
    `Domain/Repository/{CpgUser,PasswordSetupToken}RepositoryInterface.php` (the DIP boundary — `Application/`
    never depends on Doctrine directly).
    `CpgUser::ROLE_SUPER` is the role reserved for backoffice access, asked through `CpgUser::isSuperAdmin()`
    (stored roles, not the `role_hierarchy`; issue #560 — never an `in_array` on `getRoles()` again);
    `CpgUser::NO_PASSWORD` is the hash of an account without a password, asked through `hasPassword()`;
    `CpgUser::MIN_PASSWORD_LENGTH` /
    `MAX_PASSWORD_LENGTH` are the single source of truth, applied through one compound constraint,
    `Presentation/Validator/PlainPasswordLength`, by the CLI, the backoffice password-change endpoint and the
    public set-password endpoint — never a hand-written `Assert\Length` or `strlen()` (issue #386: the CLI
    counted the minimum in bytes, the API the maximum in characters). The minimum is in **characters**, the
    maximum in **bytes**, the unit the hasher checks (`PasswordHasherInterface::MAX_PASSWORD_LENGTH`, `strlen`):
    counted in characters, a multibyte password passed validation and the hasher turned it into a 500.
    **The login reads `MAX_PASSWORD_LENGTH` as a bound, not as a validation** (issue #588, decided on
    2026-10-13): `OverlongPasswordRefusalListener` compares the submitted password's `strlen()` with it, the
    one `strlen()` the rule above allows, because no account can answer yes past it (see
    `.claude/rules/security-authentication-connexion.md`). Never `PlainPasswordLength` there: its minimum would refuse
    an account whose password was set when the CLI counted the minimum in bytes (#386).
    On both DTOs it sits inside one `Assert\Sequentially([NotBlank, PlainPasswordLength, NotCompromisedPassword])`
    — each constraint only if the previous one passed — so a password already refused never reaches
    api.pwnedpasswords.com: the DTO is validated before the token is read, so any anonymous caller of the
    set-password route could otherwise trigger that outbound call (`PasswordBreachCheckOrderTest` counts them).
    **A fourth entry point cannot skip it** (issue #411): `tests/Security/User/PlainPasswordInputsTest.php`
    (census in `tests/Support/PlainPasswordInputs`) fails on any field of `src/` whose name says "password"
    (`pass(word|wd|phrase)`, `pwd`, `mot_de_passe`, any case, `hash` excluded) and may hold a string unless
    it carries that sequence **alone**; on any such parameter without `#[SensitiveParameter]` (interfaces
    included, and an implementation through its prototype's name since #414 — see
    `.claude/rules/backend-conventions.md`); on any class of `src/` whose file, or the file of a trait it uses
    (#421 — a trait is attributed to the class using it, the only one that can implement the interface or be a
    processor), names a `Symfony\Component\PasswordHasher\`
    type that is not declared in its `HASHERS` with the interface method the password reaches it by; and on any caller of those methods
    that is not a declared entry point (`ENTRY_POINTS`) with what validates it (`VALIDATED_BY`: the API
    Platform resource it is the processor of, which must carry a password field, or the CLI, which must name
    both constraints). The caller census closes the gap of the name census: a field called `$secret` feeding
    `changePassword()` is caught there. A guard rather than a `PlainPassword` value object, settled in #411
    (justification in the test's docblock): the VO would only cover the length — not the breach check nor its
    order —, would write the rule a second time, and its other gain, keeping the value out of stack traces,
    is what `#[SensitiveParameter]` gives. Revisit the day the hashing use cases multiply.
    Domain exceptions: `UsernameAlreadyUsedException`, `EmailAlreadyUsedException`,
    `UnusablePasswordSetupLinkException` (→404, **every** unusable link — see the set-password bullet
    below, issue #362), `CannotModifyOwnRolesException` / `CannotDemoteLastSuperAdminException` (→409),
    `AccountNotAwaitingActivationException` (→409), `AccountInvitationDeliveryException` (→503),
    `PasswordSetupRateLimitExceededException` (→429). **No message quotes a username** (issue #363,
    `CannotDeleteOwnAccount`, `CannotDeleteLastSuperAdmin`, `CannotModifyOwnRoles`,
    `CannotDemoteLastSuperAdmin`, `AccountNotAwaitingActivation`, `UsernameAlreadyUsed`): the kernel and API
    Platform log them (`info`, emitted by preprod's `debug`), and an invitee's username is derived from
    its address. The backoffice frontend reads the status and the `type`, never the `detail`;
    `app:user:create` repeats the username it was given in its own output. The purge reports and prints
    accounts by **UUID** (`PendingInvitationPurgeResult`, the CronJob's output is a pod log), and its
    `ROLE_SUPER` warning carries `userId`.
  - `Domain/Service/UsernameGenerator.php` — derives a free username from the email local part
    (filter to `[a-z0-9_.-]`, cap 60, pad with `user` if < 3, numeric suffix on collision).
  - **The `Application/` use cases**, the account locks, the credentials version, `upgradePassword()`:
    `.claude/rules/security-user-cas-d-usage.md`, split out by #732.
  - **The invitation token**, its Messenger handler, a token whose e-mail did not leave, a superseded
    invitation: `.claude/rules/security-user-invitation.md`, split out by #732.
  - `Infrastructure/` — `Doctrine/{CpgUser,PasswordSetupToken}Repository.php` (sole impls;
    `CpgUserRepository` is also the **loader of the `cpg_users` provider**, `UserLoaderInterface`, issue #418:
    the `entity` provider has no `property` option on purpose — with it, Doctrine's provider threw
    `User "<identifier>" not found.`, which the `security` channel logs at `info` in production, and the tried
    identifier is sometimes a password typed in the wrong field; `loadUserByIdentifier()` throws a
    `UserNotFoundException` whose message quotes nothing. Never put `property: username` back. An
    identifier outside `CpgUser::USERNAME_PATTERN` is refused **without a query**: PostgreSQL reads a text
    parameter as a C string, so `jane\0…` used to load `jane` — a valid login — while `login_throttling`
    counted each suffix apart, and a non-UTF-8 byte failed the query);
    `Messenger/SendAccountInvitationHandler.php` (creates the token — see above — then the `TemplatedEmail`
    `emails/account_invitation.*`, subject + localized strings built here);
    `RateLimiter/SymfonyPasswordSetupRateLimiter.php`;
    `Http/PasswordSetupRateLimitRequestListener.php` (audit C1 — a `kernel.request` listener at priority 15
    that consumes the per-IP quota on **`POST`** for the two exact paths of the flow **before** API Platform
    deserializes or validates anything; consuming it again in the Processor would halve the effective
    quota, so don't) — the 429's `Retry-After` comes from the shared
    `Shared/Infrastructure/Http/RetryAfterListener` (issue #273, see "Errors under `/api`" in `.claude/rules/backoffice-api.md`);
    the API Platform processors.
  - `Presentation/Command/CreateCpgUserCommand.php` (`app:user:create`, `--role` allow-list, password on
    standard input through `--password-stdin` — refused on a terminal, never an option value, issue #386;
    in preprod/prod it runs **only** through `k8s/base/create-user-job.yaml`, never `kubectl exec`, whose
    stderr is the operator's terminal and loses the `user-created` audit line — procedure in `k8s/README.md`,
    « Créer un compte super-administrateur »; the scope of « never `kubectl exec` », and its one read-only
    exception for a human, is in `.claude/rules/deploiement-pipeline.md`, issue #520) and
    `Presentation/Controller/CurrentUserController.php` (`GET /api/me`). Everything else is API Platform
    resources — see `.claude/rules/backoffice-api.md` for the `ROLE_SUPER` ones, plus the two **public** (no auth, no CSRF,
    IP rate-limited) ones of the set-password flow.
  - **A secret never travels in a URL path** (audit A7, T4.1/T4.2). `AccountPasswordSetupValidationResource`
    (`POST /api/account/password-setup/validate` `{token}`) and `AccountPasswordSetupResource`
    (`POST /api/account/password-setup` `{token, password}`) both carry the token **in the body**, both
    answer 204, and both answer identically on failure — missing/blank/over-255 token 422, and **one 404
    for every unusable link** (issue #362, ADR 0001 amended 2026-10-12): unknown, replaced by a resend,
    purged or deleted with its account, expired, already used, or aimed at an account already active all
    get the same status, `type`, `title` and `detail`. One domain exception,
    `UnusablePasswordSetupLinkException`, with a **constant** message (its named constructors `unknown()` /
    `expiredOrAlreadyUsed()` are for the reader only): the `detail` is that message, the `type` derives
    from the status. Until #362, 404 (unknown) and 410 (expired or used) were apart, and since a consumed
    token is kept while a never-activated account is purged at 30 days with its tokens, a 410 past that
    delay meant « this account was activated » — the e-mail also carries the username. What tells the
    cases apart is the audit log (`rejected` / `replayed`), never the response. **Never** give one of them
    its own status, exception or message again; `testEveryUnusableLinkGetsTheSameResponse` (status,
    every header but `Date` and the profiler's, body minus the debug `trace`, seven fates of a link, both
    routes) and `UnusablePasswordSetupLinkExceptionTest` pin it. Accepted limit: the paths do not do quite
    the same work — an unknown or replayed link writes an audit line, a merely expired one none (#356) —,
    a Monolog write under network jitter, with no SQL round trip between them (keep the join below). The frontend reads 404 — and 410, for a backend from
    before #362 during a rollout or after a rollback — as `unusable`; see `.claude/rules/frontend-backoffice.md`.
    They replace `GET|POST /api/account/password-setup/{token}`, removed along with
    `AccountPasswordSetupStatusResource` and `AccountPasswordSetupProvider`; a `GET` cannot carry a secret
    anywhere but its URL, and a URL is written to the nginx sidecar's and the ingress's access logs, a body
    is not. **Never reintroduce a `{token}` in a `uriTemplate`.** Consequences to keep aligned: the two
    paths are listed **exactly** (not as a prefix) in `CsrfCookieRequestSubscriber::EXCLUDED_PATHS` and in
    `PasswordSetupRateLimitRequestListener::RATE_LIMITED_PATHS` — a prefix would silently exempt a future
    sibling route such as `…/password-setup-other`; both have their own justified `PUBLIC_PATHS` entry in
    `ApiRouteExposureTest`; the nginx `pwsetup` zone is `location ^~ /api/account/password-setup` (no
    trailing slash, both confs) so it covers the root path too.
    `AccountPasswordSetupResourceTest` pins the status matrix and the fact that no trailing-slash variant
    is served.

## Where the rest of this area went

| Part | Holds | Read it before… |
|---|---|---|
| `security-user-cas-d-usage.md` | the `Application/` use cases, the account locks (never inside an open transaction), `CpgUser::credentialsVersion`, `upgradePassword()`, the administration under lock | touching a use case of `Security/User/Application`, an account lock, `replacePassword()`, a backoffice user processor |
| `security-user-invitation.md` | the invitation token created by the Messenger handler, what never reaches the mailer's message or the worker's failure, a token whose e-mail did not leave, a superseded invitation | touching `SendAccountInvitationHandler`, `CpgUserInviter`, `PasswordSetupService`, the invitation e-mail, the pending-invitation purge |

What stays here: the aggregate (`Domain/Entity/CpgUser.php`, `UsernameGenerator`), `Infrastructure/`,
`app:user:create`, « A secret never travels in a URL path ».
