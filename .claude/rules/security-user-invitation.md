---
paths:
  - "backend/src/Security/User/Infrastructure/Messenger/**"
  - "backend/tests/Security/User/Infrastructure/Messenger/**"
  - "backend/src/Security/User/Application/Message/**"
  - "backend/tests/Security/User/Application/Message/**"
  - "backend/src/Security/User/Application/CpgUserInviter*.php"
  - "backend/src/Security/User/Application/PasswordSetup*.php"
  - "backend/src/Security/User/Application/PendingInvitation*.php"
  - "backend/src/Security/User/Domain/Entity/PasswordSetupToken.php"
  - "backend/src/Security/User/Infrastructure/Doctrine/PasswordSetupTokenRepository.php"
  - "backend/templates/emails/account_invitation.*"
  - "backend/tests/Security/User/Application/*Invit*Test.php"
  - "backend/tests/Security/User/Application/PasswordSetup*Test.php"
  - "frontend/src/*/account/**"
  - "backend/src/Security/User/Application/AccountLockInterface.php"
  - "backend/src/Security/User/Application/CpgUserAdministrator.php"
  - "backend/src/Security/User/Application/CpgUserRegistrar.php"
  - "backend/src/Security/User/Domain/Entity/CpgUser.php"
  - "backend/src/Security/User/Domain/Exception/AccountInvitationDeliveryException.php"
  - "backend/src/Security/User/Domain/Exception/AccountNotAwaitingActivationException.php"
  - "backend/src/Security/User/Domain/Exception/CpgUserNotFoundException.php"
  - "backend/src/Security/User/Domain/Exception/InvitationQueueUnavailableException.php"
  - "backend/src/Security/User/Domain/Repository/CpgUserRepositoryInterface.php"
  - "backend/src/Security/User/Domain/ValueObject/TokenClaim.php"
  - "backend/src/Security/User/Infrastructure/Doctrine/AccountLockOnUnmanagedAccountException.php"
  - "backend/src/Security/User/Infrastructure/Doctrine/AccountLockTimeoutException.php"
  - "backend/src/Security/User/Infrastructure/Doctrine/PostgresAccountRowLock.php"
  - "backend/src/Shared/Infrastructure/Doctrine/RereadUnderLock.php"
  - "backend/src/Shared/Infrastructure/Doctrine/VanishedEntities.php"
  - "backend/src/Shared/Infrastructure/Lock/PostgresLockedTransaction.php"
  - "backend/src/Shared/Infrastructure/Mailer/MailerSendingFailure.php"
  - "backend/tests/Security/User/Application/ReinviteConcurrencyTest.php"
  - "backend/tests/Security/User/Infrastructure/Doctrine/PostgresAccountRowLockTest.php"
  - "backend/tests/Security/User/Infrastructure/Doctrine/PostgresUsernameAllocationLockTest.php"
  - "backend/tests/Security/User/Fixtures/reinvite-account.php"
  - "backend/tests/Security/User/Fixtures/run-invitation-handler.php"
  - "backend/tests/Shared/Infrastructure/Messenger/SendEmailMessageStaysSynchronousTest.php"
  - "backend/tests/Support/EnvironmentConfigKernel.php"
  - "k8s/base/messenger-failed-remove-job.yaml"
---

# Backend — `Security/User`: the invitation token, its Messenger handler, the e-mail that did not leave

> Split out of `.claude/rules/security-user.md` by #732 (procedure of #605), its text moved verbatim. That
> rule keeps the aggregate, `Infrastructure/`, the CLI command and the index. The index of every rule is at
> the top of `.claude/CLAUDE.md`.

  - **The invitation token is created by the Messenger handler, never by the use case** (audit C2):
    `SendAccountInvitationMessage` carries `{userId, locale, invitationGeneration}` and nothing else, so a message parked in the
    doctrine `failure_transport` (SMTP down…) exposes no usable secret. `SendAccountInvitationHandler` reloads
    the user (missing or already activated → `logger->warning` + return, no retry), then in a single
    `wrapInTransaction` purges the previous `PasswordSetupToken` and issues a fresh one. Keep it that way: do
    not move token creation back up into `CpgUserInviter`, and never add a secret to the message.
    **Nor in the mailer's own message** (issue #426): `Symfony\Component\Mailer\Messenger\SendEmailMessage`
    is routed to **no** transport, `sync` included, so `send()` handles it synchronously. Routed to `async`,
    the e-mail would leave **unrendered** — its context holds the set-password URL and its clear token —
    into RabbitMQ, then the `failure_transport`; and `send()` would return at enqueueing, so neither #419's
    conversion nor #425's removal would ever see the failure. `tests/Shared/Infrastructure/Messenger/SendEmailMessageStaysSynchronousTest.php`
    reads the declared `framework.messenger.routing` of **every** allowed environment (`EnvironmentConfigKernel`,
    preprod and prod run `prod`) and matches it as Messenger does (`HandlersLocator::listTypes()`: class,
    parents, interfaces, namespace wildcards, `*`), plus the compiled senders locator of `test`; its
    fixture project proves each form is caught.
    **Nor in the worker's failure** (issue #419): the template is rendered inside `mailer->send()`, after
    the token is valid — first on the "queued" `MessageEvent` `Mailer` dispatches before its bus
    (`MessageListener` renders regardless of `isQueued()`, so a broken template fails **bare**), then in the
    transport behind the bus (wrapped in a `HandlerFailedException`) — and a Twig message can quote a
    context value (`Key "…/set-password#<token>" … does not exist`). The worker's `ErrorDetailsStamp`
    keeps the message, the whole `previous` chain and each one's `traceAsString` (it empties the
    structured trace only; string arguments are cut at `zend.exception_string_param_max_len`, absent when
    `zend.exception_ignore_args` is on) into the `failure_transport`, and the retry listener logs the
    message on every attempt — prod included. So **any** failure of building the e-mail (an `Address`
    Mime refuses, which it quotes — #356) or of `send()` becomes `AccountInvitationDeliveryException` —
    `becauseTransportFailed()` (class + code) or `becauseSendingFailed()` (type plus `<template>:<line>`
    for a Twig error, `<file basename>:<line>` otherwise, described from the innermost exception of nested
    `HandlerFailedException`s by `Shared/Infrastructure/Mailer/MailerSendingFailure`, shared with the contact
    handler since #427) —, never with a `previous`, never quoting the original message. Retry
    is unchanged in this wiring: neither the replaced exception nor this one is (un)recoverable, the
    transport's strategy applies; one bare from `send()` would lose that effect (none exists).
    `SendAccountInvitationHandlerTest` drives the real mailer chain (transport, bus, dispatcher,
    `MessageListener`, `BodyRenderer`, Twig), checks the serialized stamp and the logged failure for the
    token with verbose trace settings, checks that each leaking case did quote it before conversion, and
    runs the real retry listener.
    **A token whose e-mail did not leave does not stay valid** (issue #425): on any failure of building or
    sending the e-mail, the handler removes **its own** token (`remove($token)`, a DQL `DELETE` by id that
    depends neither on the unit of work nor on a global `flush()`) first, then converts the failure, and the
    Messenger retry issues a fresh one. Never `deleteForUser()` there: a second consumer (a hand-run
    `messenger:consume failed` while the worker runs) may already have purged this token and sent its own.
    A failed removal never replaces the delivery exception (the retry strategy reads it): it is logged
    `error` with `exceptionClass`, `userId` and `tokenId` only — a Doctrine message can quote the digest,
    the id is no secret and lets an operator revoke that token alone — and the token then lives until the
    next successful send purges it, or until it expires. A removal that took the row detaches the token
    through `VanishedEntities::deleteById()` (#569, #560): left managed, a later change and `save()` would have
    sent an `UPDATE` touching no row; its re-save is now refused (see `.claude/rules/portfolio-ordre-ecritures.md`).
    Accepted limits, settled in the review of #425:
    a transport exception does not prove the e-mail stayed home (lost response after acceptance, SMTP
    reconnection failing after the `250`), so a received link can be dead — the retry sends another; a
    **resend during an outage** leaves the account with no valid link until a retry succeeds, since the
    transaction purged the previous link before sending (kept on purpose: one active token at a time, and
    a resent link is often lost or doubtful); an asynchronous bounce after the provider accepted the
    message is out of reach (only a TEM events webhook would close it).
    `SendAccountInvitationDeliveryFailureTest` reads the table on the real `_test` database.
    **A message of a superseded invitation is dropped** (issue #434): `CpgUser::$invitationGeneration`
    (`invitation_generation`, default 0) is advanced by every `markInvited()`, and the message carries the
    generation it serves. When `CpgUser::wasReinvitedSince($message->invitationGeneration)` — the account's
    generation is **higher** —, the handler logs a `warning` and returns without retry: a delayed retry,
    or a message replayed from the `failure_transport` days later, would otherwise purge the token of a
    resend already delivered. A counter rather than the instant, chosen in the review of #434: an instant
    compared at the second missed two resends in the same second, and `invited_at` was then a wall time
    with no offset (see the timestamp rule in `.claude/rules/backend-architecture.md`). A message **ahead**
    of the stored generation (a resend not committed yet when the worker reads it) is processed: the last
    message is never lost. `PhpSerializer` never calls the constructor, so `__unserialize()` checks the
    shape: a malformed message (missing or mistyped field, invalid UUID or locale, a generation below 1,
    which `CpgUserInviter` never sends) throws `MalformedAccountInvitationMessageException`: a decoding
    failure, which follows the transport's retries then the `failure_transport` without ever reaching the
    handler (`InvitationEnvelopeDecodingTest`, through the container's serializer). The `C:` (Serializable)
    form bypasses `__unserialize()` — PHP returns the message with its `readonly` properties uninitialised
    and only an `E_WARNING` —: what refuses it is `PhpSerializer::safelyUnserialize()`'s error handler, a
    Symfony detail no code of ours writes, pinned by the same test (issue #465). **A message without a
    generation is refused too** (issue #448): the format queued before #434 was tolerated through v0.23.0,
    then refused once production's queues were checked empty of it. Only the code of v0.22.0 or earlier
    writes it — redeploying such an image, or a consumer still running it. Its refusal has its own
    factory, `withoutGeneration()`, whose message tells the two cases apart in `failed` (a resend to
    do, not a tampered queue to investigate) and quotes no value. **What to do with one**: read
    `messenger:failed:show <id> -vv` for its `userId` — only `-vv` shows it (in the raw body), measured
    for #521, hence a human `kubectl exec` whose output stays on the terminal, never a Job —, resend the
    invitation from the backoffice, then `messenger:failed:remove <id>` through
    `k8s/base/messenger-failed-remove-job.yaml` (`k8s/README.md` « File d'échec Messenger »). Never
    `messenger:failed:retry` it: it fails to decode again, every
    time — at best it comes back to `failed` after the retries, at worst the entry is dropped and the
    `userId` to resend with it (not measured: `SendFailedMessageToFailureTransportListener` declines
    to send a message back to the failure transport it came from, in some cases).
    `SendAccountInvitationStaleMessageTest` replays the issue's scenario with the real `CpgUserInviter` on
    the `_test` database. **Concurrency, per account** (issue #435): `reinvite()` advances the generation
    in the database in one statement (`CpgUserRepositoryInterface::advanceInvitationGeneration()`, an
    `UPDATE … SET invitation_generation = invitation_generation + 1 … RETURNING`) and the entity takes the
    returned value (`CpgUser::markReinvited()`), so two concurrent resends (two FPM workers on a double
    click) publish two distinct generations — advanced in memory then written as an absolute value, both
    got N+1. The same statement carries the "pending activation" condition (an account activated
    meanwhile → `AccountNotAwaitingActivationException`, 409; deleted → `CpgUserNotFoundException`, 404), and
    the repository gives the unit of work the written values as original state — otherwise a later
    `flush()` rewrote the entity's generation as an absolute value over a concurrent resend. **One account
    lock for the handler and the activation** (issues #435, #458): `Application/AccountLockInterface::whileLocked()`,
    adapter `Infrastructure/Doctrine/PostgresAccountRowLock` — on the skeleton of the five PostgreSQL locks,
    `Shared/Infrastructure/Lock/PostgresLockedTransaction` (issue #512: a hand-made transaction, so that a
    refusal inside does not close the EntityManager and a refused COMMIT surfaces as the database's error —
    `Connection::transactional()`, used until #512, masked it behind « There is no active transaction »;
    **a COMMIT the database refuses closes the EntityManager**, issue #547, as the order-scope lock did since
    #502 — the skeleton does it for both account locks: an operation's `flush()` had succeeded at the
    savepoint, so the UnitOfWork held as written an account, an e-mail or a token the refusal had just rolled
    back; a **new** read re-reads the database (an instance the caller already holds keeps the refused values,
    detached), an ORM write fails with `EntityManagerClosed`; these tables have no deferred constraint, so only
    a session lost at the COMMIT gets there; no caller goes on after it — the handler, the purge and the
    activation catch `CpgUserNotFoundException` only, thrown before any write, and `CpgUserAdministrator`,
    `CpgUserInviter` and `CpgUserRegistrar` catch nothing from the lock —, a worker gets a fresh manager at the
    next message, a command stops. In the skeleton rather than per adapter, so that no lock can forget it (like
    `onNested`, #532); a `CommitFailedRollbackOnly`, which no caller can cause, leaves it open (the scope of
    #502); `PostgresAccountRowLockTest` and `PostgresUsernameAllocationLockTest` pin it; **an exception the
    operation throws after a written `flush()` closes it as well** (issue #549, the skeleton again): the
    activation and `changePassword()` run a DQL `DELETE` after their `save()`s, and a database error there
    left the manager holding an account « activated » that the ROLLBACK had undone — a refusal thrown
    before any write (`CpgUserNotFoundException` at the acquisition, « already activated ») still leaves it
    open, which is what lets the handler and the purge carry on (`PostgresAccountRowLockTest` pins a database
    error after a write and a refusal before any, `PostgresUsernameAllocationLockTest` both sides of a
    refusal); a
    `lock_timeout` of 5 s when the session has none, the console having no FPM `PGOPTIONS`), **one** query,
    `RereadUnderLock::row(…, forUpdate: true)` (issue #560), that locks the row, says whether it still exists and
    refreshes the account in place, handed to the operation (`refresh()` on a deleted row raises nothing, and the
    token insert then failed on the foreign key) → `CpgUserNotFoundException`, the stale instance **detached** and
    its re-save refused (#548). Until #560 it was a `SELECT 1 … FOR UPDATE` then `refresh()`: two queries, and the
    vanished account stayed managed — a change then a `save()` would have sent an `UPDATE` touching no row, lost in
    silence (no caller did; `PostgresAccountRowLockTest` pins the detachment, red before). The operation receives
    the caller's own instance, refreshed; an instance the EntityManager does not manage is refused before anything
    is locked (`AccountLockOnUnmanagedAccountException`, unmapped `critical` 500: the re-read would hand the
    operation another instance while the caller kept its stale one — `refresh()` already threw there before #560). Order for every operation: **the account,
    then its tokens**, or the two deadlock. The handler re-checks activation and generation under it before
    `deleteForUser()` — in `READ COMMITTED` a second consumer's purge did not see the first one's
    uncommitted token, and two tokens stayed usable —; a deleted, activated or resent account drops the
    message (`warning` "constaté sous verrou"). `PasswordSetupService::complete()` hashes **outside** the
    lock (slow), then under it refuses an account already activated (`replayed`), claims the token,
    activates, and **purges the account's unused tokens** (`deleteUnusedForUser()`; the consumed one stays,
    so a replay is still logged `replayed`, not `rejected` — the response is the same either way, #362). The purge alone guarantees no usable token on an
    activated account; the lock adds that a concurrent handler waits instead of deleting the claimed token —
    without it, the link's replay passed for an unknown link and the audit lost `replayed`. `claim()` says why it failed
    (`Domain/ValueObject/TokenClaim`: `Claimed`, `AlreadyUsed`, `Expired`, `Gone`, read back on the table):
    only `AlreadyUsed` is a `replayed`; `Expired` is no event; `Gone` — a resend replaced the token while
    the password was being hashed, or the account was deleted — is an unknown link (`rejected`), never
    a replay. `validate()` refuses a still-usable link of an account already active (`replayed`, a token
    left over from before #458), as `complete()` does under the lock. The removal of an undelivered token
    (#425, `remove()`) never takes a consumed one (`used_at IS NULL`): the e-mail may have left despite the
    error and the person activated meanwhile. A lock held past `lock_timeout` raises
    `Infrastructure/Doctrine/AccountLockTimeoutException` (SQLSTATE `55P03`, named, unmapped: a `critical`
    500, like the order-scope lock of #389; the worker's Messenger retry takes over).
    The operation receives the account as re-read under the lock (`Closure(CpgUser)`): read that one, never
    a state from before the lock. Pinned by three real-process tests — `ReinviteConcurrencyTest`,
    `SendAccountInvitationConcurrencyTest` (interleaved at the `postFlush`) and
    `PasswordSetupActivationConcurrencyTest` (at the `preFlush`), like `ContributionOrderConcurrencyTest`,
    child scripts under `tests/Security/User/Fixtures/` — and `PostgresAccountRowLockTest`.
    Accepted limits:
    if `reinvite()` saves the new generation but its dispatch fails (broker down, refusal or missing ack,
    #479 — the admin gets a 503 `InvitationQueueUnavailableException`, issue #485, no audit entry), a
    pending retry of the previous invitation is dropped too, until the admin resends. **A first invitation
    that cannot be queued is undone** (#485): `invite()` removes the account it has just saved, so the
    admin retries without an « adresse déjà utilisée » 409 and the log announces no invitation that never
    left — by `removePendingInvitation()`, a DQL `DELETE` by id that never touches an account activated
    meanwhile and needs neither the unit of work nor a global `flush()` (the #425 rule), and detaches the account
    it took through `VanishedEntities::deleteById()` (#569, #560, an account spared stays managed); were the message
    stored anyway (a lost ack), the handler finds no account, logs a `warning` and stops without retry —
    or, had it run before the removal, its link is dead (the token leaves with the account) and the admin
    resends; a failure of that removal surfaces as itself (a `critical` 500), the account left pending; an **old worker**
    cannot decode a message carrying the generation (`Cannot create dynamic property`) — during a rollout,
    a new API pod can publish before the `Recreate` worker is replaced, and after a rollback every new
    message is concerned —: it goes to `failed` with its raw body and replays once the new code runs, so
    read `messenger:failed:show` after a release or a rollback (`k8s/README.md` « File d'échec Messenger »).
