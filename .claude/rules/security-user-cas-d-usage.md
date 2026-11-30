---
paths:
  - "backend/src/Security/User/Application/**"
  - "backend/tests/Security/User/Application/**"
  - "backend/src/Security/User/Domain/Entity/CpgUser.php"
  - "backend/src/Security/User/Infrastructure/Doctrine/**"
  - "backend/tests/Security/User/Infrastructure/Doctrine/**"
  - "backend/src/Security/User/Infrastructure/ApiPlatform/**"
  - "backend/src/Security/User/Domain/Exception/ActingAccountNoLongerSuperAdminException.php"
  - "backend/src/Security/User/Domain/Exception/CpgUserNotFoundException.php"
  - "backend/src/Security/User/Domain/Exception/EmailAlreadyUsedException.php"
  - "backend/src/Security/User/Domain/Exception/UsernameAlreadyUsedException.php"
  - "backend/src/Security/User/Domain/Repository/CpgUserRepositoryInterface.php"
  - "backend/src/Shared/Application/DeadlockRetryInterface.php"
  - "backend/src/Shared/Application/Security/AccountMcpConnectionsRevokerInterface.php"
  - "backend/src/Shared/Domain/Exception/InvalidRetentionPeriodException.php"
  - "backend/src/Shared/Domain/ValueObject/RetentionPeriod.php"
  - "backend/src/Shared/Infrastructure/Doctrine/DoctrineDeadlockRetry.php"
  - "backend/src/Shared/Infrastructure/Doctrine/RereadUnderLock.php"
  - "backend/src/Shared/Infrastructure/Doctrine/VanishedEntities.php"
  - "backend/src/Shared/Infrastructure/Lock/PostgresLockedTransaction.php"
  - "backend/src/Mcp/Connection/Application/McpClientAdministrator.php"
  - "backend/tests/Security/User/Fixtures/administer-account.php"
  - "frontend/src/infrastructure/admin/users/HttpAdminUserRepository.ts"
---

# Backend — `Security/User`: the `Application/` use cases, the account locks, the credentials version

> Split out of `.claude/rules/security-user.md` by #732 (48 037 bytes, 1 963 short of
> `tools/check-claude-rules.sh`'s 50 000; procedure of #605), its text moved verbatim. That rule keeps the
> aggregate, `Infrastructure/`, the CLI command and the index. The index of every rule is at the top of
> `.claude/CLAUDE.md`.

  - `Application/` use cases (each with an interface, autowired single-impl):
    `CpgUserRegistrar` (CLI creation, password provided up front) · `CpgUserInviter`
    (`invite(email, Locale)` / `reinvite(user, Locale)`: derives username, creates/marks the pending account,
    then **only** dispatches `SendAccountInvitationMessage`). **Every account creation runs under one lock**
    (issue #364), `Application/UsernameAllocationLockInterface` — adapter
    `Infrastructure/Doctrine/PostgresUsernameAllocationLock`, one transaction-scoped advisory lock for all, its
    wait bounded by the shared skeleton (`Shared/Infrastructure/Lock/PostgresLockedTransaction`, issue #512,
    see `.claude/rules/deploiement-etat-hors-pod.md`) → `UsernameAllocationLockTimeoutException` (500 `critical`):
    `invite()` checks the address, derives the username and saves under it, and dispatches only after its
    commit; `register()` refuses a taken username fast, hashes **outside** (slow), then re-checks and saves under
    it. Two simultaneous invitations of the same local part get `jean` and `jean2` — the second used to fail on
    the username index and be reported as « adresse déjà utilisée ». A new account is saved with
    `CpgUserRepositoryInterface::add()`, never `save()`: a unique violation that still gets through (a writer
    outside the lock, hand-written SQL) is named there by `Infrastructure/Doctrine/CpgUserUniqueViolation`, from
    the **first quoted identifier** of PostgreSQL's message (`"…"`, or `« … »` under a French `lc_messages`) —
    never a search of the whole message, whose `DETAIL` quotes the value — against
    `CpgUser::{EMAIL,USERNAME}_UNIQUE_INDEX`: email → `EmailAlreadyUsedException` (409), username →
    `UsernameAlreadyUsedException::takenMeanwhile()`, **unmapped on purpose** (500 — the frontend reads any 409
    of the invite route as `email-taken`), any other → `UnrecognisedCpgUserUniqueViolationException` (500, names
    the index only). None quotes a value or keeps the violation as `previous` (#356). Pinned by
    `InviteUsernameConcurrencyTest` (real processes, interleaved at the `preFlush`), `InviteUniqueViolationTest`
    (the real PostgreSQL message), `CpgUserUniqueViolationTest` and `PostgresUsernameAllocationLockTest`).
    **No account lock runs inside a transaction already open** (issue #532, the rule #526 set for the
    order-scope lock): nested, `whileAllocating()`'s return would only be a `RELEASE SAVEPOINT`, so `invite()`
    would dispatch before the account is visible — the handler finds none and drops the message without retry,
    an invitation lost silently — and the lock would hold every invitation until the caller's COMMIT;
    `whileLocked()` would keep the row's `FOR UPDATE` and send the link before its token is committed;
    `whileAdministering()` (#551) would log `user-deleted` or `role-changed` for a write the caller's COMMIT
    can still undo. The skeleton refuses before taking anything, `UsernameAllocationLockInsideTransactionException` /
    `AccountLockInsideTransactionException` / `AccountAdministrationLockInsideTransactionException` (`LogicException`,
    unmapped `critical` 500; in the worker, Messenger's
    retries then `failed`; the account ones quote the UUID only). No caller nests (use cases, handler, the two
    commands, processors — API Platform opens no transaction —, no `doctrine_transaction` middleware, the doctrine
    transport commits before handing over the envelope, the whole suite): pinned by the three adapter tests and
    `InviteInsideTransactionTest`. A future use case needing two of these locks takes them one after the other, never
    one inside the other. **Accepted limits**, no caller reaches them (review of #532): a transaction some code
    leaves open on a long-lived connection (the worker) makes every later lock refuse until the process restarts,
    and since the `failure_transport` (`doctrine://default`) writes through that same connection, inside that
    transaction, the messages « sent to failed » vanish with it at the restart — the worker's log (each retry,
    then the rejection, names the exception) is the signal left; a transaction opened in raw SQL is not seen
    (DBAL's count is the judge); only the entry is guarded — an operation opening its own transaction without
    closing it would turn the skeleton's COMMIT into a `RELEASE SAVEPOINT`; an operation catching a
    `ConnectionLost` to raise something else would see that cause masked by the ROLLBACK's
    `NoActiveTransaction` (none catches a database error)
    · `PasswordSetupService` (`validate` / `complete`
    the public flow) · `CpgUserAdministrator` (delete / change-password; a password set from the backoffice on an account still
    pending activation **revokes its unused invitation tokens**, under the account lock — the admin's password
    is authoritative and the link in circulation dies, the useful case when the link is doubtful, decided on
    2026-10-11, issue #460; a new invitation remains possible) · `CpgUserRoleAdministrator`
    (`setSuperAdmin`, idempotent, anti-lockout guards; on demotion `ROLE_TRUSTED` is kept **only if the account
    has an `email`** — nominative grant, ADR 0003 D1, issue #78 pt 3 — a CLI account falls back to the base
    tier; **a demotion that writes a list without `ROLE_TRUSTED` revokes the account's MCP connections** in the
    lock's closure, #650). **Three writers cut an account's MCP connections inside their own lock transaction**
    (#650, through the `Shared` port `AccountMcpConnectionsRevokerInterface`, `Security` naming no class of `Mcp`;
    audited after the COMMIT, `mcp-connection-revoked`): `CpgUserAdministrator::changePassword()` (cause
    `password-changed`), `PasswordSetupService::activate()` **when the link replaces a password** — `hasPassword()`
    read before `setPassword()`, on the account re-read under the lock; a first password is *set*, nothing to revoke —
    and `CpgUserRoleAdministrator::setSuperAdmin()` on the loss of the tier (`trusted-tier-withdrawn`, judged on the
    list it **writes**, never `getRoles()`). A refused revocation undoes the password, the activation or the role.
    `upgradePassword()` (same secret) and `CpgUserRegistrar` revoke nothing; the mechanics and the accepted limits:
    `.claude/rules/mcp-oauth-revocation-personne.md`. **That revocation can still deadlock** with the first exchange of
    a new grant's code (account then connections by id, against a connection then the pair's others; PostgreSQL
    aborts one, both stay atomic, #650 F1): the « no cycle » below is about the advisory key and the account
    row locks alone. **The revocation side is retried once** (S3 of the second review, CR4):
    `Shared/Application/DeadlockRetryInterface::retryOnce(Closure(bool $isRetry): T)`, implemented by
    `Shared/Infrastructure/Doctrine/DoctrineDeadlockRetry` (moved to `Shared` by #652: `Mcp/Connection` uses it too,
    in `McpClientAdministrator::remove()`), **opt-in and never inside the account locks**: a service whose
    operation can be replayed asks for it and replays its **whole** locked transaction — `changePassword()`,
    `setSuperAdmin()`, `PasswordSetupService::complete()` (so `activate()`). The locks do not retry on their own, their
    other callers are not replayable (the invitation handler sends a link, the purge counts what it deletes). Only
    `DeadlockException` (`40P01`) is retried, once; `ManagerRegistry::resetManager()` runs before the second attempt,
    always (#549 closed the EntityManager). The second attempt re-reads the account (`changePassword()`, by id) or the
    token (`complete()`, by hash); `setSuperAdmin()` re-reads nothing (the administration lock re-reads target and
    actor by id); the hash is not recomputed and the audit is written once, after the COMMIT that succeeded. The full
    text, the exchange side that is not retried and the tests: `.claude/rules/mcp-oauth-revocation-personne.md`.
    **`CpgUser::credentialsVersion`** (`cpg_user.credentials_version INT NOT NULL DEFAULT 0`, `#[Ignore]`d by the
    serializer; `Version20261028180000`, fingerprint n° 39 of `verify.sql`; #650, R1 then S1) counts the password
    changes: **two writers**, through `replacePassword($hash)` — `CpgUserAdministrator::changePassword()` and
    `PasswordSetupService::activate()` (a password *set* by a link advances it too, no condition: no session can
    exist for an account without a password) —, the version advanced **in memory with the password inside the
    lock's closure**, on the instance re-read `FOR UPDATE`, never one without the other (an `UPDATE … SET v = v + 1`
    would protect nothing more). **`upgradePassword()` and `setPassword()` advance nothing** (a rehash keeps the
    secret; `CpgUserRegistrar` sets a first password at creation). The JWT carries a copy (`cv`) and the one predicate is
    `claimsAStaleCredentialsVersion(?int)` (equality, an absent claim is 0), which refuses the session on every
    route of the `api` firewall that requires a role (a public
    route serves the request as anonymous, #748 R35) and at the consent
    (`.claude/rules/security-authentication-sessions.md`). The first form dated the change
    (`credentials_changed_at`, `Version20261028160000`); it was never delivered on its own: `Version20261028200000`
    drops it in the same deployment, `hasChangedCredentialsSince()` and the instant argument of `replacePassword()`
    are gone.
    **`upgradePassword()` is an `UPDATE … SET password = :new WHERE id = :id AND password = :old`** (F3): a rehash at
    sign-in no longer restores a password changed in between by the backoffice or a link. The price: a rehash lost when
    the password changed, harmless — the next sign-in rehashes the new one; zero rows is not an error; the instance
    takes the new hash as its original state so a later `flush()` rewrites nothing (rejected: the account lock, a
    transaction and a `FOR UPDATE` for a rare write, plus an Infrastructure → Application dependency).
    `CpgUserRoleAdministrator::setSuperAdmin()` returns a **`RoleChangeOutcome`** (`unchanged()`, `changed(?RevokedAccountMcpConnections)`;
    the closure's body is `writeRole()`), not a tuple read by position. **Both administer under one lock** (issues #551, #552): `Application/AccountAdministrationLockInterface::whileAdministering(target, actingUser, Closure(CpgUser): T)`,
    adapter `Infrastructure/Doctrine/PostgresAccountAdministrationLock` on the shared skeleton (see the
    account lock below), the fifth PostgreSQL lock. The anti-lockout guard « never the last `ROLE_SUPER` »
    used to count then act, with no lock nor transaction: two `ROLE_SUPER` deleting or demoting each other
    each counted two, both writes committed, and none was left — the whole backoffice locked out. Worse, the
    count was `findAll()` filtered in PHP, i.e. the identity map, where the actor (loaded by the `cpg_users`
    provider) and the target (loaded by the API Platform provider) are as the request found them, so a
    lock without an SQL count would have fixed nothing. **Acquisition order, deadlock-free**:
    `pg_advisory_xact_lock(0x55534552 'USER', 0x41444D4E 'ADMN')` — global, since the guard counts every
    account and the two requests of the race touch two different rows; same first key as the username
    allocation lock, its own second key — **then** the actor, re-read by one DQL query with `HINT_REFRESH`
    **without** `FOR UPDATE` (before the target, so a revoked actor gets the same 403 whether its target
    exists or not) **then** the target row `FOR UPDATE` (the same query, which refreshes the provider's
    instance in place and answers `null` when the row is gone, the pattern of the technology row lock,
    #545; both reads are `Shared/Infrastructure/Doctrine/RereadUnderLock::row()`'s since #560, and the skeleton hands
    the re-read target to the operation). No other path takes that advisory key, and the holders of an account row lock
    (`PostgresAccountRowLock`: handler, activation, purge, `changePassword`; `advanceInvitationGeneration()`
    for one `UPDATE`) never wait for it, so no cycle exists; the actor's plain read waits for nothing, and
    is consistent because every demotion or deletion the application does goes through this same advisory
    lock. Accepted price of that order: an administration waiting for a row the handler, the purge or a
    password change holds (milliseconds) holds the advisory lock meanwhile, and every other administration
    queues behind it; both waits are bounded by `lock_timeout` and each has its own factory of the timeout
    exception (`advisoryLockHeld()` / `rowHeld()`), so the log says which one. Under the lock, on the **re-read** target: the idempotent exit of `setSuperAdmin`, then the guard,
    `CpgUserRepositoryInterface::countOtherSuperAdminsAbleToSignIn(target)` — **in SQL**
    (`id <> target AND CAST(roles AS jsonb) @> '["ROLE_SUPER"]' AND password <> :noPassword`, the role and
    `CpgUser::NO_PASSWORD` bound as parameters), never `findAll()` in the identity map; a `ROLE_SUPER` without a
    password (`CpgUser::hasPassword()` false, issue #560: the empty-hash convention is written once, the PHP side
    as `hasPassword()`, the purge's DQL and this SQL binding the constant) does not count, it cannot sign in and keeps no door open; `countByRole()` is gone —, then
    `remove()` / `save()`; the audit line (`user-deleted`, `role-changed`) is written **after** the lock
    returned, after the COMMIT: a logged action is a committed action. The deleted account's instance the
    `user-deleted` line reads (and the purge's `user-purged`) is remembered by `VanishedEntities`' `postRemove`
    listener (#557): reading it is harmless, re-saving it would be refused, and nothing re-persists it.
    **A target whose row vanished between
    the provider and the lock is a 404** (`CpgUserNotFoundException`, already mapped), its stale instance
    detached through `RereadUnderLock` (#548, #560), and no audit line: that is the loser of two
    `DELETE` of the same account, or a `PUT …/roles` on an account the purge just took (#552 — Doctrine never
    reads the row count of its `DELETE`/`UPDATE`, so both answered 204 and wrote a line for a row already gone).
    Purge against admin deletion: the loser gets the 404 on the admin side, « already deleted » (skipped) on
    the purge side, which catches `CpgUserNotFoundException` under its own lock. **The actor is re-read too**
    (decided on 2026-10-12): deleted or no longer `ROLE_SUPER` when the lock is taken →
    `ActingAccountNoLongerSuperAdminException` (403 `/errors/acting-account-no-longer-super`, `log_level: info`,
    two constant messages, `deletedMeanwhile()` / `demotedMeanwhile()`, quoting nothing — same status and `type`, the kernel log tells the two cases apart), nothing written, nothing logged by the use case — the next request would get the
    firewall's 403 anyway, since the `api` firewall reloads the account on every request; this closes the
    authorization TOCTOU (a request in flight while its actor is demoted) **for these two operations only**:
    every other backoffice endpoint keeps the window of one request in flight, an accepted limit. The
    frontend reads that 403 as a generic error on the users page (`HttpAdminUserRepository` maps 404/409/422
    only). Consequence: through HTTP the 409 « last super admin » is unreachable by construction (the actor
    is a signed-in `ROLE_SUPER` other than the target, so at least one remains), as the resource test already
    noted; the guard stays for any other caller. Timeout on the advisory lock or the row →
    `AccountAdministrationLockTimeoutException` (named, unmapped `critical` 500, the UUID only), nested →
    `AccountAdministrationLockInsideTransactionException`. **Accepted limits**: a writer outside the lock
    (hand-written SQL, a future use case that forgets it) is not serialized nor counted consistently — the
    guard is a net, not a constraint; no database trigger refuses a COMMIT leaving zero `ROLE_SUPER` (roles are
    JSON, rejected as too costly for the gain). **Recovery when no `ROLE_SUPER` is left**: `app:user:create
    --role ROLE_SUPER` through the Job `k8s/base/create-user-job.yaml` and `tools/run-job.sh` (`k8s/README.md`
    « Créer un compte super-administrateur »), **never `kubectl exec`** (the `user-created` audit line would be
    lost — see `Presentation/Command` below). Pinned by `AccountAdministrationConcurrencyTest` (real processes
    interleaved at the `preFlush`, child `Fixtures/administer-account.php`: cross demotion, cross deletion),
    `AccountAdministrationStaleStateTest` (the 404 without audit line, the actor demoted or deleted in SQL),
    `PostgresAccountAdministrationLockTest` (both timeouts, nesting, vanished target and actor, refused COMMIT)
    and `CpgUserRepositoryTest` (the count reads the database, not the identity map) · `PendingInvitationPurger` (deletes accounts whose password hash is still empty — the literal
    definition of "never activated", issue #238, so a password set for the person from the backoffice
    exempts the account — invited more than N days ago, 30 by default, never a `ROLE_SUPER` one;
    `app:user:purge-pending-invitations`, daily in the housekeeping CronJob, `--dry-run` for a hand run;
    retention ≥ 1 day, `RetentionPeriod::thresholdAtLeastOneDayBefore()` (the floor shared with the MCP purge since
    lot C of #649's reviews: one calendar day of the clock's zone, `InvalidRetentionPeriodException::shorterThanOneDay()`)
    → exit 2, a shorter one would otherwise purge nearly every pending account in one manual run; the purger takes
    a `RetentionPeriod`, never a bare `DateInterval`, so a negative or zero one cannot reach it; `--older-than` is read through `Shared/Domain/ValueObject/RetentionPeriod`,
    like the contact purge (#710: calendar days, elapsed hours, a date or a misread number refused), never
    `createFromDateString()` directly; each deletion runs under the account lock, `AccountLockInterface`,
    and re-checks the criteria on the re-read account — a resend, an activation or a password set from the
    backoffice committed after the list was read spares it, an account already deleted is ignored, issue #459;
    `--dry-run` writes nothing and takes no lock) · `PasswordSetupRateLimiterInterface` (calqued on the
    Contact rate limiter). Presenters: `CpgUserPresenter` (`/api/me`), `CpgUserAdminPresenter`
    (backoffice list — `id`, `username`, `email`, `roles`, `status`).
