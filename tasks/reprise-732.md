# #732 — Reprise

État tenu par `/cpg-dev` : lu en premier par `/cpg-dev reprise 732`.

## Où en est le ticket

- **État au 2026-11-29** : rien d'implémenté. **Étape 04 close** : plan `tasks/plan-732-suivis.md` (commit
  `957021db`, agent `fable`/`high`, choix explicite de l'utilisateur). Arbitrages tranchés (voir « Décisions »).
  **Tâche 1 close** : `63c781e2`, découpe de `security-user.md` (`diff` vides, `check-claude-rules.sh` vert,
  13/18/20 Ko). Avant la tâche 2, faire trancher la couverture des `paths:` des deux nouvelles règles : des
  fichiers cités n'y sont pas atteints (`SendEmailMessageStaysSynchronousTest.php`, les exceptions du domaine,
  `CpgUserRepositoryInterface`, `AccountLockInterface`, `PostgresAccountRowLock*`, `RereadUnderLock.php`,
  `PostgresLockedTransaction.php`, `DeadlockRetryInterface`, `McpClientAdministrator.php`). Le précédent de
  `security-authentication-*.md` (#650) liste les fichiers exacts, ceux de `Shared/` et de `Mcp/` compris.
  **Tranché** : lister les fichiers exacts. Fait en `691fee29` (+16/+25 chemins, frontmatters seuls). Ne sont
  pas ajoutés, car cités en passant : les migrations livrées, `verify.sql`, `tools/check-claude-rules.sh`,
  `k8s/README.md`, `ContributionOrderConcurrencyTest.php`, `Fixtures/invite-account.php`.
  Les renvois #560 vers `security-user-invitation.md` sont gardés.
- **L'utilisateur demande d'enchaîner les tâches au fil des retours** (2026-11-29), sans attendre son accord
  entre deux tâches. Il est consulté seulement quand une question est rendue ou qu'une preuve ne tient pas.
- **Tâche 2 close** : `40a20401` (`diff` vide, `check-claude-rules.sh` vert, 29/24 Ko, `ImportsStaySortedTest` vert,
  +15 chemins exacts). `McpConnectionPurgeLockOrderTest` et `OAuthFlowTest` ont été ajoutés aux `paths:` de
  `rotation-rejeu`. La note d'historique de `mcp-oauth-revocation-personne.md:66` ne nomme pas `rotation-rejeu` :
  laissée telle quelle, constat écrit.
- **Tâche 3 close** : `6a81500a` (`TokenEndpointFailureListener`, `kernel.exception` -64 ; rouge vu : classe absente
  et `no-cache, private` au lieu de `no-store`). `make back-test` passe (6761 tests), `make back-quality` passe,
  `check-claude-rules.sh` passe. Priorité contrôlée par `debug:event-dispatcher` : rien entre 0 et -96 sauf
  `RouterListener` (-64, une `NotFoundHttpException` seulement). Écarts acceptés : `Pragma: no-cache`, un test
  `40P01` en plus, une ligne de plus dans `mcp-oauth.md` et dans `mcp-oauth-cycle-de-vie.md`.
- **Série 1 relue** (`/code-review medium diff 69373799...HEAD`, point fixe `0eccc624`). Un constat moyen (le texte
  « can be sent again » est faux si la connexion tombe pendant le COMMIT), trois faibles : tous corrigés en `0691c977`.
  Écarté : « une `RequestExceptionInterface` sort en 500 », faux, car `HttpKernel.php:86` la convertit en 400 avant
  `kernel.exception`. **Écrits pour la PR**, pas corrigés : l'interpolation `{$sqlState}` de
  `refuseRefreshTokenInserts()` (gardée par une regex, test seulement) et les en-têtes de cache du point de jeton
  dupliqués entre `TokenController` et l'écouteur.
  **Auditeur sécurité de la série 1 : non** (décision de l'utilisateur), l'audit se fait avant la PR.
- **Série de correction relue** (`diff 0eccc624...HEAD`, point fixe `05850dfd`) : aucun constat critique, haut ni moyen.
  Cinq constats faibles à risque réel ont été corrigés en micro-série (`201f0207`) : la limite acceptée du COMMIT perdu
  (une bibliothèque qui retente sur tout 5xx déclenche la révocation pour réutilisation), la nouvelle tentative limitée
  à l'interblocage dans les deux règles, l'ordre des écouteurs épinglé sur le vrai répartiteur
  (`TokenEndpointFailureListenerPriorityTest`, rouge par mutation à -97), les `{@see}` complets, et le commentaire de
  la garde de terminaison.
- **Micro-série 1 relue** (`diff 05850dfd...HEAD`, point fixe `66cdfdea`) : aucun défaut de comportement, rien de
  critique, haut ni moyen, **la boucle de la série 1 est close**. Dans les constats faibles, ce qui avait un risque réel
  est corrigé en micro-série 2, dans le fil principal (texte et commentaires seulement) : la limite du COMMIT perdu
  étendue à l'échange de code (rejeu prouvé, `code-replay`), « may present it again », le commentaire de
  terminaison, les `{@see}`. Gardes vertes : `CommentedClassNamesExist`, `ImportsStaySorted`, PHPStan, règles.
  Retiré : citer un test depuis `src/` est un usage du dépôt (`AuthCookieFactory.php:49`). **Écrits pour la PR** :
  dans `TokenEndpointFailureListenerPriorityTest`, une position écrasée si deux écouteurs ont la même classe, et la
  valeur -64 non épinglée (seul l'ordre l'est) ; les longues lignes des deux règles retouchées.
  Pas de relecture de la micro-série 2 : elle ne touche que du texte, et la relecture avant la PR couvrira la branche.
- **Tâche 4a close** : `18be9bbf` (`AccountIdClaim`, `claimsAnotherAccount()`, revendication posée ; rouge vu, puis
  `App.Tests.Security` 1169 tests et `make back-quality` verts). Le consentement MCP (`/api/oauth/consent`) passe par
  le pare-feu `api` : l'écouteur à 129 le couvre. **4b découpée** en 4b1 (code et tests) et 4b2 (règles, ADR, `{@see}`
  de `AccountIdClaim`).
- **Tâche 4b1 close** : `05a676a0` (écouteur à 129, `SessionOfAnotherAccountException`, audit
  `session-refused-for-another-account`, 7 tests fonctionnels ; rouge vu : 200 au lieu de 401 ; les deux 401 identiques,
  `{"code":401,"message":"Invalid credentials."}`, cookies effacés). `make back-test` passe (6795 tests),
  `make back-quality` passe. Écart accepté : `log_level: info` dans `framework.yaml` (exigé par
  `ExceptionLogLevelCoverageTest`, comme pour `SessionPredatesPasswordChangeException`).
- **Tâche 4b2 close** : `c0d489bb` (puce de `security-authentication-sessions.md`, 26 Ko, +5 chemins exacts ;
  événement dans `-audit.md`, décompte de la sentinelle 36 → 37 ; amendement du 2026-11-29 de l'ADR 0003 et son
  statut ; `{@see}` de `AccountIdClaim`). `check-claude-rules.sh` passe. Faits vérifiés : purge des invitations,
  nom dérivé de l'adresse (`UsernameGenerator`), `token_ttl: 3600`. **Tâche 4 close, série 2 complète.**
  Phrase proposée pour le résumé de l'ADR 0003 dans `.claude/CLAUDE.md` : à faire trancher.
- **Série 2 relue** (`/code-review medium diff 8596508c...HEAD` + auditeur sécurité, décision de l'utilisateur ;
  phrase de `.claude/CLAUDE.md` acceptée, `4cf6d1a6`). Aucun constat critique, haut ni moyen : **boucle de la série 2
  close**. Faibles à risque réel, en micro-série 3 (deux agents) :
  - **M3a (code et tests)** : priorité 129 → 300, au-dessus de `UserCheckerListener` (256), pour qu'un futur
    `UserChecker` ne réponde jamais avant le contrôle d'identité ; docblocks faux (« UserCheckerListener refuse un
    compte désactivé » : aucun `user_checker`, `InMemoryUserChecker`) dans les deux écouteurs ; `expose_security_errors`
    épinglé ; test d'indiscernabilité étendu à `WWW-Authenticate` et aux `Set-Cookie` ; test explicite « le JWT de la
    connexion porte `aid` » ; `presentedAccountId` journalisé seulement s'il est un UUID ; borne exacte et
    `lexik:jwt:generate-token` dans les docblocks.
  - **M3b (textes)** : règle sessions (priorité, borne au dernier pod d'avant #732, oracle temporel en limite acceptée,
    couplage `expose_security_errors`, `UserChecker`), règle audit, ADR 0003, registre RGPD (§3.3 `aid`, §6 l'événement).
  **Écrits pour la PR** : audit non dédoublonné sur route publique (même compromis que #650) ; UUID d'un compte supprimé
  dans les journaux (pseudonyme) ; nom `CredentialsVersionClaimListener` ; tests qui suppriment en SQL brut. **Suivi créé**
  (accord de l'utilisateur) : **#784**, retirer la tolérance d'un `aid` absent une fois `token_ttl` écoulé après la mise
  en production.
- **M3a close** : `f2743297` (priorité 300, ordre lu sur `debug:event-dispatcher` : 2048, 1024, **300**, 256, 128, 0 ;
  `expose_security_errors: none` dans `security.yaml` ; indiscernabilité étendue à `WWW-Authenticate` et aux
  `Set-Cookie`, `expires=` retiré de la comparaison, mutation `all` rouge ; test « le JWT de la connexion porte `aid` »,
  mutation rouge ; `presentedAccountId` à `null` s'il n'est pas un UUID, 5 rouges vus, attentes en `identicalTo` ;
  docblocks : borne au dernier pod d'avant #732, `lexik:jwt:generate-token`). `make back-test` passe (6800 tests),
  `make back-quality` passe. Écart accepté : le test « juste avant la version » remplacé par « priorité 300 » plus un
  test d'ordre. Seule la mutation du corps est prouvée pour la garde d'indiscernabilité. Point fixe de la relecture de
  la micro-série 3 : `ca1ac0b0`.
- **M3b close** : `fa834921` (règle sessions 29 Ko : priorité 300, ordre, borne au dernier pod, `expose_security_errors`,
  oracle temporel ~0,1 ms en limite acceptée, puce de `SessionBeforePasswordChangeRefusalListener` corrigée, `security.yaml`
  dans `paths:` ; règle audit : `presentedAccountId` à `null` hors UUID, sentinelle 37 vérifiée ; ADR 0003 ; registre RGPD
  §3.3 et §6, en-tête de révision). `check-claude-rules.sh` passe, plus aucun « 129 ». **Écrit pour la PR** : la durée de
  conservation du §6 du registre n'est pas chiffrée (« à confirmer auprès de l'hébergeur »), déjà le cas avant #732.
- **Micro-série 3 relue** (`/code-review medium diff ca1ac0b0...HEAD`, point fixe `07eb4a2a`) : 7 constats, tous faibles,
  aucun défaut de comportement : **boucle de la micro-série 3 close**. Vérifiés sur le vendor : Lexik pose son propre
  chargeur dans le `UserBadge` (`JWTAuthenticator.php:105`), donc `UserProviderListener` ne fait rien
  (`UserProviderListener.php:42`) et le compte est chargé au premier `getUser()`, à 300 ; `--ttl 0` produit un jeton
  sans `exp` (`GenerateTokenCommand.php:81`) ; `SessionOfAnotherAccountException` n'est **pas** masquée par
  `expose_security_errors` (ni `UserNotFoundException` ni `AccountStatusException`, `AuthenticatorManager.php:270`) : son
  « Invalid credentials. » vient de son `getMessageKey()`, le masquage ne sert qu'au compte supprimé. Corrigés en
  **micro-série 4** (textes, un commentaire de test) : le chargeur, les deux enregistrements 2048/1024, le mécanisme de
  l'oracle temporel (comparaison + écriture d'audit au même écouteur), le jeton `--ttl 0` d'avant #732 sans borne
  jusqu'à #784, « absente » retirée de `presentedAccountId` (règle audit, registre), le commentaire de `security.yaml`.
  **Écrit pour la PR** : un `aid` en majuscules du compte lui-même est refusé (théorique, aucun émetteur ne l'écrit ainsi).
- **Micro-série 4 close** : `af077336`. L'agent est mort sur « Autocompact is thrashing » après les 6 fichiers PHP/YAML
  (docblocks relus, faits revérifiés sur le vendor : `SecurityExtension.php:396` 2048 propre au pare-feu,
  `security_authenticator.php:73-77` 1024 global) ; règles sessions et audit, ADR 0003 et registre RGPD finis dans le fil
  principal. Seule ligne non-commentaire : le message d'une assertion. Filtre ciblé (187 tests), `make back-quality` et
  `check-claude-rules.sh` passent. Pas de relecture dédiée : textes seulement, la relecture d'avant PR couvrira.
- **Tâche 6 close** : `cf927dc9` (limite n° 10 de `mcp-oauth-revocation-personne.md`, 41 Ko ;
  `ReauthenticationRequiredException.php` ajouté aux `paths:` ; `check-claude-rules.sh` passe).
- **Tâche 5 close** : `311a6714` (agent sonnet, preuve contrôlée sur le dépôt : trois `v-if` → `v-show`, rouge vu sur
  `nav-group-parcours` aux trois paliers). Écarts de l'agent, à regarder à la relecture : `attachTo: document.body`
  ajouté à `mountHeader` (sans lui, `isVisible()` faux passait à vide dans jsdom) ; le test axe à deux en-têtes démonte
  le premier ; « super-admin : le lien est présent aussi » compte 2 dans le DOM, 1 visible ; deux `exists()` faux gardés
  après déconnexion (bloc retiré par le `v-if` de palier, plus fort que « non visible »).
- **Toutes les tâches du plan sont faites.** Vérification complète au 2026-11-29 sur `311a6714` : `make back-test`
  (6800 tests), `make back-quality`, `make front-test` (2950 tests), `make front-lint`, `make front-build`,
  `tools/check-claude-rules.sh`, tous verts.
- **PAUSE (redémarrage du poste demandé par l'auteur).** Prochaine étape : 07, les quatre relectures avant la PR sur
  `diff 69373799...HEAD` (`/code-review medium`, `mattpocock-skills:code-review`, l'auditeur sécurité ; arrêt sans
  constat critique, haut ni moyen), puis 08 (PR vers `feature/379-mcp-paliers`, avec accord ; #732 fermée à la main
  après fusion), puis la mise à jour de l'artefact de suivi (`suivi/instantane`, version 41 lue en dernier).
- **Étape 07 close (2026-11-29), reprise après la pause.** Les quatre relectures d'avant la PR, sur
  `diff 69373799...HEAD`, tête relue `51c5fdc1` : `/code-review medium`, `mattpocock-skills:code-review` (Standards
  et Spec, comptées pour deux), `agent-skills:security-auditor`. **Aucun constat critique, haut ni moyen.**
  Deux faibles « à risque réel » corrigés en micro-série : `77df22d4` (constat F1 de l'auditeur : `account_status`
  ne démasque pas le compte supprimé, il garde la `UserNotFoundException` masquée ; mesuré par mutation, le test
  d'indiscernabilité reste vert sous `account_status` et rougit sous `all` ; trois textes corrigés :
  `security.yaml`, ADR 0003, `security-authentication-sessions.md`) et `e3205512` (le garde-fou `aria-controls`
  de `AppHeader.spec.ts` couvre le palier de base ; rouge vu en remettant `v-if` sur le menu du compte).
  Micro-série relue par `/code-review medium diff 51c5fdc1...HEAD` : quatre « nit », dont un rejeté
  (`tests/support/setup.ts` remet l'état d'authentification à zéro avant chaque test). Boucle close.
- **Constats écrits pour la PR à l'étape 07** (tous faibles ou informatifs, aucun corrigé) : Échap ferme un menu
  de l'en-tête sans rendre le focus à son bouton et ne ferme pas `#mobile-nav` (préexistant) ; `groupMenuId()`
  dérive l'id du libellé, une collision devient permanente avec `v-show` ; `TokenEndpointFailureListener`
  répondrait `server_error` à une future exception métier (`ProblemExceptionInterface`, 429, 503) de
  `oauth_token`, alors qu'une `HttpExceptionInterface` 5xx et une panne du verrou d'un limiteur y restent en
  `problem+json` ; un jeton sans `aid` d'un compte recréé dont la version de mot de passe a bougé reçoit le refus
  « mot de passe changé » et non « Invalid credentials. » (borné par la tolérance, fermé par #784) ; registre
  RGPD §3.3, « conservée comme lui 1 heure » inexact pour un jeton `--ttl 0` ; le commentaire de `security.yaml`
  dit que le test « pince » `none`, alors qu'aucun test ne rougit sous `account_status` ; les trois textes ne
  disent pas que `all` démasque aussi les `AccountStatusException` ; le garde-fou `aria-controls` ne juge que
  l'état fermé ; `claimedAccountId(): string|false|null` ; extraction du `payload` dupliquée entre les deux
  écouteurs de refus ; `listenersInOrderOf()` et `prioritiesOf()` dupliquées dans le test d'enregistrement ;
  commentaire « (constat 1 de la relecture) » dans `TokenEndpointFailureListenerTest.php` ; `isVisible()` de
  jsdom ne lit pas les classes responsives.
- **Vérification complète sur `e3205512`** : `make back-test` (6800 tests, 128726 assertions), `make back-quality`
  (PHPStan, Rector, Psalm, `lsp:check` : 0 bloquant), `make front-test` (2951 tests), `make front-lint`,
  `make front-build`, `tools/check-claude-rules.sh`, tous verts.
- **Décisions de l'auteur du 2026-11-30 sur les questions rendues** : (1) un test du paramètre plutôt qu'une
  reformulation, `ExposeSecurityErrorsIsPinnedTest` (`3697c7bd`) ; (2) le registre RGPD §3.3 corrigé dans cette PR
  (`29ecc350`) ; (3) Échap en ticket de suivi, #785, et les exceptions du point de jeton en limite acceptée de
  `mcp-oauth.md` (`e767c5af`) ; (4) push et PR vers la mère accordés, **la fusion ne l'est pas**.
- **Relecture `/code-review medium` de `diff b1dac56f...HEAD`** : sept constats, aucun critique, haut ni moyen.
  Traités par la micro-série `22d1bbe6`, `73f76065`, `05ebf511` : la liste des firewalls lue dans
  `security.firewalls` (six, un firewall `security: false` rougit au lieu d'être sauté ; mutation `account_status`
  rouge sur `login`, mesuré), `oauth` sans authentificateur dit dans le docblock et la règle, la réflexion fragile
  commentée, « le premier test ci-dessous » nommé. Laissés et signalés dans la PR : durée RGPD d'un jeton `--ttl 0`
  (préexistant), jeton d'avant #650 servi à un compte recréé en version 0, future exception du point de jeton
  hors format OAuth.
- **Vérification complète avant la micro-série** : `make back-test` (6804 tests), Rector, Psalm, `lsp:check`,
  `make front-test`, `make front-lint`, `make front-build`, `tools/check-claude-rules.sh` verts ; PHPStan rouge sur
  deux assertions du test réécrit (`alreadyNarrowedType`), retirées, puis `composer phpstan` vert sur tout le
  projet après la micro-série, test ciblé et Rector verts, règles vertes.
- **Prochaine étape : 08.** Push de la branche et PR vers `feature/379-mcp-paliers` (accordés), suivi du run
  Pipeline, pas de fusion sans accord. Puis l'artefact de suivi (#785, PR de #732 ouverte). #732 se ferme à la main
  après la fusion dans la mère.
- Plan d'origine de la tâche 4 :
  **4a**, la revendication `aid`, `CpgUser::claimsAnotherAccount()`, son écrivain et les tests unitaires ;
  **4b**, l'écouteur à 129, l'exception, l'audit, les tests fonctionnels, les règles et l'ADR 0003. Une série,
  relue avec l'auditeur sécurité, car elle touche l'authentification.
- Plan de la tâche 4 relu : seul le pare-feu `api` a `jwt: ~` (`oauth` n'a pas d'authentificateur), donc
  l'écouteur sur le seul dispatcher `api`, à la priorité 129, couvre tous les endroits où un JWT est accepté.
- Constats annexes du plan, non corrigés : même défaut de format sur `/api/oauth/revoke` ;
  `RateLimiterLockFailureListener` (priorité 16) passe avant l'écouteur de la tâche 3 ; trois classes de la
  couche Application importent une exception DBAL ; le nom `CredentialsVersionClaimListener` deviendra imprécis
  après la tâche 4.
- Ticket : #732, « Spec 0007 — Suivi : relectures de « Mes connexions MCP » (#650) ». Parent #379, phase 2.
  Préalable de la tâche 14 (#653). Spec : `.claude/specs/0007-mcp-server.md`.
- Branche : `feature/spec-0007-732-suivis`, coupée le 2026-11-29 de `origin/feature/379-mcp-paliers`, tête
  `69373799` (fusion de la PR #782, T13). Pas d'amont configuré, branche non poussée. La PR visera la mère,
  jamais `develop`. #732 se ferme à la main après la fusion.
- **Arbre de travail** : l'arbre principal `/home/ghostotof/dev/cp-ghostotof`, sur la branche (voie V1, le
  worktree `cp-ghostotof-732` a été retiré le 2026-11-29). Les cibles `make` testent donc la branche.
  Lancer `docker compose restart backend frontend` avant les premiers tests (bind-mount après un `switch`).
- Point fixe de relecture : `e3205512` (relecture complète sur `51c5fdc1`, micro-série jusqu'à `e3205512`).
  Base de diff de la branche : `69373799`.

## Décisions de l'utilisateur (2026-11-29)

- Plan d'abord (étape 04), puis implémentation.
- Une session neuve pour ce ticket : `/clear`, puis `/cpg-dev reprise 732`.
- Toutes les recommandations du plan ont été retenues :
  - point 1 : clos par #748, sans tâche ;
  - point 2 : limite n° 10 de `mcp-oauth-revocation-personne.md` ;
  - point 3 : `v-show` dans `AppHeader.vue` ;
  - point 5 : revendication `aid`, une revendication absente est tolérée, le refus est audité ;
  - point 6 : voie A (format OAuth seul) ;
  - point 7 : découpes proposées ;
  - tests : voie V1.

## Ce que le plan doit couvrir (texte du ticket)

Les six points restants (le point 4 est traité par #748). Pour chacun : corriger, ou laisser comme limite
acceptée avec la raison écrite dans la règle concernée. Ce choix est à rendre au fil principal sous forme de
question, avec les compromis.

1. Rafale de 401 sur du contenu public après un changement de mot de passe (CR5, sévérité basse, confiance
   moyenne).
2. `ReauthenticationRequiredException::afterAPasswordChange()` partage son `type` avec le cas « plus de dix
   minutes » (CR7, sévérité basse, confiance haute). Chemin inatteignable aujourd'hui.
3. `AppHeader.vue` : des `aria-controls` visent des menus rendus en `v-if` (CR9). À traiter dans un motif
   « disclosure » commun.
5. JWT d'un compte supprimé puis recréé sous le même identifiant, car `user_id_claim` vaut le `username`
   (F-F, sévérité basse, confiance moyenne). Piste : l'UUID dans le JWT. **Sensible** (authentification).
6. 500 hors format OAuth au point de jeton quand l'interblocage F1 désigne l'échange comme victime (S3). Limite 4
   de `mcp-oauth-revocation-personne.md`. **Sensible**.
7. Règles près du plafond de 50 000 octets. Mesuré le 2026-11-29 : `security-user.md` fait 48 037 octets et
   `mcp-oauth-cycle-de-vie.md` 49 422 octets (il était à 46,8 Ko). À découper par sous-domaine **avant** tout
   ajout dans ces règles, selon la procédure de #605.

Critères d'acceptation : un test rouge avant chaque correction. Doivent être verts : `make back-test`,
`make back-quality`, `make front-test`, `make front-lint`, `make front-build` et `tools/check-claude-rules.sh`.

## Interdits des briefs

- Ne jamais lire `.env.local`, `.env.test.local`, `config/jwt/*`, `CLAUDE.local.md` ni aucun fichier de secret.
- Ne jamais nommer l'auteur ni un compte réel, que ce soit dans le dépôt, une issue ou un artefact.
- Ne jamais relire à la main une règle `.claude/rules/mcp*.md` (budget de contexte). Aucun `Read` dans
  `backend/src/Mcp/` ni `backend/tests/Mcp/` : `grep` et `git diff` suffisent, ou bien `sed` après un premier
  `Read`.
- Agents : jamais `git checkout`, `switch`, `stash`, `reset --hard` ni `clean`. Jamais `[skip ci]` ni ses variantes.
  Un commit par tâche, avec les fichiers nommés, jamais `git add -A`.
- Aucun secret en dur dans un test : utiliser `TestKeys::material()` ou `TestCredentials`. Ne jamais affaiblir
  `ApiRouteExposureTest`, `RouterScopeTest`, les tests de parité ni les gardes du frontend.
- PHPStan et Rector se lancent avec `-u dev` dans le conteneur backend. Push, PR et fusion seulement avec
  l'accord explicite de l'utilisateur, donné action par action.
