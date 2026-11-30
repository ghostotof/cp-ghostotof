# T14 (#653) — Reprise

État tenu par `/cpg-dev` : lu en premier par `/cpg-dev reprise spec-0007-t14`.

## Où en est la tâche

- **État au 2026-11-30** : étape **04 close** — plan `tasks/plan-t14-livrer-phase-2.md` commité (`6b0da56a`, 8 tâches de partie 1 : 1, 2, 3, 4A, 4B, 5, 6A, 6B ; partie 2 : étapes L1 à L10, préprod). Contrôlé par le fil principal (aucun marqueur, arbre propre). Étape **05** : un agent par tâche (sonnet/high), l'un après l'autre. **Prochaine action** : relecture de la série 1 (Tasks 3, 1, 2) — `/code-review medium` sur `diff 08589274...HEAD`
  + `agent-skills:security-auditor` (Basic Auth, exposition) ; puis Tasks 4A, 4B, 5, 6A, 6B.
  - **Task 1 faite** : `0170f633` — Ingress `cp-ghostotof-mcp-oauth` (3 chemins `Exact`), `PreprodBasicAuthScopeTest` (7 tests,
    rouge 4/7 pour la bonne raison, vert contrôlé). Écarts : routeur contrôlé par chemin et non par nom de route ; rendu lu
    fichier par fichier (pas de `kustomize build`).
  - **Task 2 faite** : `514571cc` — `check_preprod_basic_scope` (6quater), `check_mcp_oauth_transport` (6quinquies), faux `curl`
    `FAKE_CURL_RESPONSES`. Step 0 : le GET donne le défi Bearer, sonde en GET. Rouge 26 cas nouveaux, vert contrôlé.
    Écarts : 8 URL exemptées du contrôle `-K` (liste fermée) ; `audit_call_problems` sur 4 runs seulement.
  - **Task 3 faite** : `6b940112` — Job `backend-mcp-client-register` (ConfigMap `--from-file`), test du manifeste, cas `run-job.test.sh`, README. Premier agent arrêté par saturation de contexte (règles `mcp*.md` chargées par un `Write` sous `tests/Mcp/`) après le rouge vérifié ; second agent : rouge du cas shell vérifié, vert contrôlé par le fil principal (57 tests). Écart justifié : `SystemCachePodVolumeTest::MANIFESTS` complété. **Leçon pour les briefs** : jamais `Read`/`Write`/`Edit` sous `backend/src/Mcp/`, `backend/tests/Mcp/` ni sur `mcp*.md` ; shell seulement.
- Le plan s'exécute avec ses recommandations (D-A à D-H).
- Branche : `feature/spec-0007-t14-livrer-phase-2`, coupée le 2026-11-30 de la mère
  `feature/379-mcp-paliers` à jour (tête `08589274`, fusion de la PR #786, #732 ; Pipeline de la mère
  verte). Non poussée. PR vers la mère, jamais `develop` ; #653 se ferme à la main après la fusion.
- Point fixe de la première relecture (étape 07) : `08589274` ; série 1 relue à `514571cc`.
- **Série de corrections de la série 1, faite** (point fixe `c99191fe`) : `4653cdbe` (sondes de l'audit : statut attendu
  par chemin mesuré en dev — `/api/mcp` 406, `token`/`revoke` 405 + `Allow: POST` —, Basic à toute position, une seule
  ligne `WWW-Authenticate`, 6quater étendue), `eba8107a` (Job : ConfigMap résiduelle supprimée et arrêt sur échec dans le
  README, `redirect-uris` sans CR ni ligne vide, overlays, durcissement, fin de commande, compteurs recomptés : 18 pod
  specs), `c0619e93` (`auth-type: basic` + `auth-secret` exigés, liste fermée des chemins hors Basic Auth + préfixes
  interdits, garde C3 `NoApiRouteParameterAcceptsASlashTest`, 4 mutations vues rouges), `1e0fab9e` (documents périmés,
  règle C1, note C2). **Prochaine action** : relire cette série (`/code-review medium` sur `diff c99191fe...HEAD` +
  `agent-skills:security-auditor`), puis Tasks 4A, 4B, 5 (relues en une série), 6A, 6B, relectures complètes, PR vers la
  mère, fusion quand tout est vert.

## Ce qui conditionne le plan

- **La préprod ne se déploie que depuis une branche `release/*`** (`pipeline.yml`, job `deploy-preprod` ;
  `flux-git-et-release.md`). Les essais des vrais clients (Claude Code, claude.ai, ChatGPT) et le relevé
  des URL de découverte exigent donc que la mère passe par `develop` puis par une release : action à
  faire valider par l'utilisateur, jamais décidée seule.
- **Essais à la charge de l'utilisateur** : secret Basic de préprod, comptes claude.ai et ChatGPT.
- **Décisions de l'utilisateur attendues** (issue #653 et commentaire du 2026-11-19) :
  1. ChatGPT, refusé `invalid-document` tant que son document CIMD déclare `private_key_jwt` : le
     supporter ou non ;
  2. la branche `openai/` de la tâche 9 : la retirer si ChatGPT traite un 401 ;
  3. le document CIMD réel du connecteur web claude.ai, si ses redirections sont sur un autre hôte que
     son `client_id`.
- Lien avec #339 (accès à la préprod, en pause) : la levée de la Basic Auth sur les seuls chemins MCP et
  OAuth était « à trancher avec #339 ».

## Décisions de l'utilisateur

- 2026-11-30 : « enchaîne sur #653 quand la Pipeline de la mère est verte » (Pipeline 46357570863 verte
  sur `08589274`).
- 2026-11-30 : « enchaîne sur l'implémentation quand le plan est prêt » ; « enchaîne les relectures sans
  m'attendre » ; « fusionne la PR vers la mère quand tout est vert » (Pipeline verte sur la tête, PR `clean`,
  relectures closes, suite et `make back-quality` verts ; puis supprimer la branche distante, fermer #653 à la
  main, attendre la Pipeline de la mère) ; « mets à jour le suivi portfolio à chaque étape close ».
- 2026-11-30, réponses aux questions du plan : **D-A validée** (trois chemins `Exact` : `/api/mcp`, `/api/oauth/token`,
  `/api/oauth/revoke`, écart assumé au ticket) ; **D-E validée** (ChatGPT : la page dit que le palier de confiance n'y est
  pas encore ouvert ; mesure en préprod, puis ticket séparé avec audit sécurité, à ouvrir après la mesure).
- 2026-11-30, série 1 : « enchaîne les corrections si la relecture trouve quelque chose » ; « corrige aussi les remarques
  mineures à risque réel » ; « enchaîne sur la Task 4A après les corrections » ; « enchaîne sur la Task 4B après la 4A »
  (4A et 4B relues ensemble, sur leur seul diff) ; « enchaîne sur la Task 5 après la 4B » ; « enchaîne sur les Tasks au fur
  et à mesure » ; « ouvre la PR vers la mère quand la partie 1 est finie » ; « enchaîne sur la relecture après les
  corrections ». 4A, 4B et 5 relues en une seule série.
- 2026-11-30, audit de sécurité de la série 1, C1 (`/api/mcp` hors Basic Auth sert en préprod le contenu anonyme et du
  palier de base) : **« Écrire la règle »** — la préprod ne contient que du contenu publiable (README §2bis,
  `paliers-et-exposition.md`).
- Ne vaut que jusqu'à la mère : tout pas vers `develop`, une release ou la préprod (L3 et suivantes) attend
  l'accord explicite de l'utilisateur.

## Interdits des briefs

- Ne jamais lire `.env.local` ni aucun fichier de secrets ; aucun secret en argument de processus ni tapé
  en session (CLAUDE.md, invariants du shell).
- Jamais de push sur `main` ni `develop`, jamais de tag à la main, jamais `[skip ci]` ni ses variantes.
- Ne jamais nommer un compte réel ni l'auteur dans le dépôt.
- PHPStan et Rector toujours en `-u dev` dans le conteneur backend.
- Zone `Mcp` : 180 Ko de règles chargées d'office ; pas de relecture manuelle des règles, `sed` après un
  premier `Read` ; une tâche de plus de quatre fichiers se découpe.

## Constats écrits non corrigés

- Relecture série 1 (`/code-review medium`, `diff 08589274...514571cc`) : 1 important (README : ConfigMap résiduelle non
  détectée, enregistrement avec d'anciennes valeurs) et 8 mineurs, tous à corriger (décision ci-dessus) sauf l'ADR 0006,
  amendé par la Task 6A. Audit sécurité : premier agent arrêté par saturation de contexte, relancé (shell seul).
- Audit de sécurité série 1 : C1 à C6 traités par la série de corrections. Notés sans correction : C7 (jeton en clair
  avant la 308, comme en prod), C8 (deux opérateurs simultanés), C9 (le Job reçoit tous les secrets du backend, comme
  les autres Jobs).
- Limites des corrections : une ligne de `redirect-uris` faite d'espaces n'est pas sautée ; les épingles overlays,
  durcissement et fin de commande du Job écrites sur un manifeste conforme (pas de mutation) ; garde C3 par trois sondes
  (`a/b`, `1/1`, `/`) ; statuts de l'audit mesurés en dev, à confirmer au premier audit de préprod (L5).
- ADR 0006 l. 533-534 périmé (« lève Basic Auth sur les seuls chemins MCP et OAuth ») : à corriger par la Task 6A.
