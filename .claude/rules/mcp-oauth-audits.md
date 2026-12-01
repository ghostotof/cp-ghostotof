---
paths:
  - "backend/src/Mcp/Connection/Application/GrantRefusalAuditInterface.php"
  - "backend/src/Mcp/Connection/Application/TokenEndpoint.php"
  - "backend/src/Mcp/Connection/Application/FormEncodedRequest.php"
  - "backend/src/Mcp/Connection/Application/FailSafeAudit.php"
  - "backend/src/Mcp/Connection/Domain/ValueObject/BearerRefusal.php"
  - "backend/src/Mcp/Connection/Domain/ValueObject/GrantRefusal.php"
  - "backend/src/Mcp/Connection/Infrastructure/League/LeagueGrantRefusal*.php"
  - "backend/src/Mcp/Connection/Infrastructure/Security/McpBearerAuthenticator.php"
  - "backend/tests/Mcp/Connection/GrantRefusalAuditTest.php"
  - "backend/tests/Mcp/Connection/Application/FailSafeAuditTest.php"
  - "backend/tests/Mcp/Connection/Infrastructure/League/LeagueGrantRefusal*Test.php"
  - "backend/tests/Mcp/Connection/Infrastructure/Security/McpBearerAuthenticatorTest.php"
---

# Backend — `Mcp/Connection`: the refusal audits `mcp-access-token-refused` and `mcp-grant-refused` (#649, #725, #726)

> Decisions: `docs/adr/0006-serveur-mcp.md`, D3 and D6; spec `.claude/specs/archive/2026-12-01-0007-mcp-server/0007-mcp-server.md`, phase 2 (issue
> #649, task 8: a known access token refused; issue #725: every refusal of an authentic grant at the token endpoint;
> issue #726: the unproven replay). Split out of `.claude/rules/mcp-oauth-cycle-de-vie.md` by #726 (49 035 bytes,
> past which the ten corrections of its task 9 would have pushed `tools/check-claude-rules.sh`'s 50 000 bytes), its
> two audit bullets moved here (#726), then kept up to date; that rule keeps the lifetimes, the expiry, the revocations and their
> lock orders, and points here — a bullet quoted below by its title alone (« A replayed code is judged under the
> same lock ») is one of that rule's. Vocabulary: `CONTEXT.md`, « Accès MCP ». The index of every rule is at the top
> of `.claude/CLAUDE.md`.

- **A known token refused is audited** (task 8 of #649). `McpBearerAuthenticator` writes
  `SecurityAuditLoggerInterface::mcpAccessTokenRefused()` — event `mcp-access-token-refused`, `userId` (the
  connection's account), `connectionId`, the public `clientId` (the three read on the connection itself, a
  `McpConnectionReference`),
  `cause` = the `BearerRefusal` value; actor `anonymous`, the refusal precedes any authentication — right before
  throwing `McpBearerRefusedException` for a refusal of `McpAccessToken::refusalAt()` or of `TrustedTier`. **Never for
  `Malformed` nor `Unknown`**: no connection is known there, and a flood of garbage tokens must write no audit line
  (`testAMalformedOrUnknownTokenIsNotAudited`). **Volume**: a healthy client sees its access token expire once an
  hour (`access_token`, `PT1H`), then refreshes — at most one line per connection and per hour in normal use; more
  means a client that does not refresh, or a connection used after its revocation or expiry — and that bound holds
  for **normal use only**: a known refused token replayed on purpose writes one line per request, bounded by nothing
  but the nginx `mcp` zone (60 a minute per IP and per pod, `burst=20 nodelay`: up to 80 the first minute), accepted since the line names a connection that exists and
  a client that keeps presenting it. **No query more**: the
  line goes to the Monolog channel, and the connection, its account and its client are those of the token's single
  join (`testARefusedKnownTokenCostsNoExtraQuery`: the refused call costs exactly the accepted call's
  authentication query, judged on the token and on the tier). Never the token nor its hash in the line
  (`testAKnownRefusedTokenIsAudited`, one case per cause, the common 401 unchanged).
- **#650 and #730 change which cause a refused token reads** (nothing in the audit's code): a connection the person
  revoked, or that a password change or the loss of the trusted tier cut, now answers `connection-revoked` (before, a
  demoted account answered `account-not-trusted`, which stays for the race where an approval in flight inserted a
  connection after the revocation — `.claude/rules/mcp-oauth-revocation-personne.md`, accepted limits). An abandoned grant (#730) holds no
  token, so it never reaches this audit.
- **Every refusal of an authentic grant is audited at the token endpoint** (#725, the author's decisions of
  2026-10-27: which refusals, where, what bound, then the four of the step-07 reviews). **The criterion is the access
  token's**: a code or refresh token the server **decrypts** is one it issued (only it holds the key,
  `Infrastructure/League/GrantPayloadReader::connectionIdOf()`, the payload's `user_id` as RFC 4122), so it designates a
  connection and only whoever holds a real one writes a line. Event `mcp-grant-refused`: `userId`, `connectionId`,
  `clientId` (the connection's, through `McpConnectionRepositoryInterface::referenceOf()`, native SQL — the token
  endpoint's `wrapInTransaction()` closed the EntityManager), `cause` (`Domain/ValueObject/GrantRefusal`), `grantType`,
  `presentingClientId` (the body's `client_id`, always a registered client as league read it — what makes a code
  presented by another client readable); actor `anonymous`. **Audited, with their cause**: PKCE `verifier-missing`,
  `verifier-malformed`, `verifier-mismatch` (a wrong verifier on a live code: the interception signal, judged after the
  repository); `code-expired`, `token-expired` (league's clock, on the payload — a code replayed after its ten minutes,
  never recognised as a replay, the accepted limit of « A replayed code is judged under the same lock », now leaves a
  trace); `code-refused` (dead under the lock: row purged, connection revoked) and `token-refused` (the same, plus the
  token or the connection past its deadline on the application's clock, the account no longer trusted) — never a
  compromise; `replay-unproven` (#726: an exchanged code replayed on an active connection without the proof of its PKCE
  verifier — no revocation, « A replayed code is judged under the same lock »; named by `TokenEndpoint`, which calls
  `GrantRefusalAuditInterface::recordUnprovenReplay($request, $compromise->connectionId())` — a dedicated variant (#726,
  CR4): the connection is the one the compromise already designates under league's lock, so the code is **not
  decrypted again**, and `record($request, $refusal)` keeps league's hint alone, which says `code-refused` here;
  `LeagueGrantRefusalAuditTest` pins the line on the passed connection, that an unreadable code changes nothing there
  (while `record()` writes nothing for it), and `record()`'s classification unchanged); `foreign-client`, `redirect-mismatch`, `redirect-no-longer-registered` (#652: a code whose redirection a revision removed from its client, refused `invalid_grant` by `LoopbackAwareAuthCodeGrant::respondToAccessTokenRequest()` on the client re-read at the exchange, through `McpClient::allowsRedirect()`), `not-a-code`, `not-a-refresh-token`, `invalid-scope` (at a refresh,
  or at an exchange whose payload names a scope gone since), `foreign-resource` (`invalid_target` with an authentic
  grant — **not** from a masking row, below), and `unrecognised` for any other league refusal of an authentic grant, so none is lost; and
  `preregistered-row-shadows-verified-domain` (#652, D-C at the token point): the presented `client_id` is a
  `preregistered` row whose id is on a domain of `app.mcp.cimd.allowed_domains` (a « masking row »), which
  `ClientRepository::getClientEntity()` does not serve (`AllowedClientDomains::isShadowedBy()`), so league answers
  `invalid_client` (401) at the code exchange and at the refresh and nothing is written; **a foreign `resource` does not
  change it** (#652): `TokenEndpoint::isKnownClient()`, behind `refuseForeignResource()`, judges the row as
  `ClientRepository` does (`isShadowedBy()`), so a masking row is no known client, the answer is `invalid_client`, never
  `invalid_target`, and the line carries this cause, not `foreign-resource` (`MasqueradingPreregisteredRowTokenTest`,
  `testTheCodeExchangeOfAMasqueradingRowWithAForeignResourceIsRefusedAsInvalidClientAndAudited` and its refresh twin;
  a non-masked CIMD client keeps `invalid_target`, `testACimdClientWithAForeignResourceStillGetsInvalidTarget`). It is the one
  `invalid_client` that is audited, and **only when the presented artifact is authentic** (it decrypts and names an
  existing connection): `LeagueGrantRefusalAudit::record()` classes it by the nature of the presented row
  (`isShadowingRow()`, same predicate, one native SQL read), not by league's hint, and writes it with the same keys
  and level as the other causes; an unknown client or a forged grant writes no line. **Crossed client**: the
  authentic code of client A presented with the `client_id` of a masking row B reads this cause, `clientId` = A (the
  connection's), `presentingClientId` = B. **Reading it**: when `clientId` differs from `presentingClientId`, the line
  says an artifact of A's connection was presented by another client, the masking row — never a connection born of
  that row; only `clientId` = `presentingClientId` can mean the row's own connection (`testACrossedClientIsAuditedWithBothClients`). **Not audited, and
  why**: the authorize endpoint's refusals (unknown client, unregistered `redirect_uri`, PKCE method — no connection
  exists yet, nothing to designate, and any caller can produce them); an unknown client (`invalid_client`, refused for
  itself before the grant; the masking row, above, is the only `invalid_client` audited); an unreadable grant or one without a connection UUID; a connection no longer in the
  database (nobody to designate); a grant type carrying no artifact; a **5xx** (`LeagueGrantRefusalAudit::SERVER_FAULT`:
  league failing, sometimes *after* validating the grant — a unique-identifier collision, a `server_error` — where a
  line would accuse a legitimate account of a valid code); and **a compromise** — reuse and proven replay already
  write `mcp-connection-revoked`; the audit is a sibling `catch` of `TokenEndpoint::respond()`, never reached by the
  compromise's own refusal — **save an unproven replay** (#726), audited `replay-unproven` from the compromise's own
  `catch`, since it revokes nothing and writes no other line. **Two doors closed before league, by decision** (the security review measured both
  escaping the audit): `FormEncodedRequest` refuses, `invalid_request`, any read value starting or ending with a blank
  of `trim()` — league trims every parameter (`AbstractGrant::parseParam()`), so a code wrapped in a space reached
  league while the audit, reading the raw body, decrypted nothing, and a `client_id` followed by 50 000 tabs entered the
  journal as such; refused, never corrected, like parameter pollution. And `TokenEndpoint` requires the `client_id`
  **in the body** (the `none` method, the only one the metadata announce; `invalid_client` otherwise): league also
  read it from HTTP Basic, where the audit did not see who presented the grant. A body those two refuse is not audited:
  its parameters do not read unambiguously. **An audit failure never changes the answer** (decided):
  `TokenEndpoint::audit()` (and its unproven-replay twin) goes through `Application/FailSafeAudit::attempt($write,
  $message)` — written once (#726, S1), then reused by #651: it has several call sites in `Mcp/Connection` (the list is
  `grep -rn --exclude='.env*' -- '->attempt(' backend/src`; the constant messages, `grep -rn --exclude='.env*' "not audited\." backend/src`),
  each with its own constant message: `TokenEndpoint::audit()` and `TokenEndpoint::auditUnprovenReplay()` (both `Grant refusal not audited.`),
  `CodeExchangeSupersession::auditSuperseded()` (`Superseded connection not audited.`, after the exchange's COMMIT),
  the purge's `McpConnectionPurger::auditExpired()` (`Expired connection not audited.`), `RevokedConnectionAudit::record()`
  (`Revoked connection not audited.`: the person's revocation, the password change, the loss of the trusted tier),
  `CimdClientAdmission::admit()` (`Refused CIMD client metadata not audited.`, so that its failure never replaces
  the metadata refusal) and `LoopbackAwareAuthCodeGrant::getClientEntityOrFail()` (`Refused stored CIMD client row not audited.`):
  it catches any `Throwable` of the write and logs the caller's
  constant message, here `Grant refusal not audited.`, at `critical` on the main
  channel (`['exceptionClass' => …]`, the class only, never a message that could quote the grant;
  `FailSafeAuditTest`). **If the logger itself throws, that failure is swallowed too**: the last resort is a bare
  `error_log('Audit failure could not be logged. Logger failure: <class>')` (constant message plus the logger failure's
  class, no context, no message), so the refusal the caller returns is never replaced by a 500 — the outcome stays
  whatever the caller returns, per site; that line is not a guarantee of a trace: `error_log` and the `main` handler
  (`php://stderr`) share the container's descriptor 2, so it covers a failing processor, formatter or handler, never a failing stderr itself; league's refusal is then thrown unchanged —
  `testAnAuditFailureLeavesLeaguesRefusalUnchanged` renames `mcp_connection` for one request (500 before, measured);
  its twin `testAnUnprovenReplayAuditFailureLeavesLeaguesRefusalUnchanged` replaces `GrantRefusalAuditInterface` (league
  reads the connection under its lock before the replay is recognised, so the table cannot be hidden): « Authorization
  code has been revoked », `invalid_grant`, nothing revoked, the `critical` line (500 without the `attempt()`, measured).
  **Classified by league's hint** (`Infrastructure/League/LeagueGrantRefusals`, one table, `invalid_scope` and
  `invalid_target` by type; the project's own hint is `PayloadCheckedRefreshTokenGrant::NOT_A_REFRESH_TOKEN_HINT`, never
  copied): league names its refusals by sentence only, pinned 9.4.1; a bump changing one drops it to `unrecognised` and
  its case turns red. **Hook, decided**: `TokenEndpoint`, after the ROLLBACK, through
  `Application/GrantRefusalAuditInterface` (`Infrastructure/League/LeagueGrantRefusalAudit`) — rejected: league's events
  (only `client.authentication.failed` and `refresh_token.client.failed`, nothing for PKCE, expiry or redirect) and a
  witness filled by the repositories (blind to the refusals league makes before them). **Cost**: an `invalid_client`
  outside a verified domain costs **neither a decryption nor a query** (#652): `LeagueGrantRefusalAudit::record()` settles
  `AllowedClientDomains::isVerifiedClientId($presentingClientId)` in memory first, as league, which decrypts nothing on
  that refusal (`testAClientOutsideAVerifiedDomainDecryptsNothingAndReadsNoRow`). A `client_id` of a verified domain
  costs one decryption, then, for an authentic artifact only, one native query (`registrationOf()`, then
  `isShadowedBy()`). That order also keeps a `client_id` that is not `McpClientId`-shaped (`%FF%FE`, a NUL) away from
  PostgreSQL, which used to reject it for an authentic code and end in the `critical` « Grant refusal not audited. »
  (`testAMalformedClientIdNeverReachesTheDatabase`, `MasqueradingPreregisteredRowTokenTest::testAMalformedClientIdWithAnAuthenticCodeIsRefusedWithoutAnAuditFailure`):
  `isShadowingRow()` repeats that guard itself, so no future caller has to know it. **Every other** 4xx refusal of a known client carrying a grant costs
  one decryption more than league's, authentic or not (decrypting is how it is told), and one query for an authentic
  one — save the unproven replay, which decrypts nothing more (its query, the connection's reference, stays: the line
  names the account and the client). Every body parameter is read through
  `FormEncodedRequest::stringParameter()` (#726, CR7). **Volume, decided**: one line per refused request, bounded by the nginx
  `oauth` zone alone — 10 a minute per IP **and per pod**, `burst=10 nodelay`, so with production's two replicas up to
  40 the first minute, then 20 a minute per IP; a grant stays « authentic » as long as its connection row lives (six
  months after a revocation), and N addresses multiply the bound — the access token's decision; an application dedup
  was rejected (state to keep in a DBAL pool, ADR 0005, a query more per refusal, an attack burst shrunk to one line).
  **Revisited with CIMD (#651, #652), nothing to add**: for a client known by its metadata URL,
  `presentingClientId` is an URL, but never a free string. At the token endpoint, every audited refusal carries an id
  of known shape, by one of three guards depending on the path. A refusal league raises (other than `invalid_client`)
  comes from a client league itself served: `AuthCodeGrant` and `RefreshTokenGrant` (league 9.4.1) run the grant's
  `validateClient()` before reading any artifact — for the code, the order is held by
  `LoopbackAwareAuthCodeGrant::respondToAccessTokenRequest()`, which overrides league's — and it asks
  `ClientRepository::getClientEntity()`, which goes through `McpClientId::fromString()` (so ≤ 255 characters of
  `[A-Za-z0-9._:/-]` — no `%`, no blank, no control character) and serves only a client that exists and is not a
  masking row. The `invalid_target` that `TokenEndpoint` raises itself for a foreign `resource`, before league runs,
  is bounded by `TokenEndpoint::isKnownClient()` alone, which mirrors `getClientEntity()` (same shape check, same
  lookup, same `isShadowedBy()`): the two must stay in agreement, and loosening `isKnownClient()` would let a free
  string into a `foreign-resource` line
  (`MasqueradingPreregisteredRowTokenTest::testAMalformedClientIdWithAForeignResourceIsRefusedAsInvalidClientAndNotAudited`).
  On `invalid_client` the masking row's id has first passed `isVerifiedClientId()`, in `record()` and again in
  `isShadowingRow()`. Its volume is the same as any other client's: one line per refused request, bounded by the
  nginx `oauth` zone, whatever the client's registration. `GrantRefusalAuditTest` produces each cause
  through the real league (forged payloads re-encrypted under the server's key for the expiries and a vanished
  connection, SQL alterations for every death under the lock) and, through `assertAudited()`, reads the exact keys and
  finds no grant, verifier nor hash in the journal; the unknown client, the compromise, the blank-wrapped code and the
  dead refresh tokens turn red under their mutation, measured, as do `LeagueGrantRefusalsTest`'s fallback and
  `LeagueGrantRefusalAuditTest`'s 5xx.
