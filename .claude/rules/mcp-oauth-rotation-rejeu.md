---
paths:
  - "backend/src/Mcp/Connection/Application/TokenEndpoint*.php"
  - "backend/src/Mcp/Connection/Application/ReplayProofInterface.php"
  - "backend/src/Mcp/Connection/Application/RevocationEndpointInterface.php"
  - "backend/src/Mcp/Connection/Application/McpConnectionRevoker*.php"
  - "backend/src/Mcp/Connection/Domain/Exception/CompromisedMcpConnectionException.php"
  - "backend/src/Mcp/Connection/Infrastructure/League/**"
  - "backend/src/Mcp/Connection/Infrastructure/Doctrine/Mcp*TokenRepository.php"
  - "backend/src/Mcp/Connection/Infrastructure/Doctrine/McpAuthorizationCodeRepository.php"
  - "backend/src/Mcp/Connection/Presentation/Controller/TokenController.php"
  - "backend/src/Mcp/Connection/Presentation/Controller/RevocationController.php"
  - "backend/tests/Mcp/Connection/CodeReplayTest.php"
  - "backend/tests/Mcp/Connection/RefreshRotationTest.php"
  - "backend/tests/Mcp/Connection/RevocationEndpoint*Test.php"
  - "backend/tests/Mcp/Connection/Presentation/Controller/TokenControllerTest.php"
  - "backend/tests/Mcp/Connection/Presentation/Controller/RevocationControllerTest.php"
  - "backend/tests/Mcp/Connection/Infrastructure/League/**"
  - "backend/src/Mcp/Connection/Application/FormEncodedRequest.php"
  - "backend/src/Mcp/Connection/Application/GrantRefusalAuditInterface.php"
  - "backend/src/Mcp/Connection/Domain/Entity/McpClient.php"
  - "backend/src/Mcp/Connection/Domain/Entity/McpConnection.php"
  - "backend/src/Mcp/Connection/Domain/Exception/AuthorizationCodeReplayedException.php"
  - "backend/src/Mcp/Connection/Domain/Exception/RotatedRefreshTokenReusedException.php"
  - "backend/src/Mcp/Connection/Domain/Repository/McpConnectionRepositoryInterface.php"
  - "backend/src/Mcp/Connection/Domain/Repository/McpRefreshTokenRepositoryInterface.php"
  - "backend/src/Shared/Infrastructure/Doctrine/RereadUnderLock.php"
  - "backend/tests/Mcp/Connection/Domain/Exception/CompromisedMcpConnectionExceptionTest.php"
  - "backend/tests/Mcp/Connection/GrantRefusalAuditTest.php"
  - "backend/tests/Mcp/Connection/Infrastructure/Doctrine/McpRefreshTokenRepositoryTest.php"
  - "backend/tests/Mcp/Connection/McpConnectionPurgeLockOrderTest.php"
  - "backend/tests/Mcp/Connection/OAuthFlowTest.php"
  - "backend/tests/Mcp/Connection/TokenEndpointConcurrencyTest.php"
---

# Backend — `Mcp/Connection`: rotation, replay and token revocation, judged under the connection's lock (#649)

> Decisions: `docs/adr/0006-serveur-mcp.md`, D3 and D6; spec `.claude/specs/archive/2026-12-01-0007-mcp-server/0007-mcp-server.md`, phase 2
> (issue #649, tasks 3, 4 and 6). Split out of `.claude/rules/mcp-oauth-cycle-de-vie.md` by #732 (49 422
> bytes, 578 short of `tools/check-claude-rules.sh`'s 50 000; procedure of #605), its text moved verbatim.
> That rule keeps the durations, the expiry, the revocation and its cause, the superseding grant and the
> accepted limits. The index of every rule is at the top of `.claude/CLAUDE.md`.

- **The refresh is judged under the lock of its connection** (task 3 of #649, `Infrastructure/League/RefreshTokenRepository::isRefreshTokenRevoked()`
  — league's name; what it judges is everything that makes a refresh token unacceptable). League calls it from
  `validateOldRefreshToken()`, inside `TokenEndpoint`'s transaction, **after** binding the token to the client
  (« Token is not linked to client »: a refresh token presented under another `client_id` never reaches this
  repository, so it never revokes its real client's connection —
  `RefreshRotationTest::testARefreshTokenPresentedByAnotherClientLeavesTheConnectionAlone`) and after its own
  `expire_time < time()` check, kept as a second net. **Steps one to five are the code's too, written once**
  (lot C of the reviews): `Infrastructure/League/TokenUnderConnectionLock::judge($found, $reread, $compromised)`
  — the token found by the caller, its re-read and its compromise passed as closures — returns the locked
  connection and the re-read token (`LockedToken`) or `null` for dead; each repository keeps its own lookup, re-read
  and exception, and the refresh its later steps. In order: the token by its hash (unknown → dead); **its
  connection re-read `FOR UPDATE`** through `McpConnectionRepositoryInterface::lockForUpdate()` —
  `RereadUnderLock::row(…, forUpdate: true)`, the project's one re-read under a lock, held until the COMMIT or
  ROLLBACK, bounded by FPM's `lock_timeout=5s` (gone → dead) —; **the token re-read under the lock**
  (`McpRefreshTokenRepositoryInterface::rereadUnderConnectionLock($id)`, and the code repository's twin —
  `RereadUnderLock::row(…, forUpdate: false)` since lot B of the reviews, the lock being the connection's: `HINT_REFRESH`,
  without which Doctrine hands back the managed instance unrefreshed, and a rotation a concurrent request committed
  during the wait would stay unseen; a token purged during the wait comes back `null`, its stale instance detached
  (#560), and the judgement says dead. `findOneByHash()` carries **no** `HINT_REFRESH` any more on those two
  repositories: the re-read under a lock is written once, in `RereadUnderLock`, never a copy
  (`.claude/rules/backend-architecture.md`). The sequential tests cannot tell — measured: `forUpdate: false` leaves every one of them green —,
  `TokenEndpointConcurrencyTest::testTwoSimultaneousRefreshesOfOneTokenRevokeTheConnection` can (task 5: two real
  processes present one refresh token, the second released at the first's first flush — the last use, written
  under the lock — and blocked on the `FOR UPDATE` until the COMMIT; it must then be refused « Token has been
  revoked », the connection revoked `refresh-token-reuse`, one new pair in rows; under the mutation it is served a
  second pair, red, see `.claude/rules/backend-tests.md`, « Concurrency tests »)); the connection revoked →
  dead, no second revocation, no audit; **the token
  revoked on an active connection → `RotatedRefreshTokenReusedException`** (a `CompromisedMcpConnectionException`,
  `Domain/Exception`: `connectionId()`, `revocationCause()`, a constant message, never the token), judged
  **before** the deadlines so that a rotated token coming back on an expired, not yet purged connection is a reuse
  too (`testAReusedTokenOnAnExpiredConnectionIsStillAReuse`); the token past its `expiresAt` (`<= now`, exclusive
  like the access token's), the connection past `isExpiredAt()`, the account below the trusted tier → dead, **nothing
  written**: a client refreshing in a loop accumulates no token row (`testAnExpiredConnectionCannotRefresh`,
  `testAConnectionPastItsMaximumCannotRefresh`, `testAnAccountNoLongerTrustedCannotRefresh` count the rows before
  and after; the connection is not revoked, the purge will mark it); else `McpConnection::recordUseAt($now)` and
  `save()` when it wrote. **Every judgement reads `ClockInterface::now()`** (Paris), the token's expiry included:
  the answer to the « two clocks » review — league's `time()` is a second net, identical in production, never the
  judge here (`LeagueRepositoriesTest::testARefreshTokenExpiryIsJudgedOnTheApplicationClock`: a token still valid
  for `time()`, dead for a `MockClock` at its deadline, alive one second before).
- **A compromised connection is revoked after the ROLLBACK, by the token endpoint.** The exception leaves league
  through `wrapInTransaction()`, which rolls back (nothing of the exchange survives: no token issued, the old pair
  still unrevoked in rows, the last use unwritten) and closes the EntityManager; `TokenEndpoint::respond()` catches
  `CompromisedMcpConnectionException` **outside** the transaction and — for every `RotatedRefreshTokenReusedException`,
  for an `AuthorizationCodeReplayedException` only when `ReplayProofInterface` proves the PKCE verifier's possession
  (#726, « A replayed code is judged under the same lock »; unproven, it audits `replay-unproven` and throws the same
  refusal, revoking nothing) — calls `McpConnectionRevokerInterface::revoke($compromise)`
  (native SQL, works on the closed manager; the audit line `mcp-connection-revoked` with `cause`), then throws
  league's own refusal word for word, chosen by the exception's **type** in one `match` (lot C of the reviews: no
  arm left for the causes that never arise there) — `RotatedRefreshTokenReusedException` →
  `invalidRefreshToken('Token has been revoked')`, `AuthorizationCodeReplayedException` → `invalidGrant('Authorization
  code has been revoked')`; the parent is `@phpstan-sealed` on those two, so PHPStan judges the `match`
  exhaustive (an arm removed: `match.unhandled`, measured) —: an attacker learns nothing the refusal did not say
  before. **Accepted, documented, never worked around**: a client
  that replays its refresh after a lost answer (the network cut after the COMMIT) presents a rotated token, loses
  its connection and must reconnect — the price OAuth 2.1's rotation accepts
  (`RefreshRotationTest::testReusingARotatedRefreshTokenRevokesTheConnection`, which also reads the audit line:
  `userId`, `connectionId`, the public `clientId`, `cause`, no token value). Revoking the connection leaves its
  token rows as they are (decision 6): `OAuthFlowTest` sees the successor still unrevoked in rows and worthless at
  the endpoint.
- **Revoking a refresh token at the revocation endpoint revokes its connection** (task 6 of #649, decision 3: RFC
  7009 §2.1 — revoking a refresh token may revoke the whole authorization it carries), cause `client`.
  `LeagueRevocationEndpoint::revokeRefreshToken()` revokes the connection, through `revokeActive()`, the token and its
  access token in **one transaction**, which returns the `?RevokedConnection`; the audit line is written after the
  COMMIT, only when this revocation took effect (a connection already revoked keeps its first instant, cause and
  line). The access token's hash is read **before** the transaction, on the instance
  `McpRefreshTokenRepository::findOneByHash()` loads with the refresh token (a `leftJoin`, lot C of the reviews): left a
  lazy proxy, it was initialised there, and the purge deleting A in between made it throw `EntityNotFoundException`, a
  500, where the cascade's NULL reads `null`; loaded, the hash stays readable and revoking a row already gone touches
  nothing (`McpRefreshTokenRepositoryTest`, red without the join, measured). **The lock order is C → A → R**: the connection first, re-read `FOR UPDATE` (`lockForUpdate()`), then
  `revokeActive()`, then the access token and **then** the refresh token (`revokeByHash()`). Two reasons, not the
  token endpoint's own order (which fixes C before the tokens only). **C before the tokens** is the token endpoint's:
  the refresh takes C, then A, then R; a revocation taking R and A before C deadlocked with a refresh of the same
  token held between its lock and its rotation — measured in real processes, the revocation aborted in `40P01` (a
  500), the refresh served and the connection **left active** with the new pair
  (`RevocationEndpointConcurrencyTest::testARevocationCrossingTheRotationOfItsTokenRevokesTheConnection`: red under
  the old order, green since — the revocation waits on C, then revokes). **A before R** is the order of whoever
  touches both rows, and they are three: league's refresh grant revokes A then R (`RefreshTokenGrant`); the nightly
  purge's `McpAccessTokenRepository::deleteDead()` deletes A, whose FK `mcp_refresh_token.access_token_id … ON DELETE
  SET NULL` then updates R (its cascade); and the purge's own `DELETE`s run A then R (lot B of the reviews — delivered
  R then A, « fewer SET NULL rewrites », they left a residual cycle: a `/revoke` of a refresh token on an **already
  revoked** connection whose dead tokens were not purged yet held A and waited on R while the purge held R, its
  refresh-token `DELETE`, and waited on A, `40P01`; deleting an A rewrites every R that outlives it in either order, a
  live R whose access token expired included — the *extra* cost of A then R over R then A is the SET NULL rewrite on
  the dead R rows the next statement deletes, nothing more; pinned in real processes by
  `McpConnectionPurgeLockOrderTest`, lot C). Revoking R before A (the first delivery of #649) deadlocked with that purge:
  the revocation held R and waited on A, the purge held A (its `DELETE`) and waited on R (the cascade's SET NULL) —
  `40P01`; the purge does not hold C for a non-candidate (active) connection, so C guards nothing here. When the
  revocation was the victim, it answered a 500, the connection stayed active and no audit line was written while the
  client believed it had logged out (`RevocationEndpointPurgeDeadlockTest::testARevocationCrossingThePurgeOfItsAccessTokenRevokesTheConnection`:
  the test holds A and then takes R in the purge's order while the real revocation child runs — red under the old
  order, green since). **The cause is decided under the lock**, on
  the refresh token re-read there (`HINT_REFRESH`): already revoked while the connection is active, it was rotated,
  and handing it back is the same signal as presenting it at the token endpoint — cause `refresh-token-reuse`
  (`RevocationControllerTest::testRevokingAnAlreadyRotatedRefreshTokenIsAuditedAsReuse`; the concurrency test ends
  there too, the rotation committed during the wait); otherwise `client`. Only a refresh token issued to the client
  presenting it (`issuedTo()`): another client's token, unknown or unreadable, is the same 200 with nothing revoked. **Revoking an access token alone leaves the connection active**
  (§2.1 only allows cutting the rest). The intended consequence: a revoked refresh token presented on a **still
  active** connection can only come from a rotation, so its reuse is recognised without ambiguity; presented after
  the client revoked it, it meets a revoked connection — a plain `invalid_grant`, no second line, the cause stays
  `client`. `RevocationControllerTest::testRevokingARefreshTokenRevokesItsConnection` (the audit line read on the
  revocation's request, none on the later refresh), `testRevokingAnAccessTokenRevokesItsRowOnly` and
  `testATokenIssuedToAnotherClientIsLeftAlone` (the connection active, no line).
- **A replayed code is judged under the same lock** (task 4 of #649, `Infrastructure/League/AuthCodeRepository::isAuthCodeRevoked()`,
  written on the refresh's model; OAuth 2.1 §4.1.2). League's code grant calls it from `validateAuthorizationCode()`,
  inside `TokenEndpoint`'s transaction, after authenticating the client, decrypting the payload and judging the
  code's expiry **on the encrypted payload alone** (`expire_time` against `time()`, the real clock) — so **a code
  replayed after its ten minutes is a plain `invalid_grant`, with no revocation, and no `MockClock` reaches it**:
  accepted limit, the tokens issued by the code already live under rotation by then. In order: the code by its hash
  (unknown → dead); **its connection re-read `FOR UPDATE`** (`lockForUpdate()`, the same lock as the refresh's, so
  two simultaneous exchanges of one code serialize —
  `TokenEndpointConcurrencyTest::testTwoSimultaneousExchangesOfOneCodeRevokeTheConnection` proves it in real
  processes, the second released at the first's first flush, the new access token, and refused « Authorization code
  has been revoked » once the first committed, the connection revoked `code-replay`, one pair in rows; under
  `forUpdate: false` both are served, red); **the code re-read
  under the lock** (`HINT_REFRESH`); the connection revoked → dead, no second revocation, no audit
  (`CodeReplayTest::testAReplayOnARevokedConnectionWritesNoSecondLine`: a third exchange leaves the first revocation's
  instant and cause, and the journal's single line); **the code revoked on an active connection →
  `AuthorizationCodeReplayedException`** (a `CompromisedMcpConnectionException`, cause `code-replay`) — a code is only
  ever revoked by its exchange, which league does **last**, after both tokens (a failed exchange leaves it exchangeable,
  `TokenControllerTest::testAFailedExchangeLeavesNoTokenAndTheCodeExchangeable`), so a revoked code coming back has been
  exchanged. **It is raised whatever the request** (and, since #652, whatever the client's registered redirections: see below): league judges the revocation before the client binding and
  before PKCE, so at that point nothing proves the replay comes from the code's holder. **`TokenEndpoint` revokes
  only on a PKCE proof** (#726, the author's decision of 2026-10-27, lifting #649's accepted limit 3):
  `Application/ReplayProofInterface::provesPossession($request)` (`Infrastructure/League/PkceReplayProof`) is true
  only when the body's `code` and `code_verifier` are strings, `GrantPayloadReader::s256ChallengeOf()` reads the
  payload's `code_challenge` under a `code_challenge_method` exactly `S256` (a non-empty string, `null` otherwise),
  and league's own `S256Verifier` (`hash_equals()`) verifies the verifier against it — never a copy of the rule;
  `new S256Verifier()` stays instantiated there, by decision (#726, S5: a stateless vendor object, no business
  service — injecting it would declare a vendor class as a service for nothing); the body is read through
  `FormEncodedRequest::stringParameter()` (#726, CR7, written once for the token endpoint and its collaborators); the
  method `S256` and the grant types come from `Application/OAuthProfile`, the one source the metadata announce too.
  **Without the proof** (verifier absent, wrong, the public challenge itself, a code without an `S256` challenge):
  the same refusal word for word, **no revocation**, no `mcp-connection-revoked`, and one `mcp-grant-refused` line,
  cause `replay-unproven` (`GrantRefusalAuditInterface::recordUnprovenReplay()`, on the compromise's connection, the
  code not decrypted again: league's hint alone would say `code-refused`) — the signal of an interception: whoever reads a code on the redirect holds the code, not the
  verifier, which the legitimate client only ever sends to the token endpoint (RFC 7636 §1). The connection lives,
  its refresh token is served (`CodeReplayTest::testAReplayWithoutTheVerifierLeavesTheConnectionActive`,
  `testAReplayWithAWrongVerifierLeavesTheConnectionActive`; `PkceReplayProofTest`, the real flow's code and forged
  payloads re-encrypted under the server's key). **Measured**: `provesPossession()` always `true` turns those two
  red (`code-replay` written); always `false`, the proven replays (`CodeReplayTest`'s other three,
  `GrantRefusalAuditTest::testACompromiseIsNotAuditedTwice`, `TokenEndpointConcurrencyTest`'s code exchange, whose two
  requests present the right verifier); the method check out of `s256ChallengeOf()`, `PkceReplayProofTest`'s `plain`,
  absent and `s256` cases. **With the proof**, `TokenEndpoint` revokes the connection after the
  ROLLBACK, then answers `invalidGrant('Authorization code has been revoked')` word for word; the tokens the code
  issued die with the connection — the refresh token received at the first exchange is refused with nothing written
  (`testExchangingACodeTwiceRevokesTheConnection`: the audit line is read on the request that writes it, and
  **every later refusal is read in turn and must write none** — the `security_audit` `TestHandler` holds the last
  request's records only, since MonologBundle tags every logger `kernel.reset` and the services resetter runs
  between two requests of a `KernelBrowser` whether the kernel reboots or not, `disableReboot()` included,
  measured in task 4: a line counted « after the last request » would always read zero). **The exception is a
  `RuntimeException`, never a `LogicException` nor an `InvalidArgumentException`**: league's code grant wraps its
  validation in a `catch` of each (`AuthCodeGrant::respondToAccessTokenRequest()`, 9.4.1) — an `InvalidArgumentException`
  becomes `invalidGrant('Cannot validate the provided authorization code')`, a `LogicException` `invalidRequest('code',
  'Issue decrypting the authorization code')` — as a `DomainException` (a `LogicException`) the compromise never left
  league, answered that `invalid_request`, and the connection stayed active (measured;
  `CompromisedMcpConnectionExceptionTest` reads the ancestors by reflection, a typed `assertNotInstanceOf` being
  « always true » for PHPStan). **League binds the code to the client after the
  repository**, unlike the refresh grant (`client_id !== $client->getIdentifier()` comes after `isAuthCodeRevoked()`): a
  code replayed under another registered `client_id` **with the right verifier** revokes its real client's connection
  too — **accepted and pinned** (`testAReplayUnderAnotherClientRevokesTheConnectionToo`): the verifier is the proof, a
  public client's `client_id` is none (it is in the authorization request, whoever replays a code can name the right
  one), and the refusal is the one league gave before the revocation, word for word; the audit line names the
  connection's client, never the replayer's. **The proof judges the verifier alone** (#726, audit I2):
  at the token endpoint league compares the presented `redirect_uri` only with the code's own, after the repository
  (`validateAuthorizationCode()`; never with the client's registered list), so a
  proven replay revokes under another `client_id` **or another `redirect_uri`, registered or not**, alike
  (`testAReplayUnderAnotherRedirectRevokesTheConnectionToo`, both cases; red under a proof also requiring the code's
  `redirect_uri`, measured). **The one comparison with the client's list is `LoopbackAwareAuthCodeGrant`'s, and it comes
  after league's judgements** (#652, `respondToAccessTokenRequest()`): a code whose redirection the client no longer admits
  (`McpClient::allowsRedirect()`, loopback tolerance included) is refused `invalid_grant`, cause `redirect-no-longer-registered`,
  only when league would have accepted it so far — unexpired (`time()`, league's own clock on the encrypted payload) and
  unconsumed (`isAuthCodeRevoked()` called there, which raises `AuthorizationCodeReplayedException` itself: the replay
  is then revoked or audited `replay-unproven` by the token endpoint as above). An expired code stays `code-expired`.
  League's own second call of `isAuthCodeRevoked()` happens only when this check made the first one (redirect removed); it
  locks only if the first did, writes nothing (`GrantRefusalAuditTest::testADeadCodeWhoseRedirectWasRemovedKeepsLeaguesCause`).
  A payload with `expire_time` not an integer or `auth_code_id` not a string (mistyped or absent), redirect removed, is refused
  `invalid_request` « Authorization code malformed » (league's message), never exchanged
  (`LoopbackAwareAuthCodeGrantTest::testACodeWithAMistypedPayloadAndARemovedRedirectIsRefusedAsMalformed`).
  `CodeReplayTest::testAProvenReplayAfterTheRedirectWasRemovedRevokesTheConnection` and its unproven twin,
  `GrantRefusalAuditTest::testAnExpiredCodeWhoseRedirectWasRemovedIsAuditedAsExpired` (red before #652's correction, measured).
  A code
  presented **first** by another client is refused by
  league (« not issued to this client ») after a repository call that writes nothing: the code stays exchangeable by
  its client, the connection intact, no line (`testACodePresentedFirstByAnotherClientConsumesNothing`).
  `LeagueRepositoriesTest` judges a code under a rolled-back transaction, like a refresh token (the lock requires one).
