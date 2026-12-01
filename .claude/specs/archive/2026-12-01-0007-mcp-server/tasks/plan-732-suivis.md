# Suivis de « Mes connexions MCP » (#732) — plan d'implémentation

> **Pour l'agent qui exécute :** sous-skill requise : `superpowers:subagent-driven-development`
> (recommandée) ou `superpowers:executing-plans`, tâche par tâche. Les étapes sont des cases à cocher
> (`- [ ]`). Tests écrits avec `superpowers:test-driven-development` (arbitrage du profil), jamais
> `mattpocock-skills:tdd`.

**But :** solder les six constats encore ouverts du ticket #732 (points 1, 2, 3, 5, 6, 7 ; le point 4 est
traité par #748), chacun soit corrigé avec un test rouge d'abord, soit écrit comme limite acceptée dans la
règle de sa zone.

**Architecture :** aucune structure nouvelle. Deux règles `.claude/rules/` sont découpées par sous-domaine
(procédure #605) avant tout ajout de texte ; deux corrections de sécurité s'ajoutent comme écouteurs
d'infrastructure (un `kernel.exception` borné à la route `oauth_token`, un `CheckPassportEvent` sur le
dispatcher du firewall `api`) ; une correction d'accessibilité remplace trois `v-if` par `v-show` dans
`AppHeader.vue`.

**Pile :** PHP 8.5, Symfony 8.1, LexikJWT 3.2, league/oauth2-server 9.4, Doctrine ORM 3 sur PostgreSQL,
**PHPUnit** (backend) ; Vue 3, TypeScript, **Vitest** et @vue/test-utils (frontend).

**Spec :** `.claude/specs/0007-mcp-server.md` (phase 2) et le corps du ticket #732 (`gh issue view 732 --json
title,body`). Décisions : `docs/adr/0003-paliers-d-acces.md`, `docs/adr/0006-serveur-mcp.md`. Reprise :
`tasks/reprise-732.md`.

**Branche :** `feature/spec-0007-732-suivis`, coupée de `origin/feature/379-mcp-paliers` (base de diff
`69373799`). La PR vise la branche mère `feature/379-mcp-paliers`, jamais `develop` ; #732 se ferme à la main.

## Contraintes globales

- Une tâche = un commit. Aucun `[skip ci]` ni variante. Jamais `git add -A`.
- Un test rouge avant chaque correction de comportement, lancé et vu rouge pour la cause annoncée, puis vert.
- Critères d'acceptation du ticket : `make back-test`, `make back-quality`, `make front-test`,
  `make front-lint`, `make front-build` et `tools/check-claude-rules.sh` verts.
- Aucune règle ni `.claude/CLAUDE.md` au-delà de 50 000 octets (`tools/check-claude-rules.sh`,
  `MAX_RULE_BYTES=50000`) ; chaque glob de `paths:` correspond à au moins un fichier suivi, sans accolade.
- **Le point 7 passe avant tout ajout de texte à `security-user.md` ou `mcp-oauth-cycle-de-vie.md`.**
- Ne jamais affaiblir `ApiRouteExposureTest`, `RouterScopeTest`, les tests de parité d'environnement ni les
  gardes du frontend. Sécurité et routes déclarées pour tous les environnements (#659).
- Aucun secret en dur dans un test : `TestKeys::material()` / `TestCredentials`. Ne lire ni `.env.local`,
  ni `.env.test.local`, ni `config/jwt/*`, même par un `grep -r`.
- Ne jamais nommer l'auteur ni un compte réel, dans le code, une règle, un test ou un message de commit.
- PHPStan, Rector et Psalm se lancent avec `-u dev` dans le conteneur backend.
- Zone MCP (`backend/src/Mcp/`, `backend/tests/Mcp/`, `.claude/rules/mcp*.md`) : lire par `grep` et
  `sed -n` ; un `Read` d'un fichier de cette zone charge environ 180 Ko de règles.
- PHP : `declare(strict_types=1)`, tout typé, exceptions explicites, classes `final readonly` quand c'est
  possible, imports triés (`ImportsStaySortedTest`).

## Points de vigilance de la relecture

Cinq conditions que le ticket implique sans les nommer ; chacune a son test dans la tâche qui porte le code.

1. **Une exception HTTP au point de jeton** (405 d'un `GET`, 4xx) doit garder sa réponse actuelle : seule une
   panne devient `server_error`. Test : tâche 3, `testAnHttpExceptionIsLeftAlone` et
   `TokenControllerTest::testAGetIsA405InJson` inchangé.
2. **Le 500 `server_error` ne dit rien de la cause** (ni `SQLSTATE`, ni `40P01`, ni nom de table) et la panne
   reste journalisée par le noyau. Test : tâche 3, assertions de corps et test d'inscription (priorité).
3. **Une session ouverte avant le déploiement** (JWT sans revendication de compte) ne saute pas à la mise en
   production. Test : tâche 4, `testATokenWithoutAccountClaimIsServed`.
4. **Le jeton de l'accès de base** (aucun compte) n'est ni refusé ni marqué. Test : tâche 4,
   `testTheBaseAccessTokenCarriesNoAccountClaim`.
5. **Un menu fermé ne livre pas ses liens** : masqués, ni lus ni atteignables au clavier, et les lecteurs de
   test qui lisaient « rien dans le DOM » lisent « rien de visible ». Test : tâche 5, `isVisible()`.

---

## État des lieux, point par point

Chaque point donne le mécanisme vérifié dans le code, les deux voies, la recommandation. Les arbitrages
sont rendus à l'utilisateur (section « Décisions attendues ») ; les tâches ci-dessous déroulent la voie
recommandée, et chaque point dit ce qui change si l'autre voie est retenue.

### Point 1 — rafale de 401 sur du contenu public (CR5)

- **Vérifié :** `backend/src/Security/Authentication/Infrastructure/Security/PublicRouteIgnoresRefusedSessionListener.php`
  (#748, R35) répond déjà au constat. Sur `LoginFailureEvent` du dispatcher `api`, priorité -1024, la
  réponse devient `null` quand l'`AccessMap` n'exige rien : une route publique sert un cookie refusé comme
  l'anonyme, sans toucher au cookie ; la première route protégée répond 401 et efface `BEARER` et
  `XSRF-TOKEN`. Tests existants :
  `SessionBeforePasswordChangeTest::testAClosedSessionIsServedAsAnonymousOnAPublicRouteAndClearedByTheFirstProtectedOne`,
  `PublicRouteIgnoresRefusedSessionTest::testATokenOfADeletedAccountIsServedOnAPublicReadAndClearedByTheFirstProtectedRoute`,
  invariants n° 8 à 10 de `ApiRouteExposureTest`.
- **Voie corriger :** rien à corriger, aucun test rouge possible (le comportement demandé est déjà pincé).
- **Voie limite :** le résidu (une ligne d'audit par lecture publique d'une session close, C5-1) est déjà
  écrit dans `security-authentication-sessions.md` et dans le docblock de
  `SessionBeforePasswordChangeRefusalListener`.
- **Recommandation :** clore le point comme « traité par #748 », sans tâche ni commit ; le dire dans le corps
  de la PR. Avantage : aucun code. Inconvénient : aucun. Confiance haute. Coût : 0 fichier.

### Point 2 — `afterAPasswordChange()` partage le `type` `reauthentication-required` (CR7)

- **Vérifié :** `backend/src/Mcp/Connection/Domain/Exception/ReauthenticationRequiredException.php` a deux
  fabriques et un seul `problemType()`. `ConsentService::refuseASessionOlderThanThePasswordChange()`
  (`Application/ConsentService.php`, l. 179-195) lève la seconde. Le frontend traduit ce `type` par
  `oauthConsent.errors.reauthenticationRequired` (« … date de plus de dix minutes … », `fr.json`/`en.json`
  l. 940) via `HttpOAuthConsentRepository.ts` l. 62. **Inatteignable par HTTP** : `/api/oauth/consent` est
  sous le firewall `api`, dont `SessionBeforePasswordChangeRefusalListener` refuse cette session d'abord
  (401 commun d'une session finie). Seul un appel direct du service l'atteint
  (`ConsentServiceTest::testASessionAuthenticatedBeforeAPasswordChangeIsRefusedReauthentication`,
  `AccountWideRevocationTest` l. 482-500).
- **Voie corriger :** un `type` propre (exception dédiée ou discriminant), une erreur de domaine frontend,
  une clé i18n dans les deux langues. Test rouge PHPUnit : `ConsentServiceTest` attend
  `/errors/session-closed-by-password-change`, rouge car `problemType()` rend `reauthentication-required`.
  Test rouge Vitest : `HttpOAuthConsentRepository.spec.ts` attend la nouvelle erreur, rouge car le `type`
  inconnu tombe dans l'erreur générique. Coût : 2 fichiers backend, 2 tests backend, 5 fichiers frontend,
  2 locales, 3 specs — environ 14 fichiers pour un texte que personne ne peut voir.
- **Voie limite :** une limite n° 10 dans `.claude/rules/mcp-oauth-revocation-personne.md`, section
  « Accepted limits » (40 198 octets, marge suffisante). Texte dans la tâche 6.
- **Recommandation :** limite acceptée. Avantage : aucun code mort de plus, le chemin reste pincé par ses
  deux tests. Inconvénient : si le consentement sort un jour de derrière le firewall `api`, le mauvais
  message redevient visible — la limite le dit. Confiance haute, sévérité basse.

### Point 3 — `AppHeader.vue` : trois panneaux en `v-if` désignés par `aria-controls` (CR9)

- **Vérifié :** `frontend/src/presentation/layout/AppHeader.vue` — menus de groupe (bouton l. 262-263,
  liste l. 274 `v-if="openGroupLabel === entry.label"`), menu du compte sous 768 px (bouton l. 437-438,
  liste l. 449 `v-if="ACCOUNT_MENU === openGroupLabel"`), navigation mobile (bouton l. 537-538, `<nav>`
  l. 575 `v-if="isMobileMenuOpen"`). Fermé, chaque `aria-controls` nomme un élément absent.
  `AccountMenu.vue` a été corrigé en `v-show` par R5a, et `.claude/rules/frontend-a11y.md` l. 104 écrit la
  règle pour lui seul. Aucun composable « disclosure » commun n'existe.
- **Voie corriger :** `v-show` sur les trois panneaux. Test rouge Vitest dans
  `frontend/tests/presentation/layout/AppHeader.spec.ts` : menus fermés, chaque `aria-controls` de l'en-tête
  désigne un élément du DOM — rouge car `#mobile-nav`, `#account-menu` et les `nav-group-*` sont retirés par
  `v-if`. Coût : 3 mots dans le composant, mais une vingtaine d'assertions du spec lisent « absent du DOM »
  (`#mobile-nav` l. 345, 361, 517 ; `#account-menu` l. 944, 990, 1017 ; liens de groupe l. 421-451 ; liens
  cherchés sans portée l. 385, 612, 869-914) et passent à « non visible ». 2 fichiers, plus la règle.
  Effet sur le rendu : les trois listes sont montées à chaque page (une trentaine de nœuds, coût négligeable).
- **Voie limite :** écrire dans `frontend-a11y.md` que les trois panneaux gardent `v-if`. Raison possible :
  axe-core accepte un `aria-controls` vers un élément absent quand `aria-expanded="false"` (à confirmer
  dans sa règle `aria-valid-attr-value` avant de l'écrire).
- **Recommandation :** corriger. Avantages : un seul motif pour les quatre disclosures de l'en-tête, la règle
  R5a cesse d'avoir une exception dans le fichier voisin. Inconvénients : le coût est dans le spec (portées
  de sélecteur à resserrer), et un composable commun n'est pas justifié pour trois lignes (non proposé).
  Confiance moyenne-haute, sévérité basse.

### Point 5 — JWT d'un compte supprimé puis recréé sous le même identifiant (F-F) — **sensible**

- **Vérifié :** `lexik_jwt_authentication.yaml` n'a pas de `user_id_claim` : le JWT porte `username`, et
  `CpgUserRepository::loadUserByIdentifier()` recharge par nom. `CredentialsVersionClaimListener` pose
  `cv` ; `SessionBeforePasswordChangeRefusalListener` (`CheckPassportEvent`, dispatcher `api`, priorité 128)
  compare par `CpgUser::claimsAStaleCredentialsVersion()`. Un compte créé par `app:user:create`
  (`CpgUserRegistrar`) ou invité en attente a la version 0 : le JWT d'un compte supprimé
  (`CpgUserAdministrator::delete()`, `PendingInvitationPurger`) sert donc le compte recréé sous le même nom
  pendant sa durée restante (`token_ttl: 3600`), avec les rôles du nouveau compte. Aucun `UserChecker`
  maison. Une réinvitation à la même adresse redonne le même nom (`UsernameGenerator::generateFromEmail`).
- **Voie corriger :** le JWT porte l'UUID du compte, comparé à chaque requête. Test rouge PHPUnit
  fonctionnel : compte créé, connexion, ligne supprimée, compte recréé sous le même nom, `GET /api/me` avec
  l'ancien cookie — attendu 401, rouge aujourd'hui (200 avec les données du nouveau compte : le fournisseur
  charge par nom, les versions valent 0 des deux côtés). Coût : 4 fichiers créés, 4 modifiés, 5 tests,
  2 règles, l'ADR 0003. Compatibilité : une revendication absente est tolérée (jeton d'avant le
  déploiement, mort au plus tard 3600 s + 5 s après), comme `cv` absente vaut 0.
- **Voie limite :** l'écrire dans `.claude/rules/security-authentication-sessions.md` (22 270 octets) :
  « A JWT outlives the deletion of its account for at most `token_ttl`, and serves an account recreated
  under the same username within that hour; it takes a `ROLE_SUPER` deletion followed by a re-invitation of
  the same address or `app:user:create`. »
- **Écartés :** `user_id_claim` réglé sur l'UUID (il faudrait que `getUserIdentifier()` rende l'UUID, donc
  toucher `json_login`, le fournisseur en chaîne et l'accès de base) ; la revendication standard `sub` (un
  lecteur la prendrait pour l'identifiant par lequel le fournisseur charge, qui reste `username`).
- **Recommandation :** corriger. Avantages : ferme le cas où un compte est supprimé parce que compromis puis
  réinvité dans l'heure ; aucune lecture de plus (le passeport porte déjà le payload et le compte).
  Inconvénients : touche l'authentification de toute l'API ; un événement d'audit de plus. Confiance
  moyenne, sévérité basse à moyenne.

### Point 6 — 500 hors format OAuth au point de jeton (S3) — **sensible (concurrence)**

- **Vérifié :** `backend/src/Mcp/Connection/Presentation/Controller/TokenController.php` ne rattrape que
  `OAuthServerException`. Une `DriverException` (interblocage `40P01` de la limite n° 4 de
  `mcp-oauth-revocation-personne.md`, panne de base) sort par le noyau en `application/problem+json` avec un
  `type`. La transaction est annulée, le code reste échangeable
  (`TokenControllerTest::testAFailedExchangeLeavesNoTokenAndTheCodeExchangeable` attend un 500 nu). Le port
  `App\Shared\Application\DeadlockRetryInterface` existe ; `TransactionInterface` interdit Doctrine à la
  couche Application.
- **Voie A — le format seul :** toute panne (non-`HttpExceptionInterface`) sur la route `oauth_token` répond
  500 `{"error":"server_error"}` en `application/json`, `Cache-Control: no-store`, par un écouteur
  `kernel.exception` d'infrastructure. Test rouge PHPUnit : le test existant renforcé par
  `assertOAuthError($failed, 500, 'server_error')`, rouge car le `Content-Type` est
  `application/problem+json` et le corps porte `type` sans `error`. Coût : 1 classe, 2 tests, 1 test
  modifié, 2 règles retouchées.
- **Voie B — relancer l'échange une fois** (`DeadlockRetryInterface` autour de `transaction->run()`), plus
  la voie A en filet. L'échange victime finirait en `400 invalid_grant`. Coûts et pièges mesurés :
  `respondToAccessTokenRequest()` écrit dans le flux de la réponse PSR-7 avant que
  `supersedeOthersOf()` n'échoue — une relance avec la même réponse écrirait le JSON deux fois, il faut
  donc une réponse neuve par essai (signature de `TokenEndpointInterface::respond()` à changer) ;
  `AccountWideRevocationDeadlockTest` change (sortie 1 `refused` au lieu de 3 `failed 40P01`) ; la limite
  n° 4 et le docblock du port sont à réécrire. Environ 8 fichiers, sur le chemin le plus délicat du serveur
  d'autorisation.
- **Voie C — limite gardée :** la limite n° 4 le dit déjà ; rien à écrire. À noter : la RFC 6749 §5.2 ne
  définit pas `server_error` pour le point de jeton (un 500 HTTP y est une réponse valide) ; le défaut est
  de confort pour le client, pas de conformité.
- **Recommandation :** voie A. Avantages : ferme le constat pour **toute** panne, pas le seul interblocage ;
  aucun changement d'ordre de verrous ; le client qui renvoie sa demande obtient ce que la voie B lui
  aurait donné, puisque le code n'est pas consommé. Inconvénients : la phrase « the exchange side is not
  retried » reste vraie ; un écouteur de plus sur `kernel.exception`. Confiance moyenne-haute, sévérité basse.

### Point 7 — deux règles près du plafond

- **Vérifié :** `.claude/rules/security-user.md` 48 037 octets, `.claude/rules/mcp-oauth-cycle-de-vie.md`
  49 422 octets, plafond 50 000. Précédents de découpage : `security-authentication.md` (#650),
  `mcp-oauth-audits.md` et `mcp-oauth-purge.md` (#726).
- **Voie corriger :** découper par sous-domaine, texte déplacé à l'identique (tâches 1 et 2). Pas de test
  rouge : aucun comportement ne change ; le contrôle est un `diff` vide entre le bloc d'origine et le bloc
  déplacé, puis `tools/check-claude-rules.sh` vert.
- **Voie limite :** impossible dès qu'une autre tâche ajoute du texte (les tâches 3 et 4 en ajoutent à des
  règles voisines, et toute suite en ajoutera à celles-ci).
- **Recommandation :** corriger, en premier. Après découpage : `security-user.md` ≈ 13 Ko,
  `mcp-oauth-cycle-de-vie.md` ≈ 30 Ko. Inconvénient : des `paths:` resserrés peuvent ne plus charger un
  paragraphe pour un fichier qu'il régit — l'étape de contrôle de chaque tâche le vérifie. Confiance haute.

### Coût mesuré de la voie recommandée

| Point | Voie | Fichiers créés | Modifiés | Tests | Sensible |
|---|---|---|---|---|---|
| 1 | traité par #748 | 0 | 0 | 0 | non |
| 2 | limite | 0 | 1 règle | 0 | non |
| 3 | corriger | 0 | 1 composant, 1 règle | 1 spec Vitest (≈ 20 assertions revues) | non |
| 5 | corriger | 3 classes, 1 test | 3 classes, 2 règles, ADR 0003 | 5 PHPUnit | **oui** (authentification, JWT) |
| 6 | corriger (A) | 1 classe, 1 test | 2 règles | 2 PHPUnit modifiés, 1 ajouté | **oui** (concurrence, OAuth) |
| 7 | corriger | 3 règles | 2 règles, `.claude/CLAUDE.md`, renvois | script de contrôle | non |

---

## Exécuter les tests du worktree (à arbitrer, non tranché)

Les cibles `make` lancent `docker compose exec` dans la pile de l'arbre principal
(le clone d'origine, hors du worktree ; branche `feature/spec-0007-t13-backoffice-mcp`, propre) : ses
conteneurs montent **son** `./backend` et **son** `./frontend`, pas le worktree. Le worktree n'a ni
`backend/vendor`, ni `frontend/node_modules`, ni `backend/var`, ni `.env.local`, ni `.env.test.local`, ni
`config/jwt/`.

| Voie | Comment | Avantages | Inconvénients |
|---|---|---|---|
| **V1 — travailler dans l'arbre principal** | Avec l'accord de l'utilisateur : `git worktree remove` du worktree (git refuse de sortir une branche déjà sortie ailleurs), puis `git switch feature/spec-0007-732-suivis` dans l'arbre principal, `docker compose restart backend frontend`. | Les cibles `make` valent telles quelles ; dépendances, clés JWT et fichiers locaux déjà là ; aucune commande nouvelle. | Occupe l'arbre principal et l'IDE ; une seule session de projet à la fois sur ce dépôt ; le classificateur a refusé un `git switch` non demandé le 2026-11-29. |
| **V2 — conteneurs jetables depuis le worktree** | Dans le worktree : `docker compose run --rm --no-deps -u dev backend <commande>` et `docker compose run --rm --no-deps frontend <commande>`. Même nom de projet (`.env`), donc même réseau et mêmes `database` / `rabbitmq` ; les montages se résolvent sur le worktree. Une fois : `composer install`, `npm ci`, `init-symfony` (crée les deux fichiers locaux sans rien afficher), `lexik:jwt:generate-keypair`. | L'arbre principal reste libre ; deux branches testables. | Non vérifié à l'étape 04 (aucune commande Docker qui écrit) : le nom du conteneur jetable face à `container_name` est à constater au premier lancement ; base de test partagée avec l'arbre principal (jamais les deux suites en même temps) ; une dizaine de minutes et plusieurs centaines de Mo ; les cibles `make` ne sont pas utilisées telles quelles. |
| **V3 — pile relancée depuis le worktree** | `make down` dans l'arbre principal, puis `make up` dans le worktree, avec la mise en place de V2. | Cibles `make` fidèles. | Arrête la pile de l'utilisateur ; même mise en place que V2. |

Recommandation : V1 si l'arbre principal n'a pas d'autre usage pendant le ticket (zéro mise en place, aucun
risque de montage menteur), sinon V2. Confiance moyenne.

**Notation des tâches.** `PHPUNIT` désigne `php bin/phpunit` dans le conteneur backend, utilisateur `dev` :
`docker compose exec -u dev backend php bin/phpunit` (V1, V3) ou
`docker compose run --rm --no-deps -u dev backend php bin/phpunit` (V2). `VITEST` désigne `npm test --`
dans le conteneur frontend, de la même manière. Les vérifications de fin de tâche citent les cibles `make`
du ticket ; en V2, lancer leur recette (`Makefile` l. 110-140) par `docker compose run`.

---

## Tâches

Ordre : 1 et 2 (point 7) d'abord, puis 3 (point 6), 4 (point 5), 5 (point 3), 6 (point 2). Le point 1 n'a
pas de tâche. Chaque message de commit finit par les lignes d'attribution de la session qui exécute.

### Tâche 1 — découper `security-user.md` (point 7)

**Fichiers :**
- Créer : `.claude/rules/security-user-cas-d-usage.md`, `.claude/rules/security-user-invitation.md`
- Modifier : `.claude/rules/security-user.md`, `.claude/CLAUDE.md` (table des règles), et chaque renvoi
  dont le passage cité a déménagé

**Interfaces :**
- Produit : deux noms de règles que les tâches 4 et 6 citent ; `security-user.md` retombe vers 13 Ko.

- [ ] **Étape 1 : vérifier les frontières du bloc.** `sed -n '73p;244p;410p' .claude/rules/security-user.md`
  doit afficher, dans l'ordre, des lignes commençant par ``  - `Application/` use cases``,
  `  - **The invitation token is created by the Messenger handler` et ``  - `Infrastructure/` —``. Sinon,
  retrouver ces trois lignes et ajuster les numéros des étapes suivantes.

- [ ] **Étape 2 : créer `security-user-cas-d-usage.md`** — frontmatter, titre, citation, puis les lignes
  73 à 243 de l'originale, indentation comprise, par `sed -n '73,243p'` (jamais retapées).

```markdown
---
paths:
  - "backend/src/Security/User/Application/**"
  - "backend/tests/Security/User/Application/**"
  - "backend/src/Security/User/Domain/Entity/CpgUser.php"
  - "backend/src/Security/User/Infrastructure/Doctrine/**"
  - "backend/tests/Security/User/Infrastructure/Doctrine/**"
  - "backend/src/Security/User/Infrastructure/ApiPlatform/**"
---

# Backend — `Security/User`: the `Application/` use cases, the account locks, the credentials version

> Split out of `.claude/rules/security-user.md` by #732 (48 037 bytes, 1 963 short of
> `tools/check-claude-rules.sh`'s 50 000; procedure of #605), its text moved verbatim. That rule keeps the
> aggregate, `Infrastructure/`, the CLI command and the index. The index of every rule is at the top of
> `.claude/CLAUDE.md`.
```

- [ ] **Étape 3 : créer `security-user-invitation.md`** de la même manière, avec les lignes 244 à 409.

```markdown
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
---

# Backend — `Security/User`: the invitation token, its Messenger handler, the e-mail that did not leave

> Split out of `.claude/rules/security-user.md` by #732 (procedure of #605), its text moved verbatim. That
> rule keeps the aggregate, `Infrastructure/`, the CLI command and the index. The index of every rule is at
> the top of `.claude/CLAUDE.md`.
```

- [ ] **Étape 4 : réduire l'originale.** Remplacer les lignes 73 à 409 par deux puces de renvoi, au même
  retrait, puis ajouter l'index en fin de fichier et la phrase de découpage à la citation d'en-tête.

```markdown
  - **The `Application/` use cases**, the account locks, the credentials version, `upgradePassword()`:
    `.claude/rules/security-user-cas-d-usage.md`, split out by #732.
  - **The invitation token**, its Messenger handler, a token whose e-mail did not leave, a superseded
    invitation: `.claude/rules/security-user-invitation.md`, split out by #732.
```

```markdown
## Where the rest of this area went

| Part | Holds | Read it before… |
|---|---|---|
| `security-user-cas-d-usage.md` | the `Application/` use cases, the account locks (never inside an open transaction), `CpgUser::credentialsVersion`, `upgradePassword()`, the administration under lock | touching a use case of `Security/User/Application`, an account lock, `replacePassword()`, a backoffice user processor |
| `security-user-invitation.md` | the invitation token created by the Messenger handler, what never reaches the mailer's message or the worker's failure, a token whose e-mail did not leave, a superseded invitation | touching `SendAccountInvitationHandler`, `CpgUserInviter`, `PasswordSetupService`, the invitation e-mail, the pending-invitation purge |

What stays here: the aggregate (`Domain/Entity/CpgUser.php`, `UsernameGenerator`), `Infrastructure/`,
`app:user:create`, « A secret never travels in a URL path ».
```

  Phrase ajoutée à la citation de la ligne 12 : `Split by sub-domain in #732 (point 7, procedure of #605):
  the two parts moved verbatim are listed in « Where the rest of this area went ».`

- [ ] **Étape 5 : contrôler le déplacement à l'identique.**

```bash
diff <(git show HEAD:.claude/rules/security-user.md | sed -n '73,243p') \
     <(sed -n '/^  - `Application\/` use cases/,$p' .claude/rules/security-user-cas-d-usage.md)
diff <(git show HEAD:.claude/rules/security-user.md | sed -n '244,409p') \
     <(sed -n '/^  - \*\*The invitation token is created/,$p' .claude/rules/security-user-invitation.md)
```

  Attendu : aucune sortie pour les deux.

- [ ] **Étape 6 : contrôler que les `paths:` couvrent ce que le texte régit.** Pour chaque nouvelle règle,
  `grep -o '`[A-Za-z/]*\.php`' <règle> | sort -u`, puis vérifier que chaque fichier nommé est atteint par un
  glob de la règle (`git ls-files ':(glob)<glob>'`) ou par l'originale ; ajouter le glob manquant.

- [ ] **Étape 7 : mettre à jour la table de `.claude/CLAUDE.md`** — la ligne `security-user.md` devient
  « `Security/User` — and the index of the two below », suivie de deux lignes pour les nouvelles règles,
  dont les colonnes reprennent « Holds » et « Read it before… » de l'index.

- [ ] **Étape 8 : repointer les renvois.** `git grep -n "security-user\.md" -- . ':!.claude/specs/archive' ':!tasks'`
  (15 occurrences dans 11 fichiers à l'étape 04) ; pour chacune, si le passage cité est dans un bloc
  déplacé, remplacer le nom par celui de la nouvelle règle. Ne rien changer d'autre dans ces fichiers.

- [ ] **Étape 9 : vérifier.** `tools/check-claude-rules.sh` → « Règles .claude/ conformes. » ;
  `wc -c .claude/rules/security-user*.md` → chacune sous 25 000.

- [ ] **Étape 10 : commit.** `git add` des fichiers nommés un par un ;
  `docs(rules): security-user.md découpée par sous-domaine (#732)`.

### Tâche 2 — découper `mcp-oauth-cycle-de-vie.md` (point 7)

**Fichiers :**
- Créer : `.claude/rules/mcp-oauth-rotation-rejeu.md`
- Modifier : `.claude/rules/mcp-oauth-cycle-de-vie.md`, `.claude/rules/mcp.md` (son index des règles MCP,
  « the ten below » devient onze), `.claude/CLAUDE.md`, et chaque renvoi dont le passage a déménagé

**Interfaces :**
- Produit : `mcp-oauth-rotation-rejeu.md`, que la tâche 3 cite ; `mcp-oauth-cycle-de-vie.md` ≈ 30 Ko.

Tout se fait par `sed` et `grep` : aucun `Read` de ces fichiers.

- [ ] **Étape 1 : vérifier les frontières.** `sed -n '145p;330p' .claude/rules/mcp-oauth-cycle-de-vie.md`
  doit afficher des lignes commençant par `- **The refresh is judged under the lock of its connection**` et
  `- **A new grant supersedes the previous one`. Le bloc 145-329 (20 621 octets) contient quatre puces :
  le rafraîchissement jugé sous verrou, la connexion compromise révoquée après le ROLLBACK, la révocation
  d'un rafraîchissement au point de révocation, le code rejoué jugé sous le même verrou.

- [ ] **Étape 2 : créer `mcp-oauth-rotation-rejeu.md`** — l'en-tête ci-dessous puis `sed -n '145,329p'`.

```markdown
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
---

# Backend — `Mcp/Connection`: rotation, replay and token revocation, judged under the connection's lock (#649)

> Decisions: `docs/adr/0006-serveur-mcp.md`, D3 and D6; spec `.claude/specs/0007-mcp-server.md`, phase 2
> (issue #649, tasks 3, 4 and 6). Split out of `.claude/rules/mcp-oauth-cycle-de-vie.md` by #732 (49 422
> bytes, 578 short of `tools/check-claude-rules.sh`'s 50 000; procedure of #605), its text moved verbatim.
> That rule keeps the durations, the expiry, the revocation and its cause, the superseding grant and the
> accepted limits. The index of every rule is at the top of `.claude/CLAUDE.md`.
```

- [ ] **Étape 3 : réduire l'originale** — remplacer les lignes 145 à 329 par une puce de renvoi, dans le
  style des deux renvois déjà présents (l. 430-431) :

```markdown
- **The refresh rotation, a compromised connection, the revocation endpoint and a replayed code** (each
  judged under the lock of its connection): `.claude/rules/mcp-oauth-rotation-rejeu.md`, split out by #732.
```

- [ ] **Étape 4 : contrôler le déplacement.**

```bash
diff <(git show HEAD:.claude/rules/mcp-oauth-cycle-de-vie.md | sed -n '145,329p') \
     <(sed -n '/^- \*\*The refresh is judged under the lock/,$p' .claude/rules/mcp-oauth-rotation-rejeu.md)
```

  Attendu : aucune sortie.

- [ ] **Étape 5 : contrôler les `paths:`**, comme l'étape 6 de la tâche 1.

- [ ] **Étape 6 : table de `.claude/CLAUDE.md` et index de `mcp.md`.** Dans la table, la ligne `mcp.md`
  passe de « the index of the ten below » à « eleven » ; la ligne `mcp-oauth-cycle-de-vie.md` perd
  « rotation and replay under lock » ; une ligne nouvelle : `mcp-oauth-rotation-rejeu.md` | the refresh
  judged under the connection's lock, a compromised connection revoked after the ROLLBACK, the revocation
  endpoint, a replayed code | touching `TokenEndpoint`, a league repository, `TokenUnderConnectionLock`,
  `RevocationController`, `PkceReplayProof`. Dans `mcp.md`, `grep -n "cycle-de-vie" .claude/rules/mcp.md`
  donne la ligne de l'index à dédoubler de la même manière.

- [ ] **Étape 7 : repointer les renvois.** `git grep -n "mcp-oauth-cycle-de-vie\.md" -- . ':!.claude/specs/archive' ':!tasks'`
  (25 occurrences dans 15 fichiers, dont quatre docblocks PHP et `docs/rgpd/registre-traitements.md`) ;
  même règle qu'à la tâche 1. Un docblock PHP modifié ne change que le nom du fichier cité.

- [ ] **Étape 8 : vérifier.** `tools/check-claude-rules.sh` vert ; `wc -c` des deux règles sous 32 000 ;
  `PHPUNIT --filter ImportsStaySortedTest` vert si un fichier PHP a été touché.

- [ ] **Étape 9 : commit.** `docs(rules): mcp-oauth-cycle-de-vie.md découpée, rotation et rejeu à part (#732)`.

### Tâche 3 — une panne au point de jeton répond `server_error` au format OAuth (point 6, voie A) — sensible

**Fichiers :**
- Créer : `backend/src/Mcp/Connection/Infrastructure/Http/TokenEndpointFailureListener.php`
- Créer : `backend/tests/Mcp/Connection/Infrastructure/Http/TokenEndpointFailureListenerTest.php`
- Modifier : `backend/tests/Mcp/Connection/Presentation/Controller/TokenControllerTest.php`
- Modifier : `.claude/rules/mcp-oauth-revocation-personne.md` (limite n° 4, l. 367-370),
  `.claude/rules/mcp-oauth.md` (l. 165, la panne forcée par un déclencheur)

**Interfaces :**
- Consomme : `DrivesTheOAuthFlow::assertOAuthError(Response, int $status, string $error)`,
  `exchange(string $code, array $overrides = [])`, `json(Response): array`, `countRows(string $sql): int` ;
  dans `TokenControllerTest`, `refuseRefreshTokenInserts()`, `allowRefreshTokenInserts()`,
  `assertNoTokenIssued()`.
- Produit : `TokenEndpointFailureListener::ROUTE = 'oauth_token'` ; aucune autre tâche n'en dépend.

- [ ] **Étape 1 : écrire les tests rouges (PHPUnit).**

Dans `TokenControllerTest` : dans `testAFailedExchangeLeavesNoTokenAndTheCodeExchangeable` et dans son
pendant du rafraîchissement (`testAFailedRefresh…`), remplacer l'assertion du statut 500 par :

```php
$this->assertOAuthError($failed, Response::HTTP_INTERNAL_SERVER_ERROR, 'server_error');
self::assertSame(['error', 'error_description'], array_keys($this->json($failed)));
```

Ajouter :

```php
public function testAnExchangeAbortedByADeadlockAnswersServerErrorWithoutNamingItsCause(): void
{
    $code = $this->grantedCode();
    // Le déclencheur de panne, levé avec l'état SQL d'un interblocage : une vraie
    // DeadlockException du pilote, sans service remplacé dans le conteneur (le
    // client de test redémarre le noyau entre deux requêtes, un double y serait perdu).
    $this->refuseRefreshTokenInserts(sqlState: '40P01');

    $failed = $this->exchange($code);

    $this->assertOAuthError($failed, Response::HTTP_INTERNAL_SERVER_ERROR, 'server_error');
    foreach (['40P01', 'SQLSTATE', 'deadlock', 'mcp_'] as $leak) {
        self::assertStringNotContainsStringIgnoringCase($leak, (string) $failed->getContent());
    }
    $this->assertNoTokenIssued();
    self::assertSame(0, $this->countRows('SELECT COUNT(*) FROM mcp_authorization_code WHERE revoked_at IS NOT NULL'));

    $this->allowRefreshTokenInserts();
    self::assertSame(Response::HTTP_OK, $this->exchange($code)->getStatusCode());
}
```

`refuseRefreshTokenInserts()` reçoit un paramètre `string $sqlState = 'P0001'` (l'état par défaut d'un
`RAISE EXCEPTION`), posé dans la fonction du déclencheur par `USING ERRCODE` ; seule une constante du test
y entre. L'interblocage réel de la limite n° 4 survient plus tard dans la transaction (à la révocation des
autres connexions, après que league a écrit le corps) : l'écouteur ne dépend pas du lieu de la panne, et ce
test pince une `DeadlockException` du pilote sans monter deux sessions concurrentes.

Dans `TokenEndpointFailureListenerTest` (test unitaire, `ExceptionEvent` construit à la main) :
`testAFailureOnTheTokenRouteAnswersServerErrorNotStored` (500, `application/json`, `no-store`, deux clés),
`testAnHttpExceptionIsLeftAlone` (`MethodNotAllowedHttpException` : aucune réponse posée),
`testAnotherRouteIsLeftAlone` (`_route` = `oauth_revoke`), `testASubRequestIsLeftAlone`,
`testItRunsAfterTheKernelLoggedTheFailureAndBeforeTheProblemFormat` (lit l'attribut `AsEventListener` de la
classe : priorité strictement inférieure à 0, strictement supérieure à -98).

- [ ] **Étape 2 : les voir rouges.** `PHPUNIT --filter 'TokenControllerTest|TokenEndpointFailureListenerTest'`.
  Attendu : les tests de `TokenControllerTest` échouent sur `assertStringStartsWith('application/json', …)`
  (le noyau rend `application/problem+json` par `ApiProblemResponseListener`) ; ceux de l'écouteur sur la
  classe absente. `testAGetIsA405InJson` reste vert.

- [ ] **Étape 3 : écrire l'écouteur.**

```php
namespace App\Mcp\Connection\Infrastructure\Http;

#[AsEventListener(event: KernelEvents::EXCEPTION, priority: -64)]
final readonly class TokenEndpointFailureListener
{
    public const string ROUTE = 'oauth_token';

    public function __invoke(ExceptionEvent $event): void;
}
```

  Il ne répond que pour la requête principale, la route `ROUTE` et une exception qui n'est pas une
  `HttpExceptionInterface`. Réponse : `JsonResponse` 500, `Cache-Control: no-store`, corps exact
  `{"error":"server_error","error_description":"The authorization server encountered an unexpected condition. The request can be sent again."}`.
  Rien de l'exception dans le corps. Priorité -64 : après `ErrorListener::logKernelException` (0), qui
  journalise la panne en `critical`, avant `ApiProblemResponseListener` (-98) ; poser la réponse arrête la
  propagation. Le docblock dit ces trois raisons, et que la RFC 6749 §5.2 ne définit pas `server_error`
  pour ce point (choix de confort pour le client, aligné sur `OAuthServerException::serverError()` de league).

- [ ] **Étape 4 : les voir verts**, puis `PHPUNIT --filter 'Mcp\\\\Connection'` et
  `PHPUNIT --filter 'EnvironmentParity|ApiRouteExposure|RouterScope'` verts.

- [ ] **Étape 5 : règles.** Limite n° 4 de `mcp-oauth-revocation-personne.md` : remplacer « the OAuth
  client gets a 500 from the token endpoint, outside the OAuth format (no OAuth layer catches a
  `DriverException`) » par « the OAuth client gets a 500 `server_error` in the OAuth format
  (`Infrastructure/Http/TokenEndpointFailureListener`, #732: any failure that is not an HTTP exception,
  nothing of its cause in the body, still logged by the kernel) ». La phrase « The exchange side is not
  retried » reste. Dans `mcp-oauth.md` l. 165, ajouter que ces pannes répondent `server_error` et citer
  l'écouteur. `tools/check-claude-rules.sh` vert.

- [ ] **Étape 6 : qualité.** `make back-quality` vert.

- [ ] **Étape 7 : commit.** `fix(mcp): une panne au point de jeton répond server_error au format OAuth (#732)`.

### Tâche 4 — un JWT ne sert que le compte qui l'a obtenu (point 5) — sensible

**Fichiers :**
- Créer : `backend/src/Shared/Domain/Security/AccountIdClaim.php`
- Créer : `backend/src/Security/Authentication/Infrastructure/Security/SessionOfAnotherAccountRefusalListener.php`
- Créer : `backend/src/Security/Authentication/Infrastructure/Security/SessionOfAnotherAccountException.php`
- Créer : `backend/tests/Security/Authentication/Infrastructure/Security/SessionOfAnotherAccountRefusalListenerTest.php`
- Modifier : `backend/src/Security/User/Domain/Entity/CpgUser.php`,
  `backend/src/Security/Authentication/Infrastructure/Jwt/CredentialsVersionClaimListener.php`,
  `backend/src/Security/Authentication/Application/SecurityAuditLoggerInterface.php`,
  `backend/src/Security/Authentication/Infrastructure/Log/SecurityAuditLogger.php`
- Tests modifiés : `backend/tests/Security/Authentication/SessionBeforePasswordChangeTest.php`,
  `backend/tests/Security/Authentication/Infrastructure/Jwt/CredentialsVersionClaimListenerTest.php`,
  `backend/tests/Security/Authentication/Infrastructure/Log/SecurityAuditLoggerTest.php`, le test unitaire
  de `CpgUser`
- Règles : `.claude/rules/security-authentication-sessions.md`, `.claude/rules/security-authentication-audit.md`,
  `docs/adr/0003-paliers-d-acces.md` (amendement daté)

**Interfaces :**
- Produit :
  - `App\Shared\Domain\Security\AccountIdClaim::NAME = 'aid'`
  - `CpgUser::claimsAnotherAccount(?string $claimedAccountId): bool` — `false` quand la revendication est
    absente (`null`), `true` quand elle diffère de `getId()->toRfc4122()`
  - `SecurityAuditLoggerInterface::sessionRefusedForAnotherAccount(CpgUser $account, ?string $presentedAccountId): void`
    — événement `session-refused-for-another-account`, contexte : le compte courant (comme
    `sessionRefusedAfterCredentialsChange`) et `presentedAccountId` (`null` si illisible) ; jamais le jeton
    ni le nom d'utilisateur
  - `SessionOfAnotherAccountRefusalListener` : `CheckPassportEvent`, `dispatcher: 'security.event_dispatcher.api'`,
    **priorité 129** (juste au-dessus du jugement de la version, qui n'a pas de sens sur un autre compte ;
    sous `UserCheckerListener`, 256)

Pourquoi un second écouteur plutôt que d'étendre `SessionBeforePasswordChangeRefusalListener` (la piste du
ticket) : une responsabilité par classe, aucun renommage d'une classe citée par cinq règles et son test
d'inscription. Inconvénient : deux écouteurs à lire ; même événement, même dispatcher, priorités voisines.

- [ ] **Étape 1 : écrire les tests rouges (PHPUnit).** Dans `SessionBeforePasswordChangeTest`, l'aide
  `replaceTheBearerWith()` reçoit un paramètre de plus, `string|int|null $accountClaim = null`, posé sous
  `AccountIdClaim::NAME` quand il n'est pas `null`. Tests ajoutés :

```php
public function testASessionOfADeletedAccountIsRefusedOnTheAccountRecreatedUnderTheSameUsername(): void
{
    $this->registerTrusted();
    $this->signInAs(self::USERNAME, TestCredentials::plainPassword());
    $this->connection()->executeStatement('DELETE FROM cpg_user WHERE username = :u', ['u' => self::USERNAME]);
    $this->registerTrusted();

    $this->client->request('GET', '/api/me');

    self::assertSame(401, $this->client->getResponse()->getStatusCode());
    // Les deux cookies effacés, comme tout 401 d'une route protégée.
}

public function testTheRefusalAnswersExactlyWhatADeletedAccountAnswers(): void
// même scénario ; le corps et le statut du 401 après suppression sont relevés, puis comparés par
// assertSame à ceux du 401 après recréation : aucun oracle « ce nom existe de nouveau ».

public function testATokenWithoutAccountClaimIsServed(): void
// replaceTheBearerWith($account, 0) sans revendication de compte : GET /api/me → 200.

public function testATokenWithAnUnreadableAccountClaimIsRefused(): void
// replaceTheBearerWith($account, 0, accountClaim: 42) : GET /api/me → 401.

public function testASessionCarryingItsOwnAccountIsServedAndNotAudited(): void
// connexion réelle : GET /api/me → 200, aucune ligne `session-refused-for-another-account`.

public function testTheRefusalIsAuditedWithBothAccountsButNeitherTheTokenNorTheUsername(): void
// une ligne `session-refused-for-another-account` : l'identifiant du compte courant, `presentedAccountId`
// égal à l'UUID du compte supprimé ; ni le JWT ni self::USERNAME dans la ligne.

public function testTheBaseAccessTokenCarriesNoAccountClaim(): void
// POST /api/account/base-access, payload décodé du cookie : pas de clé AccountIdClaim::NAME ;
// une route du palier de base répond 200.
```

  `CredentialsVersionClaimListenerTest` : le payload d'un `CpgUser` porte `AccountIdClaim::NAME` égal à
  `getId()->toRfc4122()`, celui d'un `BaseAccessUser` ne le porte pas. Test de `CpgUser` :
  `claimsAnotherAccount(null)` faux, son propre identifiant faux, un autre UUID vrai, une chaîne quelconque
  vrai. `SessionOfAnotherAccountRefusalListenerTest` : utilisateur non `CpgUser` ignoré ; inscription lue
  dans le conteneur (dispatcher `api` seul, priorité 129), sur le modèle de
  `SessionBeforePasswordChangeRefusalListenerRegistrationTest`. `SecurityAuditLoggerTest` : la ligne et son
  contexte.

- [ ] **Étape 2 : les voir rouges.** `PHPUNIT --filter 'SessionBeforePasswordChangeTest|CredentialsVersionClaimListenerTest|SessionOfAnotherAccount'`.
  Attendu : le premier test répond 200 au lieu de 401 (le fournisseur recharge par nom, les deux versions
  valent 0) ; la revendication illisible répond 200 ; la clé manque dans le payload ; les classes nouvelles
  sont absentes. `testATokenWithoutAccountClaimIsServed` et `testTheBaseAccessTokenCarriesNoAccountClaim`
  sont verts dès maintenant : ce sont des gardes de non-régression, pas des tests rouges.

- [ ] **Étape 3 : implémenter.** `AccountIdClaim` (une constante, docblock : pourquoi `aid` et pas `sub`) ;
  `CpgUser::claimsAnotherAccount()` ; `CredentialsVersionClaimListener` pose aussi la revendication, depuis
  le `CpgUser` de l'événement, jamais relu ; l'écouteur lit le payload du passeport comme son voisin
  (`getAttribute('payload')`), refuse une revendication présente qui n'est pas une chaîne, audite puis lève
  `SessionOfAnotherAccountException` (une `AuthenticationException` dont `getMessageKey()` rend
  `'Invalid credentials.'` : c'est le corps d'un compte supprimé, `{"code":401,"message":"Invalid credentials."}`,
  `AuthenticatorManager::handleAuthenticationFailure()` remplaçant la `UserNotFoundException` par une
  `BadCredentialsException` ; `testTheRefusalAnswersExactlyWhatADeletedAccountAnswers` le pince) ; la méthode d'audit et son
  implémentation, à côté de `sessionRefusedAfterCredentialsChange`.

- [ ] **Étape 4 : les voir verts**, puis `PHPUNIT --filter 'Security'` et
  `PHPUNIT --filter 'ApiRouteExposure|RouterScope|EnvironmentParity'` verts.

- [ ] **Étape 5 : règles et ADR.** Dans `security-authentication-sessions.md`, une puce après celle de la
  version des identifiants : la revendication `aid`, son écrivain, le prédicat, l'écouteur et sa priorité,
  « absent = served » et sa borne (`token_ttl` + `clock_skew` après le déploiement), la réponse identique à
  celle d'un compte supprimé, et « a JWT refresh added some day must carry the original `aid` ». Dans
  `security-authentication-audit.md`, l'événement et ce que sa ligne ne porte jamais. Dans l'ADR 0003, un
  amendement daté du jour de la fusion : le JWT ne sert plus un compte recréé sous le même identifiant
  (#732). `tools/check-claude-rules.sh` vert.

- [ ] **Étape 6 : qualité.** `make back-quality` vert.

- [ ] **Étape 7 : commit.** `fix(security): un JWT ne sert que le compte qui l'a obtenu (#732)`.

### Tâche 5 — les trois panneaux de l'en-tête masqués, pas retirés (point 3)

**Fichiers :**
- Modifier : `frontend/src/presentation/layout/AppHeader.vue` (l. 274, 449, 575)
- Test : `frontend/tests/presentation/layout/AppHeader.spec.ts`
- Règle : `.claude/rules/frontend-a11y.md` (l. 104-107)

**Interfaces :**
- Produit, dans le spec : `visible(wrapper, selector)` — les éléments trouvés dont `isVisible()` est vrai.

- [ ] **Étape 1 : écrire le test rouge (Vitest)**, dans le `describe('AppHeader')` :

```ts
it.each([
  ['anonyme', null],
  ['palier de confiance', { username: 'jane', roles: ['ROLE_TRUSTED', 'ROLE_USER'] }],
  ['administrateur', { username: 'jane', roles: ['ROLE_SUPER', 'ROLE_TRUSTED', 'ROLE_USER'] }],
])('%s : chaque aria-controls désigne un élément du DOM, menus fermés', async (_tier, user) => {
  await primeAuthState(user)
  const { wrapper } = await mountHeader()

  const targets = wrapper.findAll('[aria-controls]').map((toggle) => toggle.attributes('aria-controls'))
  expect(targets.length).toBeGreaterThan(0)
  for (const id of targets) {
    expect(wrapper.find(`[id="${id}"]`).exists(), id).toBe(true)
    expect(wrapper.get(`[id="${id}"]`).isVisible(), id).toBe(false)
  }
})
```

- [ ] **Étape 2 : le voir rouge.** `VITEST tests/presentation/layout/AppHeader.spec.ts`. Attendu : échec sur
  `mobile-nav` (puis `nav-group-*` et `account-menu`), absents du DOM : `v-if`.

- [ ] **Étape 3 : remplacer les trois `v-if` par `v-show`**, sans rien changer d'autre au gabarit. Mettre à
  jour le commentaire de `groupMenuId` et le docblock du menu du compte (l. 93-100) : masqué, non retiré,
  renvoi à `frontend-a11y.md`.

- [ ] **Étape 4 : adapter les lecteurs du spec.** Ajouter `visible()` près de `outsideDesktopMenu`. Chaque
  assertion qui lisait « fermé » par `find(...).exists()).toBe(false)` sur `#mobile-nav`, `#account-menu` ou
  un menu de groupe lit `isVisible()` faux ; chaque recherche de lien sans portée qui rencontre maintenant
  un double masqué (`a[href="/fr/admin"]`, les `TARGET` du lien « Assistant », `nav.d-md-flex a[...]`)
  passe par `visible()`. Aucune assertion supprimée.

- [ ] **Étape 5 : les voir verts.** `VITEST tests/presentation/layout` puis `make front-test`,
  `make front-lint`, `make front-build`.

- [ ] **Étape 6 : règle.** Dans `frontend-a11y.md`, la puce « A disclosure's `aria-controls` must name an
  element that exists » nomme aussi les trois panneaux d'`AppHeader.vue` (#732) et le lecteur `visible()`.
  `tools/check-claude-rules.sh` vert.

- [ ] **Étape 7 : commit.** `fix(a11y): les panneaux de l'en-tête sont masqués, plus retirés du DOM (#732)`.

### Tâche 6 — la limite du `type` partagé, écrite (point 2)

**Fichiers :**
- Modifier : `.claude/rules/mcp-oauth-revocation-personne.md` (section « Accepted limits », après la n° 9)

- [ ] **Étape 1 : ajouter la limite n° 10** :

```markdown
10. **`ReauthenticationRequiredException::afterAPasswordChange()` shares the `type` `reauthentication-required`
    with the ten-minute refusal** (#732, CR7; accepted by the author's arbitration on the plan of #732). The
    consent page would tell a person whose session a password change closed that its authentication is more
    than ten minutes old. Unreachable over HTTP since R1b: `/api/oauth/consent` sits behind the `api` firewall,
    whose `SessionBeforePasswordChangeRefusalListener` refuses that session first (the common 401 of an ended
    session); only `ConsentService` called directly reaches it, which `ConsentServiceTest` and
    `AccountWideRevocationTest` pin. A `type` of its own would cost an exception, a frontend error, a message
    in both locales and their tests, for a text nobody can be shown. Revisit if the consent ever leaves the
    `api` firewall or re-reads the account.
```

- [ ] **Étape 2 : vérifier.** `tools/check-claude-rules.sh` vert.

- [ ] **Étape 3 : commit.** `docs(mcp): le type partagé du refus de réauthentification, limite acceptée (#732)`.

### Clôture (sans commit)

- [ ] `make back-test`, `make back-quality`, `make front-test`, `make front-lint`, `make front-build`,
  `tools/check-claude-rules.sh` : tous verts, sortie lue.
- [ ] `git diff 69373799...HEAD --stat` : aucun fichier hors de ceux que les tâches nomment, plus `tasks/`.
- [ ] Corps de la PR vers `feature/379-mcp-paliers` : le point 1 est traité par #748 (les deux tests cités),
  le point 4 aussi ; les décisions rendues sur les points 2, 3, 5 et 6.
- [ ] Relectures par série, puis les quatre avant la PR (`diff 69373799...HEAD`, jamais un SHA nu) ; audit
  de sécurité sur les tâches 3 et 4.

---

## Décisions attendues de l'utilisateur

Chaque question donne les options, la recommandation, sa confiance et la sévérité du constat.

1. **Point 1** — le clore comme traité par #748, sans code ? Options : clore (recommandé) ; ajouter un test
   de plus. Confiance haute, sévérité basse.
2. **Point 2** — limite acceptée (recommandé, tâche 6) ou `type` propre (≈ 14 fichiers) ? Confiance haute,
   sévérité basse.
3. **Point 3** — corriger en `v-show` (recommandé, tâche 5) ou limite dans `frontend-a11y.md` ? Confiance
   moyenne-haute, sévérité basse.
4. **Point 5** — corriger par la revendication de compte (recommandé, tâche 4) ou limite acceptée ? Sous-choix
   si corrigé : revendication absente tolérée (recommandé) ou refusée dès le déploiement (chaque session
   ouverte saute une fois) ; refus audité (recommandé) ou non (4 fichiers de moins). Confiance moyenne,
   sévérité basse à moyenne. **Sensible.**
5. **Point 6** — voie A, le format seul (recommandé, tâche 3) ; voie B, relance de l'échange ; voie C, limite
   gardée ? Confiance moyenne-haute, sévérité basse. **Sensible.**
6. **Point 7** — les deux découpages tels que proposés (noms, blocs, `paths:`) ? Confiance haute pour les
   blocs, moyenne pour les `paths:` resserrés (vérifiés sur les titres des puces, pas sur chaque paragraphe).
7. **Tests du worktree** — V1, V2 ou V3 ? Recommandation : V1 si l'arbre principal est libre, sinon V2.
   Confiance moyenne.
8. **Finesse du plan** — les tâches 1, 2 et 6 (documentation) et le point 1 (aucune tâche) sont assez
   petits pour se passer d'un plan plus détaillé ; les tâches 3 et 4, sensibles, méritent une relecture du
   plan avant exécution. Recommandation : exécuter tel quel, relire 3 et 4. Confiance moyenne.

## Constats annexes relevés pendant l'instruction

- **`/api/oauth/revoke` a le même défaut que le point de jeton** (une panne y sort en problem+json) : hors
  du constat S3, non traité ici. Confiance moyenne, sévérité basse.
- **Un échec du verrou d'un limiteur de débit sur `/api/oauth/token`** est rendu par
  `RateLimiterLockFailureListener` (priorité 16) avant l'écouteur de la tâche 3, donc hors format OAuth.
  Confiance basse (non vérifié sur cette route), sévérité basse.
- **Trois classes de la couche Application importent déjà une exception DBAL**
  (`UniqueConstraintViolationException`), ce que le docblock de `TransactionInterface` exclut par principe.
  Préexistant, hors périmètre. Confiance haute, sévérité basse.
- **Les lignes d'un compte supprimé non recréé** ne sont auditées que par `Authenticator failed.` du canal
  `security` : la tâche 4 n'y change rien. Confiance haute, sévérité basse.
