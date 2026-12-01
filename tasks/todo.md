# Spec 0007 — Serveur MCP : suivi des tâches

Spec : `.claude/specs/0007-mcp-server.md`. Branche mère : `feature/379-mcp-paliers` (issue #379, dont
chaque tâche est une sous-issue). Une branche par tâche, `feature/spec-0007-t<N>-<slug>`, tirée de la
mère à jour, PR vers la mère. Le détail et les critères de chaque tâche vivent dans son issue ; les
blocages sont des liens natifs GitHub.

**`develop` reçoit la feature deux fois** (décision du 2026-10-19) : après la tâche 6, pour que la
phase 1 parte en release seule ; puis au merge de clôture, qui archive la spec et ce dossier.

## Phase 1 — sans authentification (paliers anonyme et de base)

- [x] Tâche 1 — Socle, `/api/mcp` répond et `get_about` rend sa route (#640) — bloquée par : aucune
- [x] Tâche 2 — Catalogue complet et test d'exposition symétrique (#641) — bloquée par : #640
- [x] Tâche 3 — Prompt `present_for_role` et garde D8 (#642) — bloquée par : #641
- [x] Tâche 4 — Journal `mcp` (IP tronquée) et registre RGPD (#643) — bloquée par : #640
- [x] Tâche 5 — Zone nginx `mcp` et smoke 429 (#644) — bloquée par : #640
- [x] Tâche 6 — Page « Brancher votre assistant » (#645) — bloquée par : #641
- [x] Suivi des relectures de #643 sur les tâches 1 à 3 (#663)
- [x] Suivi : réponses non sollicitées classées autrement que par le SDK (#671) — **avant la sortie
      de la phase 1**
- [x] Suivi : zone `mcpsession` et borne des paramètres (#672) — `0` et l'en-tête vide comptés, la
      révision 2026-07-28 exemptée quelle que soit la décision de #664, `_meta` accepté hors borne
- [x] Suivi : reports de faible sévérité des relectures de #663 et #645 (#673)
- [x] Suivi : objet vide de `JsonToolResult` et décodages JSON multiples par POST (#681) — relecture de #673
- [x] Suivi : `subscriptions/listen` tient un worker php-fpm 30 s, borné par `mcpconn` depuis #672
      (#675) — après la décision de #664, avant la sortie de la phase 1
- [x] Suivi : neutralisation du corpus de l'assistant de parcours alignée sur celle du rôle (#667) —
      neutraliseur commun `TagWordNeutraliser`, sans nonce sur `<documents>` (décision du 2026-10-21)
- [x] Suivi : neutralisation du rôle du prompt contournée — invisibles, crochets, borne avant NFKC (#662)
- [x] Suivi : journaliser la révision sans session 2026-07-28 (#664)
- [x] Suivi de l'audit de #675 : flux longs futurs, ligne d'appel mal attribuée, 4xx du routeur (#678)
- [x] Suivi : la complétion de l'argument `locale` du prompt rend une liste vide (#693) — livré en v0.29.0

### Livraison de la phase 1

- [x] **Fait le 2026-10-21** : PR #685, fusionnée dans `develop` (8a621ab4). **Piège pour la suite** :
      `develop` porte maintenant le commit qui supprime `tasks/` (376ce0bf). Si l'on fusionne
      `develop` dans la mère, ce commit y entre aussi : `plan-t1-socle.md` disparaît sans conflit, et
      `todo.md` entre en conflit modification/suppression. À chaque reprise de `develop` dans la mère,
      restaurer `tasks/` depuis le parent côté mère (`git checkout HEAD -- tasks` avant de conclure la fusion).
      Premier passage vers `develop` : `tasks/` n'y entre jamais. PR d'une branche
      `feature/379-mcp-phase-1` tirée de la mère, où `tasks/` est retiré par un seul commit
      (`git rm -r tasks`) ; la mère le garde. La spec, encore ouverte, entre dans `develop` sous
      `.claude/specs/`. Pas d'archivage : la feature reste ouverte. **Avant** : le secret
      `MCP_D8_AUTHOR_NAME` posé aussi dans les secrets Dependabot (`gh secret set MCP_D8_AUTHOR_NAME
      --app dependabot`, #663) — sinon, une fois `pipeline.yml` dans `develop`, chaque push de Dependabot échoue la garde D8 ;
      `tools/github-settings.sh`, étape `l`, le vérifie
- [x] **v0.28.0 en prod le 2026-10-21** (PR #688, merge e4320a09, images `0.28.0-7cc1b17`, avec PHP
      8.5.12, #687). Smoke préprod : `initialize` sur l'hôte réel, 413 (content-length et chunked),
      `mcpsession` en 429 après 6 POST, `mcp` en 429 problem+json à la 43e requête. Prod, au palier
      anonyme en `curl` : `initialize` 200, `tools/list` (10 outils), `get_about`, `present_for_role`,
      `get_nominative_corpus` refusé, `DELETE` 200.
- [ ] **Reste de la release, à faire par l'auteur** : Claude Code branché en préprod (en-tête Basic,
      secret hors session) ; claude.ai, ChatGPT, Cursor et PhpStorm en prod ; les 429 de la zone `mcp` la
      première semaine (jusqu'au 2026-10-28).
      - 2026-10-22 : l'auteur a branché un Claude Code (environnement non précisé) : outils servis, corpus
        nominatif refusé, comme attendu en phase 1.
      - 2026-10-22, 429 de la zone `mcp` relevés dans les journaux nginx des deux pods de prod depuis la
        release : aucun ; le seul trafic MCP est le smoke `curl` du 2026-10-21. `/stack` affiche PHP 8.5.12.
- [x] Release (détail d'origine) : aucune variable d'hôte à poser — `allowed_hosts` dérive d'`APP_FRONTEND_BASE_URL`
      (`mcp.yaml`), déjà posée par overlay ; l'`initialize` du smoke MCP sur l'hôte public le prouve
      (un 403 dirait qu'il manque) ; smoke 429 lu ; Claude Code branché en préprod (en-tête Basic) ;
      claude.ai, ChatGPT, Cursor, PhpStorm vérifiés en prod ; zone `mcp` (60 req/min par IP) mesurée
      contre les IP de sortie partagées de claude.ai et ChatGPT (#673, point 2) : relever les 429 de la
      zone dans les journaux nginx de prod la première semaine, et rouvrir son débit s'ils tombent sur
      des appels légitimes

## Phase 2 — connexion MCP (palier de confiance)

- [x] Tâche 7 — Recherche : découverte OAuth derrière l'Ingress et autorisation différée (#646) —
      bloquée par : #640 — **2026-10-22 : deux notes sous `docs/research/` (sources et expérience Claude
      Code) ; recommandations validées par l'auteur le même jour**, ADR 0006 D3 amendé, questions ouvertes de
      la spec tranchées, tâches 8, 9, 12 et 14 ajustées dans leurs issues ; PR #692 fusionnée dans la mère (3eae019e)
- [x] Tâche 8 — Émission d'une connexion MCP, client pré-enregistré (#647) — bloquée par : #646 —
      **close le 2026-10-24** : PR #706 fusionnée dans la mère (f47f6cb2), plan `tasks/plan-t8-emission-connexion.md` ;
      `league/oauth2-server` 9.4.1 sans le bundle (décision de l'auteur du 2026-10-23, ADR 0006 D3 amendé),
      serveur d'autorisation, consentement (authentification de moins de 10 min exigée pour accorder),
      métadonnées et leur Ingress, zone nginx `oauth` ; règle `.claude/rules/mcp-oauth.md`. `claude mcp login`
      à froid prouvé contre la stack de dev le 2026-10-24 ; reports rangés sous les tâches 9 à 14
- [x] Tâche 9 — Ouverture du corpus nominatif par la connexion MCP (#648) — bloquée par : #647 —
      **close le 2026-10-25** : PR #708 fusionnée dans la mère (eff0357c), plan `tasks/plan-t9-corpus-nominatif.md` ;
      Bearer relu en base, 401 différé, `securitySchemes`, session liée à sa connexion, `no-store` sur
      `/api/mcp` ; reports rangés sous les tâches 10, 11, 12 et 14 — reports de la tâche 8 : registre RGPD §8 (le fournisseur d'IA du client reçoit les jetons) ;
      `bearer_methods_supported` annoncé avant l'authentificateur ; au point de jeton league lit
      `client_id` dans `Authorization: Basic`, la révocation non
- [x] Tâche 10 — Durée de vie des jetons, rotation et purge (#649) — bloquée par : #647 —
      **faite le 2026-10-26** sur `feature/spec-0007-t10-duree-de-vie` (plan `tasks/plan-t10-duree-de-vie.md`,
      dix tâches relues), PR vers la mère à ouvrir ; règle `.claude/rules/mcp-oauth-cycle-de-vie.md`.
      Durées en configuration (`ConnectionLifetimes`), échéances monotones (`isExpiredAt()`), cause de
      révocation, rotation et rejeu sous le verrou de la connexion, révocation par le client, accord
      remplacé, audits `mcp-connection-revoked` et `mcp-access-token-refused`, purge `app:mcp:purge`.
      Reports traités, tous : ~~(1) un nouvel accord n'éteint pas l'accord précédent~~ (cause
      `superseded`) ; ~~(2) rejeu concurrent d'un code → deux paires~~ (verrou `FOR UPDATE` de la
      connexion, prouvé en processus réels, au lieu de `revokeByHash` rendant le nombre de lignes) ;
      ~~`RevokedOnce` contre `McpConnection::revokedAt`~~ (décision 6 : la connexion se juge, les lignes
      de jetons gardent leur sens) ; ~~course révocation/rafraîchissement en 500~~ (verrou de la
      connexion, ordre des verrous du point de révocation corrigé) ; ~~refus OAuth non journalisés~~ (le
      minimum demandé : révocation par le client, réutilisation, rejeu ; les autres refus de league —
      PKCE, client inconnu, code échu — restent sans ligne, voir plus bas) ; ~~`is*Revoked` lit la carte
      d'identité Doctrine~~ (`HINT_REFRESH`) ; ~~deux horloges~~ (`ClockInterface` juge, `time()` second
      filet) ; ~~réessai du consentement après un 5xx → seconde connexion~~ (remplacée) ;
      ~~`lastUsedAt` écrit au rafraîchissement~~ ; ~~durées 30 j / 90 j en configuration~~ ; ~~bornes au
      passage d'heure non testées~~ (`ConnectionLifetimesTest`, `McpConnectionExpiryTest` ;
      `McpAccessTokenRefusalTest` reste à décalage fixe, voulu, son docblock le dit) ; ~~rafraîchissement
      d'une connexion expirée ou d'un compte déchu~~ (refusé, rien d'écrit) ; ~~refus d'un jeton connu non
      audité~~ (`mcp-access-token-refused`). **Restent, portés ailleurs** : la cause `person` et les
      connexions accumulées visibles et révocables (#650, corps et commentaire) ; ~~l'audit de la
      suppression en cascade des connexions au retrait d'un client~~ (#652, fait le 2026-11-25 : un
      `mcp-connection-revoked` de cause `client-removed` par connexion coupée, puis `mcp-client-removed`). **Portés depuis le
      2026-10-27** : les autres refus OAuth de league non journalisés → #725 ; la connexion jamais utilisée
      d'un double clic sur l'approbation (limite acceptée, à montrer dans #650) → #650, commentaire du
      2026-10-27 ; les quatre limites acceptées du lot C des relectures (deux rafraîchissements légitimes
      simultanés révoquent, l'accord précédent révoqué à l'approbation, le code rejoué jugé avant la liaison
      au client et PKCE, les candidates de la purge verrouillées pendant ses suppressions) → #726 (tranchées le
      2026-10-27 : D1 gardée, D2-D4 corrigées), écrites
      dans la règle `mcp-oauth-cycle-de-vie.md` et la spec. Notes de la release :
      migration `Version20261026120000` (colonne `revocation_cause`, contrainte `CHECK`, index partiel) ;
      troisième commande `app:mcp:purge` au CronJob de ménage quotidien
- [ ] Tâche 11 — « Mes connexions MCP » (#650) — bloquée par : #648 — reports de la tâche 8 :
      connexions accumulées visibles et révocables ; révoquer la connexion, jamais les jetons un à un.
      Reports de la tâche 9 : une connexion MCP survit au changement de mot de passe et de rôles du
      compte (révoquer les connexions du compte, ou comparer `grantedAt` à une date de changement des
      identifiants). **Préalable à l'ouverture publique de la phase 2** (#726, B1).
      Périmètre tranché par l'auteur le 2026-10-28, plan `tasks/plan-t11-mes-connexions.md`, branche
      `feature/spec-0007-t11-mes-connexions` ; traite aussi #730 (piste 1, expiration précoce d'un accord
      jamais échangé). Onze tâches, **sensibles** marquées :
  - [x] 1. Élargir le `CHECK` des causes (`person`, `password-changed`, `trusted-tier-withdrawn`) — **sensible (migration)**
  - [x] 2. `GET /api/me/mcp-connections` : ses connexions, état jugé par `isExpiredAt()` via `McpConnection::deadline()`
  - [x] 3. `DELETE /api/me/mcp-connections/{id}` : cause `person`, 404 indistinct, 204 idempotent, bout en bout — **sensible (sécurité)**
  - [x] 4. Révocation par la personne × rafraîchissement × marquage de la purge, en processus réels — **sensible (concurrence)**
  - [x] 5. Changement de mot de passe → toutes les connexions du compte, port de `Shared`, atomique — **sensible (sécurité, transaction)**
  - [x] 5b. Lien d'invitation qui *remplace* un mot de passe → révocation des connexions, même port, même transaction (décision de l'auteur du 2026-10-28) — **sensible (sécurité, transaction)**
  - [x] 6. Perte de `ROLE_TRUSTED` → toutes les connexions du compte — **sensible (sécurité)**
  - [x] 7. #730 : `code_exchanged_at`, durée `connection_unexchanged` (`PT1H`), troisième borne de la purge — **sensible (migration, concurrence)**
  - [x] 8. La page de consentement dit quel compte accorde
  - [x] 9. Frontend : dépôt et composable des connexions
  - [x] 10. Frontend : page « Mes connexions MCP », route, menu du compte desktop (disclosure) et lien mobile, a11y
  - [x] 11. Documentation (nouvelle règle `mcp-oauth-revocation-personne.md`, spec, registre, `CONTEXT.md`)
  - [x] Fermer #650 et #730 à la main après la fusion (`Closes #n` ne ferme rien vers une base qui n'est pas `main`)
      Notes de la release : migrations `Version20261028120000` (le `CHECK`) et `Version20261028140000`
      (`code_exchanged_at`, rattrapage) avant le rollout ; paramètre `app.mcp.lifetime.connection_unexchanged`.
      Sept questions tranchées par l'auteur le 2026-10-28 (fin du plan) ; seul écart au défaut : vrai menu du compte desktop
  - [x] R1. Relecture F2/F3 (0958fd02, a2787cc4) : cookie antérieur au changement de mot de passe refusé au consentement ; re-hachage conditionnel — **sensible**
  - [x] R1b. Relecture F2 étendu : une session antérieure au changement de mot de passe est refusée par toute l'API (décision de l'auteur du 2026-10-28), ADR 0003 amendé — **sensible**
  - [x] R1c. Relecture R1b côté interface : un 401 du backoffice ferme la session et ramène à la connexion (décision de l'auteur du 2026-10-28), frontend seul
  - [x] R2. Relecture F5 : consentement lié au compte affiché (409)
  - [x] R3. Relecture F6 : liste bornée (non révoquées + 50 dernières terminées)
  - [x] R4. Relecture CR3/F1 : `code_exchanged_at` robuste ; interblocage écrit et épinglé — **sensible**
  - [x] R5. Relecture : corrections mineures et documentation
  - [x] S1. Seconde relecture F-A : version des identifiants dans le JWT — **sensible**
  - [x] S2. Seconde relecture CR1 : un 401 du backoffice ne démonte plus la page
  - [x] S3. Seconde relecture CR4 : relance unique sur interblocage — **sensible**
  - [x] S4. Seconde relecture : liste (tri, instantané), audit du refus, garde `_test`, `redirect` durci, retrait de `credentials_changed_at`
  - [x] S5. Seconde relecture : documentation, découpage de `security-authentication.md` (en sessions, connexion et audit)
      R5a (partie code) et R5b (règles, spec, registre RGPD, plan) faites le 2026-10-28 (plan, « Corrections de relecture »).
      **Notes de la release** (tâche 11, PR de la mère vers `develop`) :
      - **cinq** migrations **avant le rollout**, dans l'ordre : `Version20261028120000` (le `CHECK` des causes de
        révocation, huit valeurs), `Version20261028140000` (colonne `code_exchanged_at` et rattrapage des
        connexions déjà échangées), `Version20261028160000` (colonne `cpg_user.credentials_changed_at`, nulle,
        sans rattrapage ; empreinte n° 38 de `verify.sql`), `Version20261028180000` (colonne
        `cpg_user.credentials_version`, `INT NOT NULL DEFAULT 0`, S1 ; empreinte n° 39) puis `Version20261028200000`
        (retire `credentials_changed_at`, S4 ; **empreinte n° 40, la dernière**) ; la colonne `credentials_changed_at`
        est donc **ajoutée puis retirée dans le même déploiement** (jamais lue par un code livré) ; aucune variable
        d'environnement ;
      - **backend avant frontend** : la décision de consentement porte `accountId` (le `GET` rend `account.id`) ; un
        frontend nouveau devant un backend ancien ne sait pas lire le résumé, une page ancienne restée ouverte devant
        le backend nouveau reçoit un 422 jusqu'à son rechargement ;
      - **toutes les sessions ouvertes avant un changement de mot de passe sont coupées** (401, cookies effacés ; dans
        le backoffice un bandeau « Votre session a pris fin » sans quitter la page, ailleurs retour à la connexion) :
        jugé sur la version des identifiants du compte (`credentials_version`, revendication `cv` du JWT) ; à l'usage,
        après la mise en production, pour un compte dont le mot de passe change — aucun compte existant n'est touché au
        déploiement (version 0 ; un jeton émis avant le déploiement, sans revendication, vaut 0 et reste servi) ;
      - un paramètre nouveau, `app.mcp.lifetime.connection_unexchanged` (`PT1H`, `config/services.yaml`, une
        valeur pour tous les environnements) : une approbation dont le code n'est jamais échangé expire au bout
        d'une heure ;
      - une page et un menu du compte desktop pour le palier de confiance (le palier de base garde ses actions
        à plat) : **le contrôle d'accessibilité au navigateur de la tâche 10 n'est pas fait** (tabulation,
        focus visible, contraste, largeurs 768 et 1024 px, session du palier de confiance requise ; s'y ajoute
        l'annonce du bandeau « Votre session a pris fin » de la page de connexion, `role="status"` présent au rendu
        initial, **et le bandeau du backoffice** — `role="alert"` inséré, pas de focus pris, lien « Se reconnecter »
        ouvert dans un autre onglet, relecture de la session au retour sur l'onglet) — à faire avant de fusionner et à
        noter dans la PR ;
      - à la sortie de la phase 2, le préalable posé par #726 (B1) est levé : la personne révoque elle-même.
      **Tranché en relecture (R5b)** : `Version20261028140000` rattrape `code_exchanged_at` avant le rollout ; une
      connexion échangée par l'ancien code entre la migration et la fin du rollout resterait à `NULL` et serait jugée
      expirée au bout d'une heure — **mais aucune exposition pour cette livraison** : ni `main` ni `develop` ne portent
      de code `backend/src/Mcp/Connection`, aucun ancien code ne peut donc échanger un code dans cette fenêtre. Pour
      une colonne future de ce genre : expand/contract en deux versions, ou `UPDATE` idempotent relancé après le
      rollout (un rattrapage au rafraîchissement ne marche pas : il arrive après l'échéance d'une heure). Écrit dans
      `.claude/rules/mcp-oauth-revocation-personne.md`.
- [x] Tâche 12 — Enregistrement des clients par CIMD (#651) — bloquée par : #647 —
      **faite le 2026-11-18** sur `feature/spec-0007-t12-cimd` (plan `tasks/plan-t12-cimd.md`), PR vers la
      mère `feature/379-mcp-paliers` à ouvrir, l'issue #651 se ferme à la main après la fusion ; règle
      `.claude/rules/mcp-oauth-cimd.md`, ADR 0006 D3 amendée le 2026-11-13, registre RGPD §2, §3.4, §6 et §8.
      Le point d'autorisation juge le document d'un client déclaré (liste de domaines `claude.ai` et
      `chatgpt.com`, cinq garde-fous contre le SSRF, résolution DNS propre, lecture bornée, cache, quota par
      adresse, plafond commun et compteur par client connu) ; les points de jeton jugent la ligne écrite à
      l'approbation (`registration = 'cimd'`), sans aucun appel sortant. Reports traités : ~~`client_id_metadata_document_supported: true`
      déjà annoncé~~ (désormais vrai) ; ~~domaine du client sur la page~~ (le domaine vérifié, l'adresse du
      document et le nom déclaré) ; ~~borner la longueur du `client_id` CIMD écrit dans l'audit
      `nominative-corpus-read`~~ (D-H : l'URL reste écrite, bornée à 255 caractères d'un alphabet sans espace
      ni caractère de contrôle par `McpClientId`). **Notes de la release** : une migration additive
      (`Version20261113120000`, colonne `mcp_client.registration` à défaut `preregistered` et contrainte
      `CHECK`, aucune contrainte d'ordre avec le déploiement) ; **aucune variable d'environnement nouvelle**
      (la liste de domaines est le paramètre versionné `app.mcp.cimd.allowed_domains`) ; un pool de cache
      (`cache.mcp_client_metadata`) et trois limiteurs de plus (`mcp_client_metadata`,
      `mcp_client_metadata_global`, `mcp_client_metadata_known_client`), dans la table `cache_items`
      existante (aucune migration, purgés par le CronJob `cache:pool:prune` existant) ; **sortie réseau** :
      les pods du backend doivent résoudre et joindre `claude.ai:443` et `chatgpt.com:443`. **Limites
      acceptées** écrites dans la règle et dans l'ADR (dont le plafond épuisable par dix sources et le
      résolveur natif sans délai propre). **Reports inscrits** : sous la tâche 13 (#652) et sous la tâche 14
      (#653), ci-dessous.
- [x] Tâche 13 — Backoffice MCP (#652) — bloquée par : #647 —
      **faite le 2026-11-25** sur `feature/spec-0007-t13-backoffice-mcp` (plan `tasks/plan-t13-backoffice-mcp.md`), PR
      vers la mère `feature/379-mcp-paliers` à ouvrir, l'issue #652 se ferme à la main après la fusion ; règle
      `.claude/rules/mcp-backoffice.md`, glossaire `CONTEXT.md` (« Suppression d'un client MCP »), registre RGPD §6.
      Pages `/admin/mcp/clients` (enregistrer, réviser, supprimer) et `/admin/mcp/connections` (toutes les connexions
      vivantes et les 200 dernières terminées). Reports de la tâche 8 : ~~audit de l'enregistrement d'un client~~
      (`mcp-client-registered`, D-G) ; ~~bornes de `register()` et des redirections (longueur, `parse_str`)~~ (D-F :
      2 048 octets et 50 paramètres par redirection, 1 à 10 redirections par client) ; ~~borne du `client_id` (255 à
      la commande, 512 en base)~~ (déjà soldé avant la tâche, 255 partout : `McpClient.php:53/63`,
      `McpClientId::MAX_LENGTH = 255`, `Version20261023120000.php:41` `VARCHAR(255)` ; le seul 512 du schéma MCP est
      `mcp_access_token.audience`) ; ~~second `findOneByClientId()` du consentement et course de suppression (FK en
      500)~~ (D-C : client relu `FOR SHARE`, refus `clientNoLongerRegistered()`) ; ~~regex de l'index violé
      dupliquée~~ (D-H, `ViolatedUniqueIndex::of()`). **Reports de la tâche 12** : ~~lister, supprimer et révoquer
      un client **déclaré** (CIMD)~~ (listé, supprimé avec ses connexions coupées ; sa révision est refusée, 409
      `client-declared-by-document`) ; retirer un domaine de la liste : hors périmètre, limite acceptée 3 de la
      règle (supprimer n'est pas bannir ; les connexions déjà accordées survivent au retrait, ADR 0006) ;
      ~~audit de l'enregistrement d'un client~~ (comme ci-dessus). **Notes de la release** : **deux migrations
      d'index, aucune colonne ni contrainte** (`Version20261120120000`, trois index partiels de la liste
      d'administration des connexions ; `Version20261120130000`, l'un d'eux remplacé par un index d'expression ;
      transactionnelles, `CREATE INDEX` non concurrent sur `mcp_connection`, sous le `lock_timeout` de 5 s du Job ;
      `k8s/base/postgres-roles/verify.sql` les liste), la cause `client-removed` n'en demandant aucune (D-B) ;
      **aucune variable d'environnement** ; routes nouvelles, `ROLE_SUPER` par `^/api/backoffice` :
      `/api/backoffice/mcp/clients` (cinq opérations : `GET` de la liste et d'un client, `POST`, `PUT`, `DELETE`)
      et `GET /api/backoffice/mcp/connections` ; trois événements d'audit (`mcp-client-registered`,
      `mcp-client-revised`, `mcp-client-removed`), plus la cause `client-removed` de `mcp-connection-revoked`, au
      journal seulement ; **bornes nouvelles** : une redirection de 2 048 octets et 50 paramètres au plus, un client
      de 1 à 10 redirections — un client existant hors de ces bornes reste lisible, mais ne se révise qu'en les
      respectant ; **avant la release, vérifier en préprod par une requête en lecture seule qu'aucune ligne ne les
      dépasse**. Une ligne pré-enregistrée dont l'identifiant est sur un domaine de
      `app.mcp.cimd.allowed_domains` est désormais refusée au point d'autorisation et au point de jeton
      (`invalid_client`, cause d'audit `preregistered-row-shadows-verified-domain`) : la même requête vérifie
      qu'aucune n'existe, sinon la supprimer au backoffice, le client déclaré prenant sa place
- [ ] Tâche 14 — Livrer la phase 2 : préprod, page, registre (#653) — bloquée par : #648, #646 —
      reports de la tâche 8 : **Job k8s pour `app:mcp:client:register`** (jamais `kubectl exec`, sans
      lui rien n'est testable en préprod) ; Basic Auth préprod encore sur `/api/oauth` et `/api/mcp` ;
      `PrivacyPolicyPage.vue` à aligner sur le registre §3.4 ; CORS absent sur les deux documents ;
      documents servis aussi en HTTP clair (pas de `ssl-redirect` sur l'objet dédié) ; 10 req/min par
      pod sur `/token` face aux IP de sortie partagées de claude.ai et ChatGPT. Reports de la tâche 9 :
      vérifier en préprod ce que ChatGPT lit de `securitySchemes` (premier niveau ou `_meta`) et la
      forme liste de `_meta["mcp/www_authenticate"]` ; le 401 `invalid_token` sur toute requête au
      jeton refusé, face aux vrais clients ; ~~mesurer la taille réelle en file du corpus (la taille
      seule, jamais le texte) contre `QUEUED_ANSWER_MAX_BYTES`~~ (sans objet depuis #731 : la réponse ne
      passe plus par la session) ; CORS n'expose pas `WWW-Authenticate` ;
      la page publique de confidentialité dit encore « Aucun transfert de données hors de l'Union
      européenne » (`frontend/src/infrastructure/portfolio/content/fr.ts` et `en.ts`), contredite par
      le registre §8 à la sortie de la phase 2 (→ #653, commentaire du 2026-10-27) ; un `pdftotext` et une ligne d'audit par appel de
      l'outil nominatif, sans quota par connexion — ~~et le corpus rendu en entier avant d'être refusé
      pour sa taille (le refus coûte une lecture)~~ (sans objet depuis #731 : la réponse ne passe plus par
      la session, le refus de taille est retiré) —, à traiter avec ce quota ; contrôler au smoke
      préprod le `WWW-Authenticate` réel par la recherche de mentions D8.
      **Reports de la tâche 12** : essai en préprod **avec les vrais domaines** (c'est le seul essai du
      résolveur natif, `NativeHostAddressResolver`, sans test dans la suite) ; vérification de la sortie réseau
      (`claude.ai:443` et `chatgpt.com:443`) et d'une éventuelle `NetworkPolicy` ; lecture du document de
      ChatGPT (`https://chatgpt.com/oauth/client.json`) contre les règles de validation du
      document (tâche 5 du plan T12 : `token_endpoint_auth_method` déclaré, redirections toutes recevables) ; mesurer les délais de résolution
      du pod (`resolv.conf`) et décider d'un `dnsConfig` (limite acceptée : le résolveur natif n'a aucun délai
      propre)
      **Notes de la release** (tâche 14) : **aucune migration**, **aucune variable d'environnement**.
      Un objet Ingress de préprod, `cp-ghostotof-mcp-oauth` (`k8s/overlays/preprod/ingress-mcp-oauth.yaml`) :
      `/api/mcp`, `/api/oauth/token` et `/api/oauth/revoke` en `Exact`, sans Basic Auth ; l'autorisation, le
      consentement, le compte et la SPA restent derrière elle, `PreprodBasicAuthScopeTest` ferme la liste ;
      la prod n'a pas de Basic Auth, rien n'y change. Un Job hors kustomize,
      `k8s/base/mcp-client-register-job.yaml`, lancé par `tools/mcp-client-register.sh` seul (par
      `run-job.sh`), avec une ConfigMap `mcp-client-register` créée puis supprimée par le script
      (`k8s/README.md`, « Enregistrer un client MCP »). Deux sections d'audit nouvelles dans
      `tools/audit-prod.sh` : 6quater (portée de la Basic Auth, préprod seulement) et 6quinquies (chemins
      machine : aucun défi Basic, 308 vers `https://` au même chemin, défi Bearer exact), à lire vertes au
      premier `audit-preprod`, puis au premier audit de prod. La page « Brancher votre assistant » (bloc de
      connexion par client) et la politique de confidentialité (connexions MCP, destinataires, transferts),
      en FR et en EN. Reste L3 à L10 du plan T14, chacune avec l'accord de l'auteur.
      **Sort des reports** :
      - Tâche 8 — Job k8s : fait (Task 3, 6b940112) ; Basic Auth de préprod : faite (Tasks 1 et 2,
        0170f633 et 514571cc) ; `PrivacyPolicyPage` contre le registre §3.4 : faite (Task 5, 0cfd9a05,
        puis ec6882d8) ; CORS absent sur les deux documents : soldé, aucun appel navigateur cross-origin ne
        les atteint (plan T14, Q6) ; HTTP clair : fait, la 308 vers `https://` au même chemin est sondée par
        l'audit (section 6quinquies) ; 10 req/min par pod sur `/token` : mesuré en L8.
      - Tâche 9 — `securitySchemes` et `_meta["mcp/www_authenticate"]` en liste : soldés dans le code
        (#648), ce que ChatGPT en lit est observé en L8 ; 401 `invalid_token` : forme exacte du défi sondée
        par l'audit (section 6quinquies), face aux vrais clients en L8 ; taille en file : sans objet (#731) ;
        CORS sans `WWW-Authenticate` exposé : soldé pour la même raison (Q6) ; « Aucun transfert » : fait
        (Task 5) ; `pdftotext` et une ligne d'audit par appel sans quota par connexion : hors périmètre de
        T14, reste ouvert ; défi lu au smoke et mentions D8 : fait selon D-B, l'audit vérifie la forme du
        défi, la recherche du nom reste au groupe PHPUnit `d8` (le secret ne sort pas de ce job).
      - Tâche 12 — vrais domaines et `NativeHostAddressResolver` : L8 ; sortie réseau : soldée, les
        `NetworkPolicy` de `k8s/base/network-policies.yaml` ne déclarent que `policyTypes: ['Ingress']` ;
        document de ChatGPT (`https://chatgpt.com/oauth/client.json`) : L8 ; délais de résolution du pod et
        `dnsConfig` : L6.

### Montées épinglées (#731) — préalable à l'ouverture publique de la phase 2

Note de recherche `docs/research/2026-11-06-montees-epinglees-731.md` (décisions de l'auteur du 2026-11-06, §7).

- [x] PR 1 — famille Symfony AI en 0.15.0 exacts (#766, fusionnée dans la mère, d639b5db)
- [ ] PR 2 — `symfony/mcp-bundle` 0.15.0 et `mcp/sdk` 0.9.0 exacts, branche `feature/spec-0007-731-mcp-0-15`,
      PR vers la mère ; **urgente** : la mère est rouge sur `composer audit` (GHSA-f4rf-6ghj-mhr6). Plan
      `tasks/plan-731-mcp-0-15.md`, dix tâches (la 10 ajoutée le 2026-11-10), **sensibles** marquées :
  - [x] 1. La montée, R1 (`publishesListChanges()`), R6 (`execution`), R10 (`Page<TItem>`), `config/reference.php`,
        prémisse « la réponse ne passe pas par la session » épinglée — **sensible (session, réponse nominative)**
  - [x] 2. R4 : `allowed_origins` dérivé d'`APP_FRONTEND_BASE_URL`, garde « une origine » par environnement — **sensible (Origin)**
  - [x] 3. R5 : `declaredClient` lu dans `RequestMeta`, nouveau sens de `durationMs`
  - [x] 4. R7 : 503 au GET, store de sessions injoignable — **sensible (session)**
  - [x] 5. R3 : l'identifiant d'une session trop grosse n'existe pas (404) — **sensible (session)**
  - [x] 6. R2 : `QueuedAnswer` et la borne en file retirés, lien session ↔ connexion rejustifié — **sensible (réponse nominative, session)**
  - [x] 7. R8, R9, R11 vérifiés ; coût de la session mesuré et épinglé (3 lectures, 1 écriture par `tools/call`) ; `data` et `sessionId` retenus sur le canal `mcp` — **sensible (réponse nominative)**
  - [x] 8. ADR 0006 D7 amendée, D4 confirmée, D6 précisée (coût de session mesuré), versions au présent renvoyées au pin
  - [x] 9. Exposition à l'avis, notes client (`tasks/pr-731-mcp-0-15.md`, corps de PR), vérification complète
  - [x] 10. C2 : identifiant de session retiré du canal `cache` — **sensible (journaux)**
  - [ ] Fermer #731 à la main après la fusion (`Closes #n` ne ferme rien vers une base qui n'est pas `main`)

### Clôture

- [ ] Merge de clôture vers `develop` : archive de la spec et de `tasks/` sous `.claude/specs/archive/`

## Suivis (hors spec)

- Ressources MCP (#654) — bloqué par : #653
- Palier de confiance depuis l'AI Assistant de PhpStorm, tickets JetBrains LLM-25012 et IJPL-226161
  (#655) — veille

## Nés pendant la spec, hors de son périmètre (sur `develop`, pas sur la mère)

- [x] Veille : format et longueur des chaînes d'endoflife.date (#658) — livré en v0.29.0
- [x] Sécurité : aucune règle `access_control` ni route propre à un environnement (#659) — livré en v0.29.0
- [x] Sécurité : multipart refusé au backend, `file_uploads` coupé (#686, suivi CVE-2026-109618) — livré en v0.29.0
- [ ] Veille : borner le lien de documentation d'endoflife.date, hôte et longueur (#695) — suivi de #658, sévérité basse
- [ ] Sécurité : aucun service de sécurité redéfini pour un seul environnement (#698) — suivi de #659,
      sévérité nulle aujourd'hui, moyenne si le cas apparaissait
- [ ] Dépendances : API Platform hors du mélange 4.3/4.4, puis évaluer la 5.0 (#701) — dépréciation
      écrite en prod à chaque `POST /api/contact`
- [ ] Sécurité : le refus multipart de nginx passe avant `limit_req`, `limit_conn` et la borne de corps
      (#702) — suivi de #686, relevé par la relecture de l'étape 07 de #647
- [ ] Sécurité : épingler `BEARER.secure` à `true` en prod, l'exemption de parité n'a pas de filet (#703) — suivi de #659
- [ ] Veille : un cycle refusé laisse un cycle plus grossier prendre sa place (#704) — suivi de #658
- [ ] Tests : caches de parité orphelins, coût des trois conteneurs, traces cosmétiques (#705) — suivi de #659
