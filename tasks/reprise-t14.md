# T14 (#653) — Reprise

État tenu par `/cpg-dev` : lu en premier par `/cpg-dev reprise spec-0007-t14`.

## Où en est la tâche

- **État au 2026-11-30** : étape **04 close** — plan `tasks/plan-t14-livrer-phase-2.md` commité (`6b0da56a`, 8 tâches de partie 1 : 1, 2, 3, 4A, 4B, 5, 6A, 6B ; partie 2 : étapes L1 à L10, préprod). Contrôlé par le fil principal (aucun marqueur, arbre propre). Étape **05** : un agent par tâche (sonnet/high), l'un après l'autre. **Prochaine action** : Task 3 (Job, indépendante des questions), puis Task 1 et 2 après la réponse sur D-A, Task 4A/4B après la réponse sur D-E.
- Questions posées à l'utilisateur le 2026-11-30 : D-A (trois chemins `Exact` au lieu du `Prefix` `/api/oauth` du ticket) ; D-E / Q2 (ChatGPT sans palier de confiance tant que `private_key_jwt` : ticket à part) ; le reste suit les recommandations du plan.
- Branche : `feature/spec-0007-t14-livrer-phase-2`, coupée le 2026-11-30 de la mère
  `feature/379-mcp-paliers` à jour (tête `08589274`, fusion de la PR #786, #732 ; Pipeline de la mère
  verte). Non poussée. PR vers la mère, jamais `develop` ; #653 se ferme à la main après la fusion.
- Point fixe de la première relecture (étape 07) : `08589274`.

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

- (aucun pour l'instant)
