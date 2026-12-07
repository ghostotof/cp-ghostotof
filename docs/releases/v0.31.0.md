# v0.31.0 — Serveur MCP (phase 2) : la connexion du palier de confiance

Cette release livre la phase 2 du serveur MCP (spec 0007, ADR 0006). Jusqu'ici, un assistant compatible MCP ne
lisait sur `/api/mcp` que ce qui est public ou réservé au palier de base. Désormais, une personne du palier de
confiance peut brancher son assistant à son compte par une connexion OAuth 2.1, qu'elle consent, consulte et
révoque elle-même, et que l'administrateur supervise. La release embarque aussi des gardes de CI sur les
contrôles requis de `develop` et de la release, un correctif critique de dépendance de dev du frontend et des
montées de dépendances.

## Ce qui change

- **Connexion d'un assistant au palier de confiance** (#646 à #650, #653) :
  - **Serveur d'autorisation OAuth 2.1** sous `/api/oauth/*`, avec PKCE, des jetons d'accès opaques
    d'une heure, un jeton de rafraîchissement tourné à chaque usage, et les documents de découverte
    (`/.well-known/oauth-authorization-server/api/oauth`,
    `/.well-known/oauth-protected-resource/api/mcp`). Aucun jeton n'est signé : chacun est relu en base à chaque
    requête sur `/api/mcp`.
  - **Page de consentement** : la personne y voit le client, son domaine vérifié quand il l'a, et le compte qui
    accorde. Elle doit s'être authentifiée depuis moins de dix minutes. Une approbation dont le code n'est jamais
    échangé expire au bout d'une heure. Un refus passager du serveur (429, 503) se lit « réessayez ».
  - **Outil `get_nominative_corpus`** : il sert le corpus nominatif à une connexion valide, et à elle seule.
    Sans connexion valide, le serveur répond par un défi `401` (`WWW-Authenticate: Bearer`) que le client sait
    suivre.
  - **« Mes connexions MCP »** : une page du compte (palier de confiance) qui liste les connexions et permet de
    révoquer une connexion entière, jamais un jeton isolé. Le menu du compte devient un vrai menu sur ordinateur.
  - **Durées bornées** : 30 jours d'inactivité, 90 jours au plus, réglées par paramètres. Une purge quotidienne
    (`app:mcp:purge`, dans le CronJob de ménage existant) marque les connexions expirées puis supprime codes,
    jetons et connexions révoquées depuis plus de six mois.
- **Enregistrement des clients** (#651, #652) :
  - **CIMD** : un client dont l'identifiant est l'adresse d'un document de métadonnées est admis s'il
    appartient à un domaine d'une liste fermée, versionnée (`claude.ai`, `chatgpt.com`). Le serveur lit ce
    document lui-même, avec cinq garde-fous contre les requêtes forgées côté serveur (SSRF), une résolution DNS
    propre, une lecture bornée, un cache et un quota.
  - **Backoffice MCP** : deux pages d'administration, `/admin/mcp/clients` (enregistrer, réviser, supprimer) et
    `/admin/mcp/connections` (toutes les connexions vivantes et les 200 dernières terminées). Supprimer un client
    coupe ses connexions, chacune avec sa ligne d'audit.
  - Un client pré-enregistré dont l'identifiant tombe sur un domaine de la liste est refusé : le client déclaré
    par son document prend la place.
- **Page « Brancher votre assistant » et politique de confidentialité** (#653) : la page explique en français et
  en anglais la connexion au palier de confiance, client par client. La politique de confidentialité décrit les
  connexions MCP et leurs destinataires : le site ne transfère toujours aucune donnée personnelle hors de
  l'Union européenne, mais le client MCP que la personne connecte, et son fournisseur d'IA, reçoivent le corpus
  nominatif qu'elle demande, sous leur propre responsabilité.
- **Réserve connue** : le palier de confiance n'est pas ouvert depuis ChatGPT tant que l'authentification
  `private_key_jwt` n'est pas prise en charge. ChatGPT garde l'accès sans connexion.
- **Préprod** (#653) : les chemins machine `/api/mcp`, `/api/oauth/token` et `/api/oauth/revoke` y sont servis sans
  Basic Auth, par un objet Ingress dédié, pour qu'un vrai client MCP s'y connecte. L'autorisation, le
  consentement, le compte et le site gardent la Basic Auth. La prod n'en a pas : rien n'y change.
- **Enregistrer un client en préprod ou en prod** (#653) : un Job Kubernetes hors kustomize, lancé par
  `tools/mcp-client-register.sh`, remplace tout `kubectl exec`. Les paramètres passent par une ConfigMap
  temporaire, jamais par un argument de commande.
- **Journaux** (#651) : `tools/logs-select.sh` filtre les journaux de PHP-FPM par un prédicat `jq`, testé.

## Sécurité

- **Les sessions ouvertes avant un changement de mot de passe sont coupées** (#650) : le jeton de session porte
  la version des identifiants du compte. Une session plus ancienne reçoit un `401` sur toute route qui exige un
  rôle, et ses cookies sont effacés. Dans le backoffice, un bandeau « Votre session a pris fin » apparaît sans
  quitter la page. Aucun compte existant n'est touché au déploiement.
- **Le jeton de session porte l'identifiant de son compte** (`aid`, #732) : le jeton d'un compte supprimé ne
  sert plus un compte recréé sous le même nom. Un jeton émis avant le déploiement, sans cette valeur, reste servi
  jusqu'à son échéance (une heure).
- **Une connexion MCP suit son compte** : changer de mot de passe ou perdre le palier de confiance révoque ses
  connexions. Le consentement est lié au compte affiché (`409` sinon).
- **Rotation et rejeu** : un jeton de rafraîchissement ne sert qu'une fois ; un rejeu révoque la connexion
  compromise après l'annulation de la transaction. Un code déjà échangé est rejeté. Les révocations et les refus
  d'un jeton connu, d'un code ou d'un octroi sont audités, sans jamais écrire de jeton.
- **Réponses** : `Cache-Control: no-store` sur `/api/mcp`, et une session MCP liée à sa connexion.
- **Zone de limitation `oauth`** (nginx, 10 requêtes par minute et par IP, rafale de 10) devant `/api/oauth/`.
- **`mcp/sdk` 0.9.0** (#731) : l'avis GHSA-f4rf-6ghj-mhr6 est corrigé à la source. L'ignore d'audit posé en
  v0.30.2 est retiré : `composer audit` ne signale plus rien.
- **`cross-spawn` 7.1.2** (#788) : avis critique GHSA-ghv9-86vm-4v8m sur une dépendance de dev du frontend,
  qui bloquait `npm audit` et donc la CI de toutes les branches.
- **Correctifs de la v0.30.3**, déjà en prod depuis le 2026-12-07 et reportés ici (#802, #803) : PHP 8.5.13
  (FPM, CVE-2026-129289), nginx 1.30.8, PostgreSQL 18.7, RabbitMQ 4.3.8, Node 26.14.0, Symfony 8.1.13, et
  `vue-i18n` 11.4.26 (GHSA-9qc3-h48f-7h96 et GHSA-786j-gfwp-vhm5, sans exposition : ni `v-html` ni SSR). Six
  alertes npm modérées (`minimatch`, `glob`, outils de développement) restent en risque accepté.
- **Session finie** (#748) : `BEARER` et `XSRF-TOKEN` sont des cookies de session, et le premier `401` d'une
  route protégée efface un cookie refusé. Le frontend reconnaît une session finie (un `401`, ou un `403` à une
  écriture envoyée sans jeton CSRF) de la même façon partout, page de consentement et assistant compris.
- **Accessibilité** (#748) : 21 constats corrigés sur « Mes connexions MCP », le menu du compte et le bandeau de
  session finie (focus, annonces, contrastes, nom accessible des boutons de langue, page d'accueil à 320 px).

## Outillage et CI

- **Gardes de release** (#789, #792) : `tools/check-release-gates.sh` exige que chaque job de qualité dont
  dépendent `release-version` ou `deploy-prod` soit un contrôle requis de `develop`, et que chaque contrôle
  requis de `develop` soit attendu par les deux. `tools/github-settings.sh` porte désormais ces douze contrôles.
- **Audit et smokes** : `tools/audit-prod.sh` gagne deux sections, 6quater (la portée de la Basic Auth en
  préprod) et 6quinquies (chemins machine : aucun défi Basic, redirection `308` vers `https://` au même chemin,
  défi Bearer exact). Nouvelle bibliothèque `tools/lib/smoke-http.sh`, nouveau smoke
  `tools/smoke-dead-session-cookie.sh`, `tools/smoke-mcp.sh` étendu.
- **Dependabot** : il n'ouvre plus de montée pour `symfony/ai-*`, `symfony/mcp-*` et `mcp/*`, épinglés en version
  exacte : une montée y est un acte délibéré (#731 ; réévaluation suivie dans #764).

## Dépendances

- **Backend** : `league/oauth2-server` 9.4.1 (sans le bundle), `defuse/php-encryption` 2.4.0, `league/uri` 7.9.0,
  `mcp/sdk` 0.9.0, `symfony/mcp-bundle` 0.15.0, `symfony/ai-*` 0.15.0, `symfony/psr-http-message-bridge` 8.1.*.
- **Frontend** : `vue` 3.5.47, `vue-i18n` 11.4.26, `vue-router` 5.6.1, Bootstrap 5.3.9, Vite 8.4.1, Vitest 5.1.2,
  ESLint 10.16.0, `typescript-eslint` 8.75.0, `@vue/test-utils` 2.6.0, jsdom 31.0.1 (#773), et les jeux d'icônes (#796).
- **Actions GitHub** (#771) : `github/codeql-action` 4.39.5 et `docker/login-action` 4.8.0.

## À savoir pour le déploiement

- **Onze migrations, avant le rollout**, dans l'ordre : `Version20261023120000` (tables des clients,
  connexions, codes et jetons), `Version20261026120000`, `Version20261027120000`, `Version20261028120000`,
  `Version20261028140000` (la colonne `code_exchanged_at`, avec rattrapage), `Version20261028160000`,
  `Version20261028180000` (la version des identifiants, `cpg_user.credentials_version`),
  `Version20261028200000`, `Version20261113120000` (la colonne `mcp_client.registration`),
  `Version20261120120000` et `Version20261120130000` (index partiels de la liste d'administration). Les
  empreintes n° 33 à 43 de `verify.sql` les listent. Les index sont créés sans `CONCURRENTLY`, sous le
  `lock_timeout` de 5 s du Job, sur des tables qui n'ont encore aucune ligne en prod. Une colonne est ajoutée puis
  retirée dans la série (`credentials_changed_at`), sans jamais être lue par un code livré.
- **Pas besoin de rejouer la procédure des rôles** : les tables nouvelles héritent des droits par
  `ALTER DEFAULT PRIVILEGES`.
- **Aucune variable d'environnement, aucun secret nouveau.** La clé de chiffrement des codes et des jetons de
  rafraîchissement dérive d'`APP_SECRET`. Les durées et la liste de domaines CIMD sont des paramètres versionnés.
- **Backend avant frontend** : la décision de consentement porte maintenant l'identifiant du compte. Une page de
  consentement restée ouverte pendant le déploiement reçoit un `422` jusqu'à son rechargement.
- **Rollout du backend** : le hash de `backend-nginx-conf` change (zone `oauth`, location `/api/oauth/`). Le
  sidecar est remplacé sans coupure. PostgreSQL et RabbitMQ ne redémarrent pas : leurs images (18.7 et 4.3.8)
  sont déjà en prod depuis la v0.30.3.
- **Sortie réseau** : les pods du backend doivent résoudre et joindre `claude.ai:443` et `chatgpt.com:443`.
  Aucune `NetworkPolicy` ne filtre la sortie. Le résolveur natif n'a pas de délai propre.

## Vérifications

- **Préprod, lecture seule, après la migration et avant les essais** : sur `mcp_client`, aucune redirection au-delà de 2 048 octets ou
  50 paramètres, aucun client de plus de dix redirections, aucune ligne pré-enregistrée sur un domaine CIMD
  autorisé. Lire le `resolv.conf` d'un pod `backend`, mesurer le délai de résolution de `claude.ai` et de
  `chatgpt.com`, et décider d'un `dnsConfig`.
- **Préprod, audit** : `audit-preprod` doit passer ses sections 6quater et 6quinquies au vert. Le smoke MCP et
  `postgres-hba-preprod` aussi.
- **Préprod, essais avec de vrais clients** (par l'administrateur, avec un compte de confiance créé par
  invitation) : enregistrer un client avec `tools/mcp-client-register.sh`, puis brancher Claude Code
  (`claude mcp login`), claude.ai, ChatGPT et PhpStorm. Chaque client doit obtenir une réponse tirée du corpus.
  Révoquer la connexion dans « Mes connexions MCP » : la requête suivante doit rendre `401 invalid_token`.
- **Préprod, à observer** : ce que ChatGPT lit de `securitySchemes`, les 429 des zones `oauth` et `mcp` face aux
  IP de sortie partagées, les adresses de découverte réellement demandées par chaque client, et le document de
  métadonnées de claude.ai et de ChatGPT contre les règles de validation.
- **Après la fusion** : refaire les essais de Claude Code, claude.ai et ChatGPT en prod, et lire l'audit de
  prod (mêmes sections 6quinquies).
