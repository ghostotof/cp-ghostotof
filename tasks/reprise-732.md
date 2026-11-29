# #732 — Reprise

État tenu par `/cpg-dev` : lu en premier par `/cpg-dev reprise 732`.

## Où en est le ticket

- **État au 2026-11-29** : rien d'implémenté. **Étape 04 close** : plan `tasks/plan-732-suivis.md` (commit
  `957021db`, agent `fable`/`high`, choix explicite de l'utilisateur). **Prochaine action** : faire trancher par
  l'utilisateur les questions ouvertes du plan (corriger ou accepter pour chaque point, voie A/B/C du point 6,
  sous-choix du point 5, noms des règles découpées, manière de tester le worktree), puis lancer l'étape 05,
  tâche 1 (découpe de `security-user.md`).
- Point 1 : déjà corrigé par #748 (`PublicRouteIgnoresRefusedSessionListener`, tests existants), sous réserve
  de l'accord de l'utilisateur.
- Constats annexes du plan, non corrigés : même défaut de format sur `/api/oauth/revoke` ;
  `RateLimiterLockFailureListener` (priorité 16) passe avant l'écouteur de la tâche 3 ; trois classes de la
  couche Application importent une exception DBAL ; le nom `CredentialsVersionClaimListener` deviendra imprécis
  après la tâche 4.
- Ticket : #732, « Spec 0007 — Suivi : relectures de « Mes connexions MCP » (#650) ». Parent #379, phase 2.
  Préalable de la tâche 14 (#653). Spec : `.claude/specs/0007-mcp-server.md`.
- Branche : `feature/spec-0007-732-suivis`, coupée le 2026-11-29 de `origin/feature/379-mcp-paliers`, tête
  `69373799` (fusion de la PR #782, T13). Pas d'amont configuré, branche non poussée. La PR visera la mère,
  jamais `develop`. #732 se ferme à la main après la fusion.
- **Arbre de travail** : worktree `/home/ghostotof/dev/cp-ghostotof-732`. L'arbre principal reste sur
  `feature/spec-0007-t13-backoffice-mcp`, déjà fusionnée.
  - Point à trancher avant l'étape 05 : les cibles `make` montent l'arbre principal dans les conteneurs, donc
    elles ne testent pas le code du worktree.
  - Deux voies possibles : basculer l'arbre principal sur la branche avec l'accord de l'utilisateur (le
    classificateur a refusé un `git switch` non demandé le 2026-11-29), ou bien monter le worktree.
- Point fixe de relecture : aucun pour l'instant. Base de diff de la branche : `69373799`.

## Décisions de l'utilisateur (2026-11-29)

- Plan d'abord (étape 04), puis implémentation.
- Une session neuve pour ce ticket : `/clear`, puis `/cpg-dev reprise 732`.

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
