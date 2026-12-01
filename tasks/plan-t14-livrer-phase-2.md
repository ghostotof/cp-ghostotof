# Spec 0007 — Tâche 14 (#653) : livrer la phase 2 — préprod sans Basic Auth sur les chemins machine, page, registre — plan

> **For agentic workers:** REQUIRED SUB-SKILL: exécuter ce plan tâche par tâche avec `agent-skills:build` (construire, tester, vérifier, committer) et `superpowers:test-driven-development` (rouge, vert, refactor). Tests : PHPUnit (backend), Vitest (frontend). Les étapes utilisent des cases (`- [ ]`) à cocher au fil de l'eau.

**Goal :** la phase 2 de la spec 0007 sort de la branche mère et part en préprod, puis en prod. En préprod, un vrai client MCP (Claude Code, claude.ai, ChatGPT) atteint `/api/mcp` et les deux points OAuth serveur à serveur sans la Basic Auth, qui garde tout le reste. Un Job k8s enregistre un client pré-enregistré sans `kubectl exec`. La page « Brancher votre assistant » explique la connexion au palier de confiance en FR et en EN. La politique de confidentialité et le registre RGPD décrivent les connexions MCP et les transferts réels. Les reports de T8, T9 et T12 sont soldés, classés ou mesurés en préprod.

**Architecture :**
- **Partie 1, livrable sans préprod (Tasks 1 à 6B).**
  - Un objet Ingress de préprod dédié, `cp-ghostotof-mcp-oauth`, sur le patron d'`ingress-healthz.yaml` (sans `tls`, sans annotation). Il ne porte que trois chemins `Exact` vers le backend ; un chemin `Exact` l'emporte sur le `Prefix` `/api` de l'Ingress principal, qui garde la Basic Auth.
  - Des sondes nouvelles dans `tools/audit-prod.sh`, qui prouvent la Basic Auth partout ailleurs, son absence sur les chemins machine, la redirection 308 en clair et la forme exacte du défi Bearer.
  - Un Job `backend-mcp-client-register` hors kustomize, nourri par une ConfigMap créée `--from-file`.
  - Du contenu frontend (type, `fr.ts`, `en.ts`, vue) et de la documentation.
- **Partie 2, qui demande la préprod (étapes L1 à L10).** Mère → `develop` → `release/*` → préprod → essais des vrais clients → consignation des URL de découverte → `main`. Chaque étape qui demande l'accord ou les mains de l'auteur est marquée.

**Tech Stack :** Kubernetes (ingress-nginx, kustomize, Job), Bash (`tools/audit-prod.sh`, `tools/run-job.sh` et leurs tests), PHP 8.5 / PHPUnit (`KubernetesManifests`, routeur Symfony 8.1), Vue 3 + TypeScript + vue-i18n, Vitest + `@vue/test-utils` + axe-core.

**Spec :** `.claude/specs/0007-mcp-server.md` (section « Livraison », « Découpage en tâches » l. 706-724 : la préprod ne lève la Basic Auth sur les chemins MCP et OAuth qu'à la tâche 14 ; « Journal des validations » l. 733) ; `docs/adr/0006-serveur-mcp.md` (D3) ; ticket #653 et son commentaire du 2026-10-27 ; `tasks/todo.md` l. 246-271 (reports de T8, T9 et T12) ; `docs/rgpd/registre-traitements.md` §3.4, §6, §8.

## Global Constraints

- **Branche** : `feature/spec-0007-t14-livrer-phase-2`, empilée sur la branche mère `feature/379-mcp-paliers`. La PR vise la mère, jamais `develop` ni `main`. Un commit par tâche (ou par partie A/B), message en français `type(zone): … (#653)`, jamais `[skip ci]`, `[ci skip]`, `[no ci]`, `[skip actions]` ni `[actions skip]`. `git add` nomme les fichiers de la tâche, jamais `-A` ni `.`. Jamais `git checkout`, `git switch` ni `git stash`.
- **Taille d'une tâche** : quatre fichiers au plus, tests compris. Une tâche plus grosse est coupée en parties A/B, chacune avec son critère de fin et son commit.
- **Commandes, toujours dans les conteneurs** :
  - test ciblé backend : `docker compose exec -T -u dev backend php bin/phpunit --filter <Classe>` (toujours `-u dev`) ;
  - test ciblé frontend : `docker compose exec -T frontend npx vitest run <chemin>` ;
  - scripts : `bash tools/tests/audit-prod.test.sh`, `bash tools/tests/run-job.test.sh`, `bash tools/check-claude-rules.sh` ;
  - vérifications de fin : `make back-quality`, `make back-test`, `make front-test`, `make front-lint`, `make front-build`.
- **TDD** (`superpowers:test-driven-development`) : chaque tâche voit ses tests échouer **pour la raison attendue** (fichier, objet, clé ou sonde absente ; jamais une erreur de syntaxe ni de câblage), puis implémente. Si un test contredit le source, `docker compose restart backend` (ou `frontend`) avant de chercher plus loin.
- **Lire avant d'écrire** : les règles `.claude/rules/` ne se chargent que par l'outil `Read`.
  - Zone `backend/src/Mcp/` et `backend/tests/Mcp/` : environ 180 Ko de règles au premier `Read`. **Ne jamais relire à la main une règle `mcp*.md`** ; pour elles, `grep -n` ciblé seulement, puis `sed` après un `Read`.
  - Autres règles, chargées par un `Read` d'un fichier de leur zone : `deploiement.md`, `deploiement-pipeline.md`, `deploiement-nginx.md` (Task 1, Task 3), `outillage-smoke.md` (Task 2), `frontend.md`, `frontend-a11y.md` (Tasks 4A, 4B, 5), `backend-tests.md` (Tasks 1, 3).
- **Sécurité, à la lettre** :
  - jamais lire `.env.local`, `.env.test.local`, `config/jwt/*` ni aucun fichier de secret (tout `grep -r` les exclut) ;
  - jamais nommer l'auteur du site ni un compte réel, ni dans le code, ni dans la page, ni dans un commit, ni dans un commentaire d'issue ; la page dit « l'auteur du site » ;
  - un secret passe par un fichier (`umask 077` + `mktemp -d`) et stdin, jamais en argument ; la Basic Auth de préprod reste dans `-K` (fichier), jamais en ligne de commande.
- **Exposition des routes** : `ApiRouteExposureTest`, `RouterScopeTest`, `OAuthMetadataIngressTest`, `TlsExpiryWatchCoversEveryIngressHostTest`, `IngressBuffersRequestBodiesTest` et `AcmeSolverReachableFromIngressTest` ne sont jamais affaiblis. Aucune route backend nouvelle.
- **k8s** :
  - le nouvel objet Ingress copie `ingress-healthz.yaml` : `ingressClassName: nginx`, hôte de la préprod, **aucun bloc `tls`**, **aucune annotation** ;
  - le Job copie `create-user-job.yaml` (hors kustomize, `backoffLimit: 0`, aucun jeton de compte de service, `seccompProfile`, `fsGroup 10001`, initContainer `seed-cache-system`, `PGOPTIONS` `-c lock_timeout=5s`) ; `SystemCachePodVolumeTest`, `ConsoleLockWaitBoundTest` et `OperatorExecBoundaryTest` restent verts.
- **Audit** :
  - chaque `curl` commence par `-q` ;
  - une sonde anonyme part avec `CURL_OPTS_ANONYMOUS`, jamais avec `-K`, `--proto` ni `--noproxy` à la main ;
  - les options restent dans la liste admise par `audit_call_problems` : `-sS`, `--connect-timeout`, `--max-time`, `-K`, `--proto`, `--proto-redir`, `--noproxy`, `-D`, `-o`, `-L`, `-w`, `-H`, une URL en dernier. Toute option hors de cette liste (`-X` compris) s'ajoute d'abord à la liste, avec sa raison.
- **Frontend** : couches `domain` → `infrastructure` → `presentation` ; textes présents en FR et en EN ; axe sans violation (`expectNoAccessibilityViolation`) ; niveaux de titres sans saut.
- **Hors périmètre** :
  - `private_key_jwt` (le document CIMD de ChatGPT reste refusé `invalid-document`) ;
  - le retrait de la branche `openai/` de `BearerChallenge` ;
  - l'accès VPN à la préprod (#339) ;
  - un quota par connexion sur l'outil nominatif ;
  - toute action sur `develop` ou `main` par un agent : la partie 2 les prépare, l'auteur les fusionne.

## Review Focus

Les entrées et modes d'échec ci-dessous ne sont pas énoncés par le ticket, mais ce sont eux qui mordraient en premier. Chacun est épinglé par un test, dans la tâche qui possède le code.

1. **Le consentement, l'autorisation, les routes du compte et la SPA restent derrière la Basic Auth en préprod** : lever la Basic Auth sur un `Prefix` `/api/oauth` exposerait la page de consentement à n'importe qui sur Internet (Task 1, `testTheConsentTheAuthorizationAndTheAccountRoutesStayBehindTheBasicAuth` ; Task 2, cas « préprod : 401 Basic sur le consentement, l'autorisation, le compte et la SPA »).
2. **Aucun autre objet Ingress de préprod ne contourne la Basic Auth** : un futur objet sans annotation, ajouté pour un autre besoin, ouvrirait des chemins sans que personne ne le voie (Task 1, `testOnlyTheListedIngressObjectsEscapeTheBasicAuth`).
3. **En HTTP clair, le point de jeton et les documents de découverte répondent 308 vers `https://` au même chemin, jamais une réponse** : un objet sans `tls` hérite de la redirection de l'hôte, ce qui est mesuré mais n'est épinglé par rien aujourd'hui (Task 2, cas « http:// → 308 https:// sur les documents et le point de jeton »).
4. **`get_nominative_corpus` reste nommé entre backquotes dans « Ce que le serveur ne sert jamais »**, et le bloc de connexion vit hors de `served` : sinon `ConnectAssistantPageMirrorsCatalogueTest` casse, ou la page laisse croire que le palier de confiance est servi sans connexion (Task 4A, `nomme toujours get_nominative_corpus dans neverServed et sert la connexion à part`).
5. **La section des transferts ne dit plus « aucun transfert » en FR ni en EN** : le client MCP et le fournisseur d'IA choisis par la personne reçoivent jetons et corpus, possiblement hors UE (registre §8) (Task 5, `ne dit plus qu'aucune donnée ne quitte l'Union européenne`).

## Décisions et alternatives

Chaque décision qui touche le périmètre, un contrat publié ou la donnée de la personne est reprise sous « Questions ouvertes » dans le compte rendu du plan. Le plan s'exécute avec l'option recommandée.

**D-A — Trois chemins `Exact` sans Basic Auth : `/api/mcp`, `/api/oauth/token`, `/api/oauth/revoke`.** Le ticket écrit « `/api/mcp`, `/api/oauth` ». Le plan n'ouvre que les chemins qu'un serveur appelle sans navigateur : un client MCP ne sait pas répondre à un défi Basic. `/api/oauth/authorize` et `/api/oauth/consent` sont ouverts dans le navigateur de la personne, qui répond au défi Basic comme pour le reste de la préprod. Les deux documents `/.well-known/…` sont déjà hors Basic Auth par l'objet de base `cp-ghostotof-oauth-metadata` (T8).
- *Avantages* :
  - la surface exposée en préprod est la plus petite possible : aucune page, aucun formulaire ;
  - `Exact` ne capture aucun chemin voisin, contrairement à un `Prefix` ;
  - un test peut dresser la liste fermée des chemins hors Basic Auth.
- *Inconvénients* : la personne saisit l'identifiant Basic de la préprod pendant le flux d'autorisation. C'est une limite acceptée de la préprod, jamais de la prod.
- *Écarté* :
  - le `Prefix` `/api/oauth` du ticket : il exposerait le consentement et l'autorisation ;
  - ajouter `/api/oauth/authorize` : rien ne l'exige, le navigateur répond au défi.

**D-B — L'audit vérifie la forme exacte du défi Bearer ; la recherche du nom reste au groupe PHPUnit `d8`.** Le report de T9 demande de « contrôler au smoke préprod le `WWW-Authenticate` réel par la recherche de mentions D8 ». L'audit compare le défi d'un jeton refusé à la chaîne exacte `Bearer resource_metadata="${BASE}/.well-known/oauth-protected-resource/api/mcp", scope="nominative:read", error="invalid_token"`. Une chaîne exacte ne peut pas contenir de nom.
- *Avantages* : le secret `MCP_D8_AUTHOR_NAME` reste au seul job PHPUnit ; aucun job d'audit ne le reçoit.
- *Inconvénients* : une évolution légitime du défi casse l'audit ; c'est voulu, le défi est un contrat publié.
- *Écarté* : donner le secret à l'audit pour un `grep` : le secret circulerait dans un job de plus, pour une preuve plus faible qu'une égalité.

**D-C — Les chemins de découverte de repli (`/.well-known/openid-configuration`, `/.well-known/oauth-authorization-server` à la racine) restent derrière la Basic Auth en préprod.** Ils tombent dans le `Prefix` `/` du frontend : 401 en préprod au lieu de 404.
- *Avantages* : aucun objet de plus tant qu'aucun client ne s'y arrête ; les journaux des essais (L8) disent lesquels sont demandés.
- *Inconvénients* : un client qui lit le 401 comme un refus définitif échouera en préprod sans échouer en prod.
- *Écarté* : les ajouter en `Exact` vers le frontend dès maintenant, sans mesure. S'ils bloquent un essai, une PR `fix/*` vers la branche de release les ajoute à la liste fermée de la Task 1.

**D-D — Le Job lit ses paramètres dans une ConfigMap créée `--from-file`, pas dans des substitutions de `run-job.sh`.** `run-job.sh` ne remplace que des `${NOM}` à l'alphabet restreint ; un nom de client contient des espaces, et un client a une à dix redirections. La ConfigMap `mcp-client-register` porte trois clés (`client-id`, `name`, `redirect-uris`, une par ligne), montée en lecture seule sous `/run/config/mcp-client-register/`. Le conteneur lit les fichiers dans un `sh -c` sans `eval`, puis `exec` la commande.
- *Avantages* : aucune valeur dans l'argv de `kubectl` ; aucune extension de `run-job.sh` ; la commande garde seule la validation (bornes, schéma, refus d'un domaine CIMD).
- *Inconvénients* : une ConfigMap à créer avant et à supprimer après ; le README le dit.
- *Écarté* :
  - étendre l'alphabet des substitutions de `run-job.sh` : on élargirait l'injection pour tous les Jobs ;
  - `kubectl exec` : interdit (`OperatorExecBoundaryTest`).

**D-E — La page décrit la connexion au palier de confiance dans un bloc `connection` à part, après `privacy`, par client.** Claude Code (et PhpStorm, par Claude Code dans le terminal de l'IDE) : `/mcp`, puis « Authenticate », ou `claude mcp login cp-ghostotof` (la sous-commande existe dans le Claude Code installé, mesuré le 2026-11-30). claude.ai : « Se connecter » sur le connecteur. ChatGPT : la page dit que le palier de confiance n'y est **pas encore** ouvert, car son document CIMD est refusé (`private_key_jwt`, hors périmètre) ; L8 confirme ou corrige.
- *Avantages* : la page ne promet rien qu'un essai n'ait montré ; `served` reste la liste de ce qui est servi sans connexion, miroir du catalogue.
- *Inconvénients* : le texte ChatGPT sera réécrit si `private_key_jwt` est un jour admis.
- *Écarté* : un guide de connexion identique pour tous les clients : faux pour ChatGPT aujourd'hui.

**D-F — La section « Transferts hors Union européenne » est réécrite, pas supprimée.** Le site lui-même ne transfère rien ; le client MCP et le fournisseur d'IA que la personne choisit reçoivent ses jetons et le corpus qu'elle demande, possiblement hors UE, sous la responsabilité de ce fournisseur. HIBP reçoit un préfixe de cinq caractères d'empreinte, qui n'est pas une donnée personnelle.
- *Avantages* : la page dit la même chose que le registre §8.
- *Inconvénients* : un texte plus long.
- *Écarté* : garder « aucun transfert » avec une note : contradiction maintenue.

**D-G — Séquence S1 : mère → `develop` → `release/*` → préprod.** C'est la règle du dépôt ; `develop` reçoit la feature une seconde fois par la PR de clôture (spec, l. 715).
- *Avantages* : la préprod essaie exactement ce qui partira en prod ; la PR de clôture archive la spec et `tasks/`.
- *Inconvénients* : un défaut trouvé en préprod se corrige par une PR `fix/*` vers la branche de release, puis se reporte.
- *Écarté* : S2, déployer la mère en préprod sans passer par `develop` : contraire au flux git (Goal #10), la préprod ne déploie que `release/*`.

**D-H — `tools/smoke-mcp.sh` garde la Basic Auth.** Sur `/api/mcp`, l'en-tête `Authorization: Basic` n'est pas un Bearer : `McpBearerAuthenticator::supports()` l'ignore, comme il l'ignorait déjà derrière l'Ingress principal qui le transmettait.
- *Avantages* : aucune modification de la bibliothèque commune des smokes.
- *Inconvénients* : le smoke ne prouve pas l'absence de Basic Auth ; c'est l'audit qui la prouve (Task 2).
- *Écarté* : un mode sans Basic Auth dans `smoke-mcp.sh` : redondant avec l'audit.

## Reports déjà soldés dans le code

- **Défi D8 lu dans le processus** : `AuthorNeverNamedTest` (groupe `d8`, secret `MCP_D8_AUTHOR_NAME`, `.github/workflows/pipeline.yml:163`) lit déjà les descriptions publiées ; la Task 2 ajoute la forme exacte en préprod (D-B).
- **Sortie réseau** : les `NetworkPolicy` de `k8s/base/network-policies.yaml` (l. 17, 33, 58, 95) ne déclarent que `policyTypes: ['Ingress']` ; `claude.ai:443` et `chatgpt.com:443` sont joignables. Il reste à mesurer les délais DNS du pod (L6).
- **Taille du corpus en file et refus pour la taille** : sans objet depuis #731 (`tasks/todo.md` l. 254-261, rayés).
- **`securitySchemes` au premier niveau et dans `_meta`** : `backend/src/Mcp/Infrastructure/Registry/SecuritySchemesRegistry.php` et `ToolWithSecuritySchemes.php` (#648) ; ce que ChatGPT en lit reste à observer (L8).
- **`_meta["mcp/www_authenticate"]` en liste** : `backend/src/Mcp/Presentation/Tool/GetNominativeCorpusTool.php:61,87` ; même observation en L8.
- **Ingress des deux documents `/.well-known/…`** : déjà en base (`k8s/base/ingress-oauth-metadata.yaml`, T8), gardé par `OAuthMetadataIngressTest`.
- **Registre §3.4, §6 et §8** : complets pour la phase 2 ; la Task 6A n'y ajoute que l'exception Basic Auth de préprod et la date d'alignement.
- **CORS** : aucun appel navigateur cross-origin n'atteint `/api/mcp` ni les documents ; aucun changement (Q6).

## Fichiers

| Fichier | Rôle | Tâche |
|---|---|---|
| `k8s/overlays/preprod/ingress-mcp-oauth.yaml` (créé) | trois chemins `Exact` sans Basic Auth | 1 |
| `k8s/overlays/preprod/kustomization.yaml` (modifié) | ressource listée ; commentaire l. 118-122 réécrit | 1 |
| `tools/audit-prod.sh` (modifié) | sondes de portée de la Basic Auth, 308, défi Bearer | 2 |
| `.claude/rules/outillage-smoke.md` (modifié) | les sondes et leur faux `curl` | 2 |
| `k8s/base/mcp-client-register-job.yaml` (créé) | Job d'enregistrement d'un client | 3 |
| `tools/tests/run-job.test.sh` (modifié) | le Job passe sans placeholder | 3 |
| `k8s/README.md` (modifié) | procédure du Job (près de l. 2092), listes l. 2231 et l. 2309, §2bis l. 577 | 3, 6A |
| `frontend/src/domain/portfolio/entities/ConnectAssistantContent.ts` (modifié) | champ `connection` | 4A |
| `frontend/src/infrastructure/portfolio/content/fr.ts`, `en.ts` (modifiés) | page et politique | 4A, 5 |
| `frontend/src/presentation/pages/ConnectAssistantPage.vue` (modifié) | rendu du bloc `connection` | 4B |
| `docs/rgpd/registre-traitements.md`, `docs/adr/0006-serveur-mcp.md` (modifiés) | exception de préprod, alignement | 6A |
| `.claude/rules/deploiement.md`, `.claude/rules/mcp-oauth.md`, `tasks/todo.md` (modifiés) | règles, notes de release, reports classés | 6B |

Les tests de chaque tâche sont nommés dans la tâche. Ils vivent sous `backend/tests/` (même arborescence que le source), `frontend/tests/` ou `tools/tests/`.

---

## Partie 1 — livrable sans préprod

### Task 1 : Ingress de préprod des chemins machine — **sensible** (exposition)

**Files :**
- Create : `k8s/overlays/preprod/ingress-mcp-oauth.yaml`
- Modify : `k8s/overlays/preprod/kustomization.yaml` (liste `resources`, commentaire l. 118-122)
- Test : `backend/tests/Shared/Infrastructure/Kubernetes/PreprodBasicAuthScopeTest.php`

**Interfaces :**
- Consumes : `backend/tests/Support/KubernetesManifests.php` (`overlay('preprod')`, `documents()`, `resource()`) ; le routeur du conteneur, comme `OAuthMetadataIngressTest::testTheRouterServesTheDocumentsAtThoseVeryPaths` (l. 84-87).
- Produces : l'objet `Ingress` `cp-ghostotof-mcp-oauth`, hôte `preprod.cp-ghostotof.com`, chemins `Exact` `/api/mcp`, `/api/oauth/token`, `/api/oauth/revoke` → service `backend`, port 80. Liste fermée des objets hors Basic Auth en préprod : `cp-ghostotof-healthz`, `cp-ghostotof-oauth-metadata`, `cp-ghostotof-mcp-oauth`.

- [ ] **Step 1 : test rouge.** `PreprodBasicAuthScopeTest` (`KernelTestCase`) :
  - `testTheMainIngressKeepsTheBasicAuth` : le patch de l'overlay sur l'Ingress `cp-ghostotof` porte `auth-type: basic`, `auth-secret: preprod-basic-auth` et `auth-realm` ;
  - `testOnlyTheListedIngressObjectsEscapeTheBasicAuth` : tout objet `Ingress` du rendu de préprod (base + overlay) sans `auth-type` a un nom de la liste fermée ;
  - `testTheMcpOauthIngressRoutesExactlyTheMachinePaths` : l'objet porte exactement les trois chemins, tous `Exact`, tous vers `backend:80`, sur le seul hôte de préprod ;
  - `testTheRouterServesEachMachinePath` : chacun des trois chemins correspond à une route du routeur (`oauth_token`, `oauth_revoke`, la route du serveur MCP) ;
  - `testTheMcpOauthIngressCarriesNoAnnotationNorCertificate` : ni `metadata.annotations`, ni `spec.tls` ;
  - `testTheKustomizationListsIt` : `ingress-mcp-oauth.yaml` figure dans `resources` ;
  - `testTheConsentTheAuthorizationAndTheAccountRoutesStayBehindTheBasicAuth` : aucun chemin d'un objet hors Basic Auth n'est `Prefix`, et aucun n'est égal à `/api/oauth/authorize`, `/api/oauth/consent`, `/api/me`, `/api/backoffice`, `/` ni ne commence par `/fr` ou `/en`.
- [ ] **Step 2 : vérifier l'échec** — `--filter PreprodBasicAuthScopeTest` : fichier `ingress-mcp-oauth.yaml` absent ; `testTheMainIngressKeepsTheBasicAuth` et `testTheConsentTheAuthorizationAndTheAccountRoutesStayBehindTheBasicAuth` déjà verts (ils gardent l'existant).
- [ ] **Step 3 : implémenter** l'objet, en copiant le commentaire d'`ingress-healthz.yaml` (pourquoi un objet à part, pourquoi ni `tls` ni annotation, `Exact` l'emporte sur `Prefix`, redirection 308 héritée de l'hôte) et en citant D-A. Ajouter la ressource ; réécrire le commentaire l. 118-122 : seuls les trois chemins machine et les deux documents échappent à la Basic Auth, l'autorisation et le consentement y restent.
- [ ] **Step 4 : vérifier** — `--filter 'PreprodBasicAuthScopeTest|OAuthMetadataIngressTest|TlsExpiryWatchCoversEveryIngressHostTest|IngressBuffersRequestBodiesTest|AcmeSolverReachableFromIngressTest|KubernetesManifestsTest'` vert.
- [ ] **Step 5 : commit** — `feat(k8s): la préprod sert les chemins machine MCP et OAuth sans Basic Auth (#653)`.

### Task 2 : l'audit prouve la portée de la Basic Auth, la 308 et le défi Bearer — **sensible** (exposition)

**Files :**
- Modify : `tools/audit-prod.sh`, `.claude/rules/outillage-smoke.md`
- Test : `tools/tests/audit-prod.test.sh`

**Interfaces :**
- Consumes : `CURL_OPTS_ANONYMOUS` (l. 39), `audit_carries_basic_auth`, `section()`, `FAILURES`, le patron de sonde de redirection de la section 3 (l. 134-146 : `-o /dev/null -w '%{http_code} %{redirect_url}'`, un seul appel) ; dans le test, `copy_tools`, `run_audit`, `probe_calls`, `audit_call_problems`, `pass`/`fail`.
- Produces : deux fonctions de `tools/audit-prod.sh`, appelées après `check_oauth_metadata` (l. 351-395) :
  - `check_preprod_basic_scope` : seulement si `audit_carries_basic_auth=1` ; une sonde anonyme `-D - -o /dev/null` par chemin de la liste `/`, `/fr/oauth/consent`, `/api/oauth/authorize`, `/api/oauth/consent`, `/api/me/mcp-connections` ; échec (`FAILURES`) si le statut n'est pas 401 ou si aucune ligne `WWW-Authenticate: Basic` (casse ignorée) n'est reçue ;
  - `check_mcp_oauth_transport` : dans les deux environnements, (a) une sonde anonyme par chemin `/api/mcp`, `/api/oauth/token`, `/api/oauth/revoke`, échec si une ligne `WWW-Authenticate: Basic` est reçue ; (b) `http://` sur les deux documents `/.well-known/…` et sur `/api/oauth/token`, échec si la réponse n'est pas `308 https://<même hôte><même chemin>` ; (c) `curl -q -sS "${CURL_OPTS_ANONYMOUS[@]}" -D - -o /dev/null -H 'Authorization: Bearer invalid' "${BASE}/api/mcp"`, échec si l'en-tête `WWW-Authenticate` n'est pas exactement la chaîne de D-B.
- Le faux `curl` du test gagne `FAKE_CURL_RESPONSES` : un fichier de lignes `URL|CODE|REDIRECT|EN-TÊTE` ; pour une URL listée, il écrit `HTTP/2 CODE` puis l'en-tête sur la cible de `-D`, remplace `%{http_code}` et `%{redirect_url}` dans `-w`, et sort 0. Une URL absente garde le comportement actuel (sortie 7).

- [ ] **Step 0 : mesurer en dev** — `docker compose exec -T backend curl -q -sS -D - -o /dev/null -H 'Authorization: Bearer invalid' http://localhost:8080/api/mcp` : un 401 et le défi `invalid_token` sur un **GET**. Si le GET ne le donne pas, la sonde (c) passe en `POST` et `-X` s'ajoute à la liste d'`audit_call_problems`, avec sa raison en commentaire.
- [ ] **Step 1 : test rouge.** Dans `audit-prod.test.sh`, cinq cas :
  - « préprod : 401 Basic sur le consentement, l'autorisation, le compte et la SPA » : réponses 401 + `WWW-Authenticate: Basic realm="…"` → l'audit passe ; l'une d'elles à 200 → l'audit sort 1 et nomme le chemin ;
  - « prod : aucune sonde de Basic Auth » : `audit_carries_basic_auth=0` → aucune des cinq URL n'est appelée (`probe_calls`) ;
  - « chemins machine sans défi Basic » : `/api/oauth/token` répond `401` + `WWW-Authenticate: Basic …` → sortie 1 ;
  - « http:// → 308 https:// sur les documents et le point de jeton » : `200` sur `http://…/api/oauth/token` → sortie 1 ; `308` vers un autre chemin → sortie 1 ;
  - « défi Bearer exact » : un défi sans `error="invalid_token"` → sortie 1 ;
  - et, pour tous : `audit_call_problems` ne signale rien (aucune sonde anonyme ne porte `-K`, chaque appel commence par `-q`).
- [ ] **Step 2 : vérifier l'échec** — `bash tools/tests/audit-prod.test.sh` : les cas nouveaux échouent, fonctions absentes ; les cas existants restent verts.
- [ ] **Step 3 : implémenter** les deux fonctions et le faux `curl`. Dans `outillage-smoke.md` : les deux sondes, la liste fermée des chemins sondés, la raison de la sonde anonyme en clair (l'identifiant Basic partirait sur `http://`), D-B.
- [ ] **Step 4 : vérifier** — `bash tools/tests/audit-prod.test.sh` et `bash tools/check-claude-rules.sh` verts.
- [ ] **Step 5 : commit** — `feat(audit): sondes de la Basic Auth de préprod, de la 308 et du défi Bearer (#653)`.

### Task 3 : Job `backend-mcp-client-register`

**Files :**
- Create : `k8s/base/mcp-client-register-job.yaml`
- Modify : `tools/tests/run-job.test.sh`, `k8s/README.md`
- Test : `backend/tests/Mcp/Connection/Infrastructure/Kubernetes/McpClientRegisterJobManifestTest.php`

**Interfaces :**
- Consumes : `create-user-job.yaml` (patron), `backend/tests/Security/User/Infrastructure/Kubernetes/CreateUserJobManifestTest.php` (patron du test), la commande `app:mcp:client:register` (`--client-id` 1-255 `[A-Za-z0-9._:/-]`, `--name` 1-100, `--redirect-uri` répétable 1 à 10, `--no-interaction`).
- Produces : Job `backend-mcp-client-register`, hors `kustomization.yaml` ; volume `configMap` `mcp-client-register` monté en lecture seule sous `/run/config/mcp-client-register/` ; aucun `${…}` à substituer.

- [ ] **Step 1 : test rouge.** `McpClientRegisterJobManifestTest` :
  - `testItIsNotListedByAnyKustomization` ;
  - `testItRunsOnceAndCleansItself` : `backoffLimit: 0`, `activeDeadlineSeconds: 360`, `ttlSecondsAfterFinished: 86400` ;
  - `testItCarriesNoServiceAccountToken` et `testItRunsUnprivileged` (`runAsNonRoot`, `fsGroup: 10001`, `seccompProfile: RuntimeDefault`, `allowPrivilegeEscalation: false`, système de fichiers racine en lecture seule) ;
  - `testItSeedsTheSystemCacheFirst` (initContainer `seed-cache-system`) ;
  - `testItBoundsTheLockWait` (`PGOPTIONS` contient `-c lock_timeout=5s`) ;
  - `testItReadsItsParametersFromTheMountedConfigMap` : volume `configMap` `mcp-client-register`, `readOnly: true`, la commande lit `client-id`, `name` et `redirect-uris` sous `/run/config/mcp-client-register/`, ne contient ni `eval` ni `${`, et finit par `exec php bin/console app:mcp:client:register --no-interaction`.
  - Dans `run-job.test.sh`, un cas sur le modèle des l. 215-221 : « Job backend-mcp-client-register, plus aucun placeholder ».
- [ ] **Step 2 : vérifier l'échec** — `--filter McpClientRegisterJobManifestTest` : manifeste absent ; `bash tools/tests/run-job.test.sh` : cas nouveau en échec.
- [ ] **Step 3 : implémenter** le manifeste (D-D). Commande du conteneur :
  ```sh
  set --
  while IFS= read -r uri || [ -n "$uri" ]; do set -- "$@" --redirect-uri="$uri"; done < /run/config/mcp-client-register/redirect-uris
  exec php bin/console app:mcp:client:register --no-interaction \
    --client-id="$(cat /run/config/mcp-client-register/client-id)" \
    --name="$(cat /run/config/mcp-client-register/name)" "$@"
  ```
  README, après « Créer un compte super-administrateur (issue #386) » (l. 2092) : créer la ConfigMap `--from-file` depuis un dossier `mktemp -d` (trois fichiers), `tools/run-job.sh "$NS" k8s/base/mcp-client-register-job.yaml "$IMAGE" 300`, lire les journaux du pod, `kubectl -n "$NS" delete configmap mcp-client-register`. Ajouter le Job aux listes « hors kustomize » (l. 2231 et l. 2309).
- [ ] **Step 4 : vérifier** — `--filter 'McpClientRegisterJobManifestTest|SystemCachePodVolumeTest|ConsoleLockWaitBoundTest|OperatorExecBoundaryTest|CreateUserJobManifestTest'` vert ; `bash tools/tests/run-job.test.sh` vert.
- [ ] **Step 5 : commit** — `feat(k8s): Job d'enregistrement d'un client MCP pré-enregistré (#653)`.

### Task 4A : page « Brancher votre assistant » — contenu de la connexion

**Files :**
- Modify : `frontend/src/domain/portfolio/entities/ConnectAssistantContent.ts`, `frontend/src/infrastructure/portfolio/content/fr.ts`, `frontend/src/infrastructure/portfolio/content/en.ts`
- Test : `frontend/tests/infrastructure/portfolio/StaticPortfolioContentRepository.spec.ts`

**Interfaces :**
- Produces : dans `ConnectAssistantContent`, le champ
  ```ts
  readonly connection: {
    readonly heading: string
    readonly paragraphs: readonly string[]
    readonly byClient: readonly {
      readonly guideId: 'claude-code' | 'claude-apps' | 'chatgpt' | 'phpstorm'
      readonly steps: readonly string[]
    }[]
  }
  ```
  Le docblock du type ne dit plus « phase 1 ».

- [ ] **Step 1 : test rouge.** Dans `StaticPortfolioContentRepository.spec.ts`, pour `fr` et `en` :
  - `sert un bloc de connexion pour chaque client qui ouvre le palier de confiance` : `connection.byClient` porte exactement `claude-code`, `claude-apps`, `chatgpt`, `phpstorm`, chaque `guideId` existe dans `clients.guides`, chaque liste d'étapes est non vide ;
  - `explique l'invitation, le consentement, la révocation et les durées` : les paragraphes mentionnent le palier de confiance sur invitation, la page de consentement, « Mes connexions MCP » (« My MCP connections ») et la durée maximale d'une connexion ;
  - `nomme toujours get_nominative_corpus dans neverServed et sert la connexion à part` : le premier élément de `neverServed.items` contient `` `get_nominative_corpus` `` et ne contient plus « pas encore ouverte » (« not open yet ») ; aucun palier de `served.tiers` n'a l'id `trusted` ;
  - `dit le journal d'une connexion dans le texte de confidentialité` : `privacy.text` mentionne le journal d'audit des connexions.
- [ ] **Step 2 : vérifier l'échec** — `npx vitest run tests/infrastructure/portfolio/StaticPortfolioContentRepository.spec.ts` : `connection` indéfini, élément `neverServed` encore au texte de phase 1.
- [ ] **Step 3 : implémenter** le champ et le contenu, FR puis EN (D-E) :
  - paragraphes : le palier de confiance s'ouvre sur invitation de l'auteur du site ; le client ouvre une page de connexion, puis une page de consentement qui nomme le client et ce qu'il recevra ; la connexion se révoque à tout moment dans « Mes connexions MCP » ; durées relues dans la configuration (`ConnectionLifetimes`) avant d'écrire ;
  - Claude Code : `/mcp`, choisir `cp-ghostotof`, « Authenticate » ; ou `claude mcp login cp-ghostotof` ;
  - claude.ai : « Se connecter » sur le connecteur personnalisé ;
  - ChatGPT : le palier de confiance n'y est pas encore ouvert ; les paliers anonyme et de base restent servis ;
  - PhpStorm : lancer Claude Code dans le terminal de l'IDE, puis les étapes de Claude Code ;
  - réécrire l'élément 1 de `neverServed` (rien de nominatif sans connexion MCP ; `get_nominative_corpus` le sert sur une connexion du palier de confiance) et retirer le commentaire l. 231-233 ;
  - ajouter le journal d'audit des connexions à `privacy.text`.
- [ ] **Step 4 : vérifier** — la spec ciblée verte ; `docker compose exec -T -u dev backend php bin/phpunit --filter ConnectAssistantPageMirrorsCatalogueTest` vert ; `make front-build` vert (type).
- [ ] **Step 5 : commit** — `feat(front): la page « Brancher votre assistant » explique la connexion MCP (#653)`.

### Task 4B : page « Brancher votre assistant » — rendu — **accessibilité**

**Files :**
- Modify : `frontend/src/presentation/pages/ConnectAssistantPage.vue` (rendu après `privacy`, commentaire l. 17-29)
- Test : `frontend/tests/presentation/pages/ConnectAssistantPage.spec.ts`

**Interfaces :**
- Consumes : `ConnectAssistantContent.connection` (Task 4A) ; les guides existants, par `guideId` pour leur nom.

- [ ] **Step 1 : test rouge.** Dans `ConnectAssistantPage.spec.ts` :
  - `rend le bloc de connexion en h2, puis un h3 par client, sans saut de niveau` (sur le modèle des cas l. 144, 153 et 201) ;
  - `rend les étapes de chaque client en liste ordonnée, avec le nom du guide` ;
  - `rend le bloc en anglais sous la locale en` ;
  - `ne présente aucune violation axe avec le bloc de connexion` (`expectNoAccessibilityViolation`).
- [ ] **Step 2 : vérifier l'échec** — `npx vitest run tests/presentation/pages/ConnectAssistantPage.spec.ts` : aucun titre de connexion rendu.
- [ ] **Step 3 : implémenter** le rendu : `<section aria-labelledby>`, `h2`, un `h3` par client, `<ol>` des étapes, le code entre backquotes rendu comme les étapes existantes. Réécrire le commentaire l. 17-29 : la page couvre désormais la phase 2.
- [ ] **Step 4 : vérifier** — la spec verte ; `make front-lint` vert.
- [ ] **Step 5 : commit** — `feat(front): rendu accessible du bloc de connexion MCP (#653)`.

### Task 5 : politique de confidentialité alignée sur le registre

**Files :**
- Modify : `frontend/src/infrastructure/portfolio/content/fr.ts`, `frontend/src/infrastructure/portfolio/content/en.ts` (bloc `privacyPolicy`, l. 97 et suivantes)
- Test : `frontend/tests/presentation/pages/PrivacyPolicyPage.spec.ts`

**Interfaces :**
- Consumes : registre §3.4 (connexions MCP), §6 (durées), §8 (destinataires et transferts) ; les événements d'audit `mcp-connection-granted`, `mcp-connection-revoked`, `mcp-access-token-refused`, `mcp-grant-refused`, `mcp-client-metadata-refused`, `mcp-client-row-not-admitted`, `nominative-corpus-read`, `session-refused-after-credentials-change`, `session-refused-for-another-account`.

- [ ] **Step 1 : test rouge.** Dans `PrivacyPolicyPage.spec.ts`, pour `fr` et `en` :
  - `décrit les connexions MCP dans une section à part` : un `h2` « Connexions MCP » (« MCP connections ») ; la section cite l'identifiant du compte, le client, la portée, les dates et la cause de révocation, les jetons conservés sous forme d'empreinte, la base légale (exécution du service demandé) ;
  - `donne les durées de conservation des connexions` : code 10 minutes, jeton d'accès 1 heure, jeton de rafraîchissement 30 jours, connexion 30 jours sans usage et 90 jours au plus, autorisation abandonnée 1 heure, lignes révoquées 6 mois, purge quotidienne ;
  - `ne dit plus qu'aucune donnée ne quitte l'Union européenne` : la section des transferts ne contient ni « Aucun transfert » ni « No transfer », et nomme le client MCP et le fournisseur d'IA choisis par la personne ;
  - `mentionne le journal d'audit des connexions` ;
  - le cas existant de la date (l. 18) attend la nouvelle date.
- [ ] **Step 2 : vérifier l'échec** — `npx vitest run tests/presentation/pages/PrivacyPolicyPage.spec.ts` : section absente, transferts au texte ancien.
- [ ] **Step 3 : implémenter** (D-F) : la section MCP, les durées relues dans la configuration avant d'écrire, la réécriture des transferts (le site ne transfère rien ; le client et le fournisseur choisis reçoivent jetons et corpus demandé, sous leur responsabilité ; HIBP reçoit un préfixe de cinq caractères, non personnel). `lastUpdated` prend la date du commit de cette tâche, au format existant (« Dernière mise à jour : 30 novembre 2026 » / « Last updated: November 30, 2026 » si le commit tombe ce jour-là).
- [ ] **Step 4 : vérifier** — la spec verte ; axe toujours sans violation (cas existant).
- [ ] **Step 5 : commit** — `docs(rgpd): la politique de confidentialité décrit les connexions MCP et les transferts réels (#653)`.

### Task 6A : registre, ADR et procédure de préprod

**Files :**
- Modify : `docs/rgpd/registre-traitements.md` (§3.4 « Mesures de sécurité », journal d'en-tête), `docs/adr/0006-serveur-mcp.md` (conséquences : la préprod), `k8s/README.md` (§2bis, l. 577)

Documentation seule, sans test.

- [ ] **Step 1 : registre** — §3.4 : en préprod, seuls les trois chemins machine et les deux documents échappent à la Basic Auth ; journal d'en-tête : alignement de la page et de la politique (Tasks 4A, 5).
- [ ] **Step 2 : ADR 0006** — dans les conséquences : la préprod lève la Basic Auth sur les chemins machine (D-A), l'autorisation et le consentement y restent. L'amendement de D3 sur les URL de découverte attend L9.
- [ ] **Step 3 : README §2bis** — la liste des chemins hors Basic Auth et l'audit qui la prouve (Task 2).
- [ ] **Step 4 : commit** — `docs(mcp): la préprod sans Basic Auth sur les chemins machine (#653)`.

### Task 6B : règles, notes de release, vérifications de fin

**Files :**
- Modify : `.claude/rules/deploiement.md`, `.claude/rules/mcp-oauth.md`, `tasks/todo.md`

Documentation seule, sans test. `mcp-oauth.md` ne se relit jamais à la main : `grep -n 'Basic\|préprod'`, puis `sed` sur la ligne trouvée, après un `Read` d'un fichier de la zone.

- [ ] **Step 1 : règles** — `deploiement.md` : une phrase sur `ingress-mcp-oauth.yaml` (liste fermée, `PreprodBasicAuthScopeTest`) et sur le Job (ConfigMap `--from-file`, D-D). `mcp-oauth.md` : une phrase, les chemins machine hors Basic Auth en préprod. `bash tools/check-claude-rules.sh` vert.
- [ ] **Step 2 : `tasks/todo.md`** — notes de release : **aucune migration** et **aucune variable d'environnement** apportées par T14 ; un objet Ingress de préprod ; un Job hors kustomize ; des sondes d'audit nouvelles. Classer chaque report de T8, T9 et T12 (l. 246-271) : soldé (preuve), fait par une tâche de ce plan, ou mesuré en L6/L8.
- [ ] **Step 3 : vérifications de fin, sorties lues** — `make back-quality`, `make back-test`, `make front-test`, `make front-lint`, `make front-build`, `bash tools/tests/audit-prod.test.sh`, `bash tools/tests/run-job.test.sh` tous verts ; `git status` propre hors des fichiers de la tâche.
- [ ] **Step 4 : commit** — `docs(mcp): règles et notes de release de la livraison de la phase 2 (#653)`. La PR vise `feature/379-mcp-paliers`.

## Partie 2 — préprod, essais, prod

Rien ici ne s'exécute sans la partie 1 fusionnée dans la mère. Un agent prépare et lit ; il ne fusionne, ne pousse sur `develop` ni sur `main`, ne tague et ne commente une issue qu'avec l'accord de l'auteur. Marques : **[accord]** l'auteur décide ; **[mains]** l'auteur agit lui-même.

- [ ] **L1 — PR de T14 vers la mère**, relectures de la série, Pipeline verte ; fusion autonome dans la boucle si tout est vert.
- [ ] **L2 — fermer #653 à la main plus tard** (`Closes` ne ferme rien hors de la branche par défaut) : seulement après L9.
- [ ] **L3 — PR de clôture mère → `develop`** **[accord]** : archive la spec et `tasks/` sous `.claude/specs/archive/<AAAA-MM-JJ>-0007-mcp-server/`, retire l'ignore d'audit #768. La fusion est celle de l'auteur.
- [ ] **L4 — branche `release/$(tools/next-version.sh)`** et `RELEASE_NOTES.md` **[accord]**, selon `.claude/rules/flux-git-et-release.md` (lire la règle avant).
- [ ] **L5 — déploiement en préprod** : lire le run `Pipeline` du SHA (pas CodeQL), `smoke-test-preprod`, `audit-preprod` (sondes de la Task 2 vertes) et `postgres-hba-preprod`.
- [ ] **L6 — contrôles en lecture seule** **[mains]** : la requête de T13 (plan T13, Task 19, Step 5) devient un contrôle d'après migration sur `mcp_client` : aucune ligne hors des bornes, aucune ligne pré-enregistrée sur un domaine CIMD autorisé. Lire `resolv.conf` du pod backend et mesurer le délai de résolution de `claude.ai` et `chatgpt.com` ; décider d'un `dnsConfig` (question ouverte Q15).
- [ ] **L7 — compte de confiance de préprod** par le flux d'invitation **[mains]** (jamais un compte nommé dans le dépôt).
- [ ] **L8 — essais avec les comptes de l'auteur** **[mains]** :
  - Claude Code (`/mcp` → « Authenticate », puis `claude mcp login cp-ghostotof`), claude.ai web, ChatGPT en mode développeur, PhpStorm par Claude Code dans le terminal de l'IDE ;
  - une question à laquelle chaque client répond depuis le corpus (public pour ChatGPT tant que D-E vaut) ;
  - révoquer dans « Mes connexions MCP », puis rappeler : 401 `invalid_token` dès la requête suivante ;
  - ce que ChatGPT fait d'un 401 et ce qu'il lit de `securitySchemes` (premier niveau ou `_meta`) ;
  - les 429 des zones `oauth` et `mcp` face aux IP de sortie partagées ;
  - lire les journaux de l'Ingress et de nginx : URL de découverte demandées par chaque client, chemins de repli (D-C), document CIMD de claude.ai web.
- [ ] **L9 — consigner** par une PR `fix/*` vers la branche de release : « Journal des validations » de la spec (domaine écrit `<site>`, comme le veut l'audit de sensibilité de la spec), amendement daté de l'ADR 0006 D3, commentaire sur #653 **[accord]** (visible de tous). Corriger la page si un essai la contredit.
- [ ] **L10 — fusion de la release dans `main`** **[accord]**, puis essais en prod de Claude Code, claude.ai et ChatGPT, et lecture de l'audit de prod.

## Limites acceptées

- **En préprod, la personne saisit l'identifiant Basic** à l'autorisation et au consentement (D-A) ; jamais en prod.
- **Les chemins de découverte de repli restent sous Basic Auth en préprod** (D-C), tant qu'aucun essai ne montre un client qui s'y arrête.
- **Les zones nginx comptent par IP et par pod**, face aux IP de sortie partagées des connecteurs hébergés : un 429 entre deux personnes d'un même fournisseur reste possible ; L8 le mesure.
- **Le palier de confiance n'est pas ouvert depuis ChatGPT** tant que `private_key_jwt` est hors périmètre (D-E).
- **Aucun test ne peut chercher le nom de l'auteur dans la page** sans le secret ; la page n'écrit que « l'auteur du site », et la relecture de la PR le vérifie.
- **La ConfigMap du Job survit si l'opérateur oublie de la supprimer** ; elle ne porte aucun secret (identifiant public, nom, redirections).

## Auto-relecture du plan

- **Couverture du ticket** :
  - Basic Auth levée sur les chemins MCP et OAuth machine (Task 1), prouvée partout ailleurs (Tasks 1, 2) ;
  - Job `app:mcp:client:register` (Task 3) ;
  - page bilingue, Vitest (Tasks 4A, 4B) ;
  - registre et politique à jour (Tasks 5, 6A) ;
  - connexions réelles depuis Claude Code, claude.ai et ChatGPT, réponse fondée sur le corpus, comportement de ChatGPT face au 401 (L8) ;
  - URL de découverte consignées (L9) ;
  - Pipeline verte sur la branche de release (L5).
  - Reports de T8 : Job (3), Basic Auth (1, 2), politique (5), CORS (soldé), HTTP clair (2), 10 req/min (L8). Reports de T9 : `securitySchemes` et `_meta` (soldés dans le code, observés en L8), 401 `invalid_token` (2, L8), transferts (5), quota (hors périmètre), D8 (2, D-B). Reports de T12 : vrais domaines et résolveur natif (L8), sortie réseau (soldée), document de ChatGPT (L8), délais DNS (L6).
- **Cohérence des types** : `connection.byClient[].guideId` (4A) ⊂ ids de `clients.guides` (`claude-code`, `claude-apps`, `chatgpt`, `phpstorm`) → rendu (4B) ; nom de l'objet `cp-ghostotof-mcp-oauth` identique en Task 1, Task 6A et Task 6B ; ConfigMap `mcp-client-register` et chemin `/run/config/mcp-client-register/` identiques au manifeste, au test et au README (Task 3) ; nom du serveur `cp-ghostotof` (`MCP_SERVER_LOCAL_NAME`) dans `claude mcp login`.
- **Taille des tâches** : toutes à quatre fichiers au plus, tests compris ; la documentation est coupée en 6A (trois fichiers) et 6B (trois fichiers), deux commits.
- **Review Focus** : les cinq lignes ont chacune leur test nommé, dans la tâche qui possède le code (1 et 2, 1, 2, 4A, 5).
