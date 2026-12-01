# T14 (#653) — Reprise

État tenu par `/cpg-dev` : lu en premier par `/cpg-dev reprise spec-0007-t14`.

## Reprise du 2026-12-01 — reprendre ici

- **Série 21 relue** (`/code-review medium diff d0c19ac5...HEAD`, tête `dd3563aa`) : aucun constat critique, haut, moyen
  ni faible ; 5 nits écrits dans « Constats écrits non corrigés », aucun à risque réel : **critère d'arrêt atteint**, pas
  de série 22. La boucle relecture → corrections est close.
- **Preuves sur la tête** : `tools/tests/audit-prod.test.sh` 542 `ok`, sortie 0, 184 s en local ; shellcheck du job
  `tools-tests` et `tools/check-claude-rules.sh` : sortie 0. Rien sous `backend/` ni `frontend/` depuis `4cee92ad` : la
  preuve back et front de la série 16 vaut encore.
- **PR #787 ouverte** vers `feature/379-mcp-paliers` (tête `7210dbc2`, branche poussée). Pipeline 46546859418 :
  **`failure`** sur `tools-tests` seul (tous les autres jobs verts). Premier lancement de `audit-prod.test.sh` (l. 431) :
  2 FAIL, `probe_headers_body : corps de 20 Mo` et `: borne en octets` (cas de `ce6da77c`, jamais passés en CI), stderr
  `tr: write error: Broken pipe` / `head: error writing 'standard output'` / `yes: standard output: Broken pipe`. Cause :
  le runner GitHub transmet SIGPIPE **ignoré** ; le pipeline interne du faux curl (`yes | head`, `head /dev/zero | tr`)
  écrit alors ses EPIPE sur le stderr de `probe_headers_body`, et l'assertion « sans erreur » tombe. En local (SIGPIPE
  par défaut) les deux cas passent. Balayage local de toutes les suites du job sous `trap '' PIPE` : seule
  `git-config-isolation.test.sh` échoue, sur `audit-prod.test.sh` qu'elle rejoue.
- **Durée (question 13, bloquante)** : le premier lancement de `audit-prod.test.sh` a pris **5 min 58 s** sur le runner
  (184 s en local). Le job le lance en fait **trois fois** : l. 431, l. 452, et dans `git-config-isolation.test.sh`, qui
  rejoue chaque suite sous un environnement git hostile (249 s en local) alors que l'audit n'appelle pas git. Estimation
  CI après correction : ~20 min, contre un plafond de 10 ; retirer la seule l. 452 laisserait ~15 min. Décision à
  l'utilisateur : ne rien retirer ni relever sans lui.
- **Série 22 faite** (`cce057b2`, agent) : `pb_run` sous `trap '' PIPE`, faux curl `big`/`big-ascii` en `2>/dev/null`,
  invariant dans `outillage-smoke.md`. Vérifié par le fil principal sur la tête : `audit-prod.test.sh` sous
  `trap '' PIPE` 542 `ok`, 0 FAIL, sortie 0, 186 s. **Poussée** ; Pipeline **46552253091** lancée sur `cce057b2`
  (mesure de `tools-tests` en cours ; `cancel-in-progress` : ne rien pousser avant la fin du job).
- **Série 22 relue** (`/code-review medium diff 6d89885b...HEAD`) : ni critique, ni haut, ni moyen. **Un faible à risque
  réel**, introduit par la série : les `2>/dev/null` du faux cachent aussi ses vraies pannes (`yes` absent : sortie de
  36 octets, cas vert) ; les cas `big`/`big-ascii` n'ont qu'un plafond. Nits : commentaire « SIGPIPE » faux (le vrai
  curl ignore SIGPIPE, sort en 23 et écrit `curl: (23)` sous `-sS`, audit l. 490/499 et test l. 1136) ; `exit $?` du
  faux à remplacer par `exit 23` ; règle trop générale (l. 100/108 et 1236 ne la suivent pas, sans assertion de
  stderr) ; `env --default-signal=PIPE` rétablit un signal ignoré (bash non) ; « here and locally » ambigu.
- **Pipeline 46552253091 (tête `cce057b2`)** : `failure` sur `tools-tests` seul, en **7 min 12 s** (pas le timeout).
  Le premier `audit-prod.test.sh` passe en CI (**5 min 53 s**) : la série 22 tient. Échec suivant :
  `mcp-client-register.test.sh` (nouveau sur la branche, jamais passé en CI), cas « Ctrl-C pendant la copie (dd
  bloqué) », statut 2, aucun appel. Cause (confiance haute, par les sources) : le runner est passé sur **`ubuntu-26.04`**,
  dont les coreutils par défaut sont **uutils** (Rust) ; leur `timeout` relaie le signal puis **sort en code numérique**
  sans se le renvoyer (GNU se le renvoie) ; bash croit le Ctrl-C traité, la copie échoue, `refuse "copie impossible"`,
  sortie 2. Fail-closed (rien ne touche le cluster), mais le test a raison. La mère est verte sur la même image (run
  46357570863) : seuls les cas neufs de la branche sont touchés. Le message « sortie » de `check` est trompeur pour
  `signal_run` (il montre `$TMP/out`, reste d'un cas précédent).
- **Série 23 faite** (`7fb8a79f`, agent) : plancher ≥ 65 000 octets sur `big`/`big-ascii` (rouge vérifié : faux cassé,
  `taille=36`, FAIL), faux curl en `exit 23`, commentaires corrigés, règle précisée. 542 ok en normal et sous
  `trap '' PIPE` ; shellcheck (options de la Pipeline) et check-claude-rules : 0.
- **Série 24 faite** (`89bdace1`, agent) : traps INT/TERM/HUP qui notent le signal autour de la copie, puis
  `trap -` et `kill -s <SIG> "$$"` (indépendant du code de sortie de `timeout`) ; faux `timeout` à la uutils (rouge
  vérifié : statut 2, « copie impossible », 0,01 s, le symptôme de la CI) ; cas dossier temporaire effacé et SIGINT ignoré
  à l'entrée ; `check` montre le vrai stderr et la durée d'un cas signal. `mcp-client-register.test.sh` 108 ok,
  `run-job.test.sh` 76 ok, `git-config-isolation.test.sh` 28 ok, shellcheck et check-claude-rules 0. Doute écrit :
  SIGINT ignoré à l'entrée + signal reçu, GNU `timeout` donne déjà « copie impossible » (antérieur, fail-closed).
- **Séries 23 et 24 relues** (`/code-review medium diff 5b8615b3...HEAD`, tête `12df930b`) : ni critique, ni haut, ni
  moyen. Faible à risque réel : TERM et HUP pendant la copie ne sont pas testés avec le faux `timeout` uutils (retirer
  leur trap passerait inaperçu). Nits : `last_run` pas remis à `plain` dans `reset_case` (messages des trois derniers
  cas) ; cas « SIGINT ignoré à l'entrée » qui n'envoie aucun signal (commentaire trop large) ; commentaire de 233
  caractères dans `audit-prod.sh` l. 491 ; SIGTERM au seul script retardé jusqu'à la fin de la copie (≤ 5 s) ;
  `trap -` remet le défaut plutôt que le trap précédent ; le faux curl n'écrit pas `curl: (23)` (limite écrite, gardée).
  Branche poussée (`12df930b`), Pipeline **46555290528** en cours : ne rien pousser avant la fin de `tools-tests`.
- **Mesure de `tools-tests`** (Pipeline 46555290528, tête `12df930b`) : **arrêté par le plafond de 10 min**
  (« The job has exceeded the maximum execution time of 10m0s », 01:41:09 → 01:51:24), aucun FAIL (1 616 ok). Les autres
  jobs sont verts. Les cas uutils de la série 24 passent en CI. Durées :
  - suites avant l'audit : 51 s ;
  - premier `audit-prod.test.sh` (l. 431) : **7 min 14 s** (5 min 53 s sur le run 46552253091) ;
  - suites suivantes : 37 s ;
  - `git-config-isolation.test.sh` : coupé après 86 s.
  Projection : `git-config-isolation` rejoue l'audit (~8 à 9 min en CI), puis la l. 452 le relance (~6 à 7 min), soit
  **~22 à 25 min** pour un plafond de 10. Profil en CI : 521 cas à ~0,8 s, chacun lance tout `audit-prod.sh` avec un
  faux curl ; la matrice « chemins machine (avec / sans Basic Auth) » (238 cas) coûte ~218 s, soit la moitié.
  Options pour la question 13 (décision de l'utilisateur, rien n'est tranché) :
  - A. retirer la l. 452 en double : ~16 min ;
  - B. A + exclure l'audit de `git-config-isolation` : ~9,5 à 10,5 min, au plafond (51 s + 7 min 14 s + 37 s + ~2 min
    pour `git-config-isolation` sans l'audit ; les suites qui suivent `git-config-isolation` n'ont pas été mesurées) ;
  - C. un job parallèle dédié à l'audit, avec son propre plafond : ~8 min sur ce job, et ~3 min pour le job principal
    à condition que `git-config-isolation` ne rejoue plus l'audit (il rejoue tous les `*.test.sh`) ;
  - D. relever `timeout-minutes` (~30) ;
  - E. alléger la matrice « chemins machine » (par exemple un seul passage avec et sans Basic Auth par famille de
    réponses).
- **Micro-série 25 faite** (`11e131f5`, agent) : cas TERM et HUP pendant la copie avec le faux `timeout` uutils ;
  `last_run=plain` dans `reset_case` ; commentaire du cas « SIGINT ignoré » réduit ; ligne de 233 caractères
  d'`audit-prod.sh` coupée (texte identique) ; deux phrases sur le SIGTERM retardé et `trap -`. Rouge : retirer
  `kill -s "$got_signal"` donne 5 FAIL (INT GNU, INT/TERM/HUP uutils, dossier effacé). **Les cas TERM et HUP restent
  verts sans leur trap** : le signal vise tout le groupe et bash, sans trap, meurt aussitôt de TERM ou HUP (seul SIGINT
  est différé jusqu'à la fin de l'enfant). Ces traps ne changent l'issue d'aucun scénario trouvé ; leur seul effet est
  qu'un TERM envoyé au seul script attend la fin de la copie. Gardés (défaut), question 17 ci-dessous.
  `mcp-client-register.test.sh` 110 ok (rejoué par le fil principal : 110 ok, 15 s), `run-job` 76, `audit-prod` 542,
  `git-config-isolation` 28, shellcheck et check-claude-rules 0.
- **Série 25 relue** (`/code-review medium diff 0116f987...HEAD`, tête `691a747f`) : ni critique, ni haut, ni moyen ;
  **critère d'arrêt atteint**, pas de micro-série 26. Le relecteur a refait les rouges (sans trap TERM ou HUP : 110 ok ;
  sans `kill -s` : 5 FAIL) et recoupé les durées sur le journal. Faible, sur la note seule : estimations des options B
  et C trop optimistes, corrigées ci-dessus. Nits écrits dans « Constats écrits non corrigés ».
- **EN PAUSE (2026-12-01, `PAUSE #653`)** : tête `5b1ec848` poussée, corps de la PR #787 mis à jour (séries 22 à 25,
  section « Avant fusion » sur la durée), suivi portfolio en version 57. Pipeline **46557945464** sur `5b1ec848` : tous
  les jobs verts sauf `tools-tests`, de nouveau coupé à 10 min, sans aucun FAIL (1 618 `ok`). Le premier audit y a pris
  7 min 13 s. `mergeable_state` : `unstable`.
- **Reprise du 2026-12-01 (après la pause), question 13 tranchée : option C.** Pipeline **46559337588** sur `7f73c541` :
  même résultat (`tools-tests` seul `cancelled` au plafond, 02:12:50 → 02:23:04). Lu en lecture seule : le ruleset
  `develop — PR et phase 1` exige `tools-tests` (comme `DEVELOP_REQUIRED_CHECKS` de `tools/github-settings.sh`) ; celui
  de `main` exige les trois checks de la préprod ; la mère `feature/379-mcp-paliers` n'est pas protégée (aucune règle).
  Aucun ruleset ni `github-settings.sh` n'est modifié : ajouter `tools-audit-test` aux checks requis de `develop` est
  une action à confirmer par l'utilisateur (sans elle, une PR vers `develop` pourrait fusionner avec l'audit rouge ;
  les déploiements l'attendent quand même par leurs `needs`). Cela ne bloque pas la fusion vers la mère.
- **Série 26 faite** : `f45611ef` (non poussé). Job `tools-audit-test` (`timeout-minutes: 15 # habituel ~7 min`,
  checkout seul), l'audit retiré deux fois de `tools-tests` (`# habituel ~3 min`), `EXCLUDED_SUITE="audit-prod.test.sh"`
  dans `git-config-isolation.test.sh` avec une ligne `exclu` et une garde d'exclusion périmée (rouge vu sur copie),
  `tools-audit-test` dans les `needs` de `release-version` et `deploy-prod`, trois règles précisées. Contrôlé par le
  fil principal : isolation 62 s, 27 `ok`, sortie 0 ; `check-workflow-timeouts`, `check-release-gates`,
  `check-claude-rules` à 0. Piège noté par l'agent : `mcp-client-register.test.sh` échoue (statut 130) lancé avec `&`
  dans un shell non interactif (SIGINT ignoré) ; en avant-plan il passe. Proposé, non écrit : une garde « chaque
  `tools/tests/*.test.sh` est lancé par un job de `pipeline.yml` ». Relecture à faire : `/code-review medium diff
  7f73c541...HEAD`.
- **Relecture de la série 26 faite** (`/code-review medium diff 7f73c541...HEAD`, HEAD relu `df8c75da`) : **critère
  d'arrêt atteint**. Un « important » : `tools-audit-test` n'est pas un check requis de `develop`, donc une PR vers
  `develop` pourrait fusionner avec l'audit rouge. C'est le point déjà tranché : action à confirmer par l'utilisateur
  **avant L3** (ajouter `tools-audit-test` à `DEVELOP_REQUIRED_CHECKS` de `tools/github-settings.sh`, puis relancer le
  script). La mère n'est pas protégée, donc la fusion vers la mère n'est pas bloquée. Nits écrits, non corrigés :
  - pas de garde « chaque suite est lancée par un job », ni « chaque job des `needs` de release est requis sur `develop` » ;
  - pas de garde « l'audit n'appelle pas git » à la place du rejeu ;
  - « ~7 min » et le nom du job répétés en cinq endroits.
  « ~3 min » sera confronté à la mesure de la Pipeline de la PR. « Plus de 500 cas » est vérifié (542 `ok`).
  Prochaine action : push, Pipeline `success`, PR `clean`, durées des deux jobs, fusion vers la mère.
- **EN PAUSE (2026-12-01, `PAUSE #653`, deuxième pause) : avis critique externe sur `cross-spawn`.** Tête `f42d1705`
  poussée, corps de la PR #787 mis à jour (option C). Pipeline **46623858432** : `failure` sur **`test-frontend` seul**,
  à l'étape `npm audit --audit-level=high`. Les 11 autres jobs exécutés sont verts. **`tools-tests` 2 min 42 s** (le
  commentaire « habituel ~3 min » tient) et **`tools-audit-test` 5 min 30 s** (« ~7 min » gardé : mesures précédentes de
  5 min 53 s à 7 min 14 s ; 15 min ≈ 2 à 3 fois).
  - **Cause** : GHSA-ghv9-86vm-4v8m, `cross-spawn` >= 7.0.0 < 7.1.0, critique (injection de commande sous Windows avec
    un fichier batch), **publié le 2026-12-01 à 02:58Z**. La Pipeline précédente avait `test-frontend` vert à 02:15Z.
    Rien dans le diff de la branche n'y touche (ni `package.json` ni lockfile).
  - **Portée** : `cross-spawn` 7.0.6 (dépendance de dev, via `eslint` et `foreground-child`, plage `^7.0.6`) sur
    `develop`, `main`, la mère et la branche. **Toutes les branches sont rouges** à leur prochaine Pipeline, et
    `test-frontend` est un check requis de `develop`.
  - **Correctif disponible** : 7.1.0, dans la plage `^7.0.6`. C'est un bump du lockfile seul (`npm update cross-spawn`
    dans le conteneur `frontend`), sans changer `package.json`. La règle de `frontend.md` (#328) dit de prendre le
    correctif : jamais `--omit=dev`, jamais d'exception d'audit silencieuse.
  - **Arbitrage attendu (où poser le correctif)** :
    - (a) dans T14 (lockfile seul, une micro-série), Pipeline, puis fusion vers la mère ; `develop` reste rouge
      jusqu'à son propre correctif ;
    - (b) `fix/*` depuis `develop` (PR vers `develop`, interdite dans cette session), puis report vers la mère et
      vers T14 ;
    - (c) les deux : même ligne de lockfile, pas de conflit attendu ;
    - (d) attendre une PR Dependabot de sécurité (aucune ouverte à 10:20Z).
  - **Rien d'autre ne bloque la fusion** : PR `mergeable: true` (`unstable` à cause du seul `test-frontend`), relectures closes, option C appliquée. Les actions sur le
    ruleset de `develop` (ajouter `tools-audit-test`) restent à confirmer avant L3.
- **Prochaine action (avant la série 26, pour mémoire)** : étape 05, série 26 (agent sonnet/high) — job `tools-audit-test` (lance
  `tools/tests/audit-prod.test.sh` une fois, `timeout-minutes: 15`, commentaire « habituel ~7 min »), les deux
  lancements de l'audit retirés de `tools-tests`, exclusion nommée et commentée de l'audit dans
  `git-config-isolation.test.sh`, `tools-audit-test` ajouté aux deux `needs` qui citent `tools-tests` (l. 535 et 1069),
  commentaire « habituel » de `tools-tests` corrigé, phrases de `release.md` et `flux-git-et-release.md` sur « tous les
  `*.test.sh` dans `tools-tests` » précisées. Puis relecture `/code-review medium diff 7f73c541...HEAD`, corps de la
  PR #787, push, Pipeline `success` et PR `clean`, fusion vers la mère, branche supprimée, #653 fermée (L3 à L10
  restent), `gh run watch` sur la mère, suivi portfolio. **S'arrêter avant L3.**
- **Reprise après la deuxième pause (2026-12-01)** : tête `f361b9da`, locale = distante, arbre propre. Pipeline
  46625209859 sur `f361b9da` : `failure` sur `test-frontend` seul (même cause `cross-spawn`). Arbitrage tranché
  (option c, voir « Décisions de l'utilisateur ») et micro-série 27 en cours :
  - **27a faite** (`65b17e08`, agent sonnet/high, contrôlée par le fil principal) : `cross-spawn` 7.0.6 → **7.1.2**
    (et non 7.1.0) dans `frontend/package-lock.json` seul (+4/−3, l'entrée `node_modules/cross-spawn` seule,
    `package.json` inchangé). C'est ce que résout `npm update cross-spawn` (npm 11.19.0) : 7.1.0, 7.1.1 et 7.1.2 sont
    publiées les 28 et 29/11 ; 7.1.1 durcit le même chemin Windows, 7.1.2 corrige une régression de 7.1.1. Écart
    accepté par le fil principal (aucune règle de quarantaine dans le dépôt), à rapporter. `npm audit --audit-level=high`
    sortie 1 avant (cross-spawn critique seul au-dessus du seuil), 0 après ; `front-test` 3000 tests, `front-lint`,
    `front-build` verts. 14 avis `moderate` restent sous le seuil (minimatch, glob, js-beautify, editorconfig : correctifs
    par montées majeures), non touchés ;
  - **27b** (agent sonnet/high, après 27a) : `tools-audit-test` ajouté à `DEVELOP_REQUIRED_CHECKS` de
    `tools/github-settings.sh` ; **le script n'est pas exécuté**, aucun ruleset modifié ; commit seul ;
  - **27b faite** (`1e2dd021`, agent sonnet/high, contrôlée) : `tools-audit-test` en fin de `DEVELOP_REQUIRED_CHECKS`,
    une ligne ; `check-release-gates.sh` et son test verts (le garde attrape une faute de frappe dans le nom, pas l'oubli
    d'un job de `needs` côté `develop`) ; script non exécuté.
  - **Série 27 relue** (`/code-review medium diff f361b9da...HEAD`, tête `1e2dd021`) : **un important** — rien près du
    tableau ne dit qu'appliquer le script avant que le job soit dans la Pipeline de `develop` bloque toute PR coupée
    d'avant (la note `tasks/` sera archivée) ; un nit (7.1.2 plutôt que 7.1.0, à dire dans le corps de PR) ; un
    préexistant (l'en-tête l. 17 dit « checks requis = la phase 1 », faux : des jobs de phase 1 ne sont pas requis),
    écrits non corrigés. Pas de harnais de test pour `github-settings.sh` : correctif = commentaire. **Série 28** (agent
    sonnet/high) : ce commentaire ; puis relecture `/code-review medium diff 1e2dd021...HEAD`.
  - Branche **`fix/cross-spawn-7-1-2`** préparée dans le worktree `../cp-ghostotof-fix-cross-spawn` (depuis
    `origin/develop` `d9528f28`, amont retiré, cherry-pick de `65b17e08`, même ligne) ; `npm audit --audit-level=high`
    (`node:26.8.1-alpine3.24`) : sortie 1 sur `develop`, 0 sur la branche. Pas d'issue (convention des correctifs de
    dépendances : #780, #768, #741 sans issue). Non poussée : après la Pipeline verte de T14.
  - **Série 28 faite** (`b66c54c9`, agent sonnet/high, contrôlée) : commentaire de 7 lignes au-dessus de
    `DEVELOP_REQUIRED_CHECKS` (un check ne s'applique qu'une fois son job dans le `pipeline.yml` de `develop`).
  - **Série 28 relue** (`/code-review medium diff 1e2dd021...HEAD`, tête `b66c54c9`) : un « important » qui conteste
    la décision de l'utilisateur (le nom dans le tableau dès T14 : toute relance du script avant L3 l'applique trop
    tôt ; correctifs proposés : retirer le nom jusqu'à L3, ou une garde dans le script qui refuse un nom absent du
    `pipeline.yml` de `origin/develop`, sans harnais de test existant) : **rendu en question à l'utilisateur, non
    bloquant pour la fusion vers la mère** (aucun réglage GitHub n'y change). Nits et préexistant écrits dans
    « Constats écrits non corrigés ». Critère d'arrêt atteint pour le code.
  - **Push fait** (`296d530b`) : Pipeline 46643435139 `success` à la deuxième tentative. La première a vu
    `lsp-check-backend` rouge en 25 s : le binaire Symfony Language Tools 0.23.0 n'a pas pu être téléchargé
    depuis GitHub Releases (`curl: (22)`, HTTP 618), « ce n'est pas un diagnostic du code » ; relancé par
    `gh run rerun --failed`, vert en 28 s. Durées : `test-frontend` 2 min 58 s, `tools-tests` 3 min 22 s,
    `tools-audit-test` 6 min 54 s, `test-backend` 4 min 48 s. PR #787 `clean`.
  - **Dernier état de la partie 1** (ce commit, la note seule) : après sa Pipeline `success`, corps de #787 mis à
    jour, fusion vers la mère par commit de merge, branche supprimée, #653 fermée à la main (L3 à L10 restent),
    `gh run watch` sur la mère. À la reprise, vérifier ces états sur GitHub (`gh pr view 787`,
    `gh issue view 653`) avant L3, qui demande l'accord de l'utilisateur ;
  - puis `fix/*` depuis `origin/develop` dans un worktree séparé (même ligne de lockfile), PR vers `develop`, fusion
    quand tout est vert, issue fermée à la main. **S'arrêter avant L3.**
  - **Ordre d'application de `github-settings.sh` (à confirmer par la mesure)** : la Pipeline n'écoute que `push`
    (`pipeline.yml` l. 12-26) ; une PR affiche les checks du run de sa branche source. Une branche coupée d'un
    `develop` sans le job `tools-audit-test` ne le rapportera jamais : l'appliquer avant que la mère arrive dans
    `develop` bloquerait la PR `fix/*` et les PR Dependabot ouvertes vers `develop` (#771, #773, #778).

## Pause pour redémarrage (2026-11-30)

Mise en pause propre à la demande du coordinateur (redémarrage de la machine). Rien de ce qui suit ne dépend du
scratchpad de la session, perdu au redémarrage : le brouillon du corps de PR est recopié en annexe, en fin de note.

- **Étape** : 05 close (Tasks 1 à 6B, quatre relectures complètes, audit de sécurité) ; boucle relecture → corrections
  en cours : séries 12 à 21 faites, **la série 21 n'est pas relue**. Étapes suivantes (PR, fusion vers la mère) non
  commencées.
- **Tête de code** : `19b4fd2f` (série 21) ; seul le commit de cette note vient par-dessus. Branche
  `feature/spec-0007-t14-livrer-phase-2` **jamais poussée**, **aucune PR ouverte**. Mère :
  `feature/379-mcp-paliers` (Pipeline 46357570863 verte sur `08589274`, point de départ de la branche).
- **Point fixe de relecture** : `d0c19ac5` (série 20). Rien n'a touché `backend/` ni `frontend/` depuis `4cee92ad` :
  la preuve back (6909 tests, `back-quality` exit 0) et front (194 fichiers, 3000 tests, lint, build) de la série 16
  vaut encore pour la tête.
- **Prochaine action exacte**, dans l'ordre :
  1. Après le redémarrage : `make up` (Docker Desktop, contexte `desktop-linux`), `git status` vide, `git log -1` sur le
     commit de cette note.
  2. Relire la série 21 : `/code-review medium diff d0c19ac5...HEAD` (le diff contient aussi cette note, sans code).
  3. Trier : un constat critique, haut ou moyen → série de corrections 22, rouge d'abord, puis relecture de son seul
     diff ; sinon, consigner les constats restants ici et passer à la PR.
  4. `git push -u origin feature/spec-0007-t14-livrer-phase-2`, puis `gh pr create --base feature/379-mcp-paliers`
     avec le corps de l'annexe (preuves à remettre à jour : nombre d'`ok` de l'audit, tête).
  5. Attendre la Pipeline (`gh run list --workflow Pipeline` filtré sur le SHA de tête) : `success`, puis
     `mergeable_state` `clean` ; surveiller la durée de `tools-tests` (question 13 ci-dessous).
  6. Fusionner : `gh api -X PUT repos/{owner}/{repo}/pulls/<n>/merge -f merge_method=merge -f sha=<tête>` ;
     `git push origin --delete feature/spec-0007-t14-livrer-phase-2` ; fermer #653 à la main (`Closes` ne ferme rien
     vers la mère) avec un commentaire : partie 1 fusionnée, L3 à L10 restent, conflit L2/L9 (question 1) ;
     `gh run watch` sur la Pipeline de la mère ; suivi portfolio.
  7. **S'arrêter avant L3** : rien vers `develop`, aucune release, rien vers la préprod ni la prod sans accord explicite
     de l'utilisateur.
- **Constats écrits non corrigés** (détail dans les entrées des séries et dans « Constats écrits non corrigés ») :
  sécurité A1, A3, A8 à A15 ; relecture 17 #3 (sous `pipefail`, affichage seul) ; relecture 13 #5 (préfixe du titre) ;
  Standards B non corrigés de la relecture complète ; S8-3 à S8-6, S8-8, S8-9 et nits de la série 8 ; C7 à C9 ; limites de la série
  2 ; puce `backend-config` de `deploiement.md`. Limites acceptées et écrites dans `outillage-smoke.md` : clé JSON en
  double (jq juge la dernière), messages de curl sur stderr non nettoyés, lettre accentuée imprimée en autant de `?`
  que d'octets. Aucun constat nouveau depuis la série 21.
- **Questions ouvertes pour l'utilisateur** :
  1. Conflit L2/L9 : le plan (`tasks/plan-t14-livrer-phase-2.md`, L2) ne ferme #653 qu'après L9 ; le brief dit de la
     fermer à la main après la fusion vers la mère. Le brief est suivi, avec un commentaire qui dit ce qui reste.
  2. Signaux de `mcp-client-register.sh` : questions de H1 (série 8), SIGPIPE ignoré (`793e9b0a`, hors brief,
     séparable), ticket `CDPATH` à proposer.
  3. Cursor n'a pas de bloc `byClient` (seulement claude-code, claude-apps, chatgpt, phpstorm) : décision par défaut
     gardée.
  4. Garde « Job actif » plutôt que « Job existant » ; statut publié/brouillon au backoffice (limites de la série 2).
  5. Guides claude-apps et chatgpt écrits sans essai réel (le bloc ChatGPT dit le palier de confiance « pas encore »
     ouvert, non vérifié) : à confirmer face aux vrais clients en L8.
  6. A1 : durée de rétention du journal d'audit, non chiffrée (rotation de l'hébergeur non mesurée).
  7. Amendement de l'ADR 0006 D3 (URL de découverte) : attend L9.
  8. `pdftotext` et une ligne d'audit par appel de l'outil nominatif, sans quota par connexion : hors périmètre de T14,
     reste ouvert (`tasks/todo.md`).
  9. Contraste et lecteur d'écran de « Brancher votre assistant » : à vérifier dans un vrai navigateur (jsdom et axe ne
     les voient pas).
  10. Registre §8 (série 13) et §6 bis (série 15) : questions consignées en fin de « Où en est la tâche ».
  11. Relecture 13 #8, antérieur : PhpStorm passe par Claude Code en terminal.
  12. Titre EN réel « Set up your client » (écart justifié, série 13).
  13. `tools-tests` : `tools/tests/audit-prod.test.sh` y est lancé deux fois (l. 431 et 452 de `pipeline.yml`, ligne en
      double antérieure à T14) et le commentaire « habituel ~20 s » est périmé ; le job a pris 3 min 24 s sur la mère
      (run 46357570863), le test d'audit seul prend 3 à 4 min en local et a gagné des cas : mesurer sur la première
      Pipeline de la PR (plafond 10 min). **Mesuré le 2026-12-01, bloquant** : le job atteint le plafond (Pipeline
      46555290528) ; options A à E dans « Mesure de `tools-tests` » en tête de note. **Tranchée le 2026-12-01 :
      option C** (job parallèle dédié, l'audit lancé une seule fois, plafond 15 min ; voir « Décisions »).
  14. Index de `.claude/CLAUDE.md` (ligne `outillage-smoke.md`) non mis à jour, laissé à l'auteur ; `mcp.md` et
      `mcp-oauth.md` à ~90 % du plafond.
  15. I3 : ticket de migration d'ingress-nginx (plus maintenu) à proposer à la clôture.
  16. Décisions attendues pour la partie 2 (ChatGPT `private_key_jwt`, branche `openai/`, document CIMD de claude.ai) :
      « Ce qui conditionne le plan ».
  17. Traps TERM et HUP autour de la copie de `mcp-client-register.sh` (série 24) : sans effet sur l'issue d'un signal
      au groupe (mesuré par la série 25), leur seul effet est de retarder un TERM visant le seul script jusqu'à la fin
      de la copie (≤ 5 s). Gardés par défaut et documentés ; les retirer ou non est à trancher.

## Où en est la tâche

- **État au 2026-11-30, EN PAUSE pour redémarrage de la machine** : étape **05 close, Tasks 1 à 6B, quatre relectures complètes, audit de sécurité et séries de corrections 12 à 21 faites ; série 21 non relue** ; prochaine : relecture de la série 21, puis PR vers la mère et fusion (voir « Pause pour redémarrage » juste dessous). Historique : étape **04 close** — plan `tasks/plan-t14-livrer-phase-2.md` commité (`6b0da56a`, 8 tâches de partie 1 : 1, 2, 3, 4A, 4B, 5, 6A, 6B ; partie 2 : étapes L1 à L10, préprod). Contrôlé par le fil principal (aucun marqueur, arbre propre). Étape **05** : un agent par tâche (sonnet/high), l'un après l'autre. Prochaine action : voir la dernière série
  ci-dessous.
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
  interdits, garde C3 — devenue `RouteRawPathParityTest` —, 4 mutations vues rouges), `1e0fab9e` (documents périmés,
  règle C1, note C2). Relue (`diff c99191fe...0e176b5a`) : constats importants et moyens corrigés par la série 2.
- **Série de corrections 2, faite** (point fixe `0e176b5a`, contrôlée par le fil principal : 83 tests verts, `run-job`,
  `audit-prod`, `smoke-http` verts) : `c233b8bd` (`PreprodBasicAuthScopeTest` fermé par objet, annotation et patch, 11
  mutations rouges), `5f03de73` (`RouteRawPathParityTest` : liste fermée d'exigences, simulation `..`/`.`/`%2F` sur toutes
  les routes ; deux commits d'agent réunis en local), `753fa972` (audit : quoted-string RFC 9110, 5 voisins, `Allow` en
  liste, 308 sur les trois chemins, marqueur `Access-Control-Expose-Headers: Mcp-Session-Id` sur le 406, préprod sans Basic
  Auth en échec), `7090af2c` (Job sous `set -eu`, CR/BOM/blancs neutralisés, fichier absent → arrêt ; README : garde
  « Job actif », note Xdebug exacte — cookie seul —, C1 sans état de brouillon, commande `jq` de l'opérateur).
  Relue (`diff 0e176b5a...7090af2c`, `/code-review medium` + auditeur sécurité : 0 critique, 0 haut, 1 moyen R1) :
  corrigée par la série 3.
- **Série de corrections 3, faite** (point fixe `5cddbd15`, contrôlée par le fil principal : 60 tests verts sur les trois
  gardes, `run-job`, `audit-prod`, `smoke-http` verts) : `f3b44b2b` (`PreprodBasicAuthEscapes` source unique des chemins
  hors Basic Auth, sondes `%2e%2e` et segments littéraux, produit complet ou paires, contexte du routeur de préprod ;
  `PreprodBasicAuthScopeTest` : `List`, classe, hôte, `defaultBackend`, RFC 6902), `bb891c7f` (audit : sondes
  `--path-as-is` du segment point, domaine en minuscules sans point final, marqueur en jeton entier, cas comparatif des
  échecs), `6e92e872` (Job : aucune URI, `client-id`/`name` vides → arrêt ; README : `jq` avec jokers, `defaultBackend`,
  colonnes et les 8 lignes attendues exactes ; garde « Job actif » : NotFound seul, sous-shell `umask`, `trap`, course
  entre opérateurs en limite acceptée ; premier agent arrêté par saturation, procédure `create-user` restaurée).
  Relue (`diff 5cddbd15...6e92e872`) : 1 important (repli de la simulation à ≥ 4 variables), 1 moyen F1 (variables
  optionnelles jamais omises), faibles et nits ; corrigée par la série 4.
- **Série de corrections 4, faite** (point fixe `271c2fc6`, contrôlée par le fil principal) : `89ef07b8` (simulation
  dirigée par les chemins hors Basic Auth, sans repli silencieux, borne `MAX_TEMPLATE_SEGMENTS = 6` qui fait échouer,
  nom de route vérifié pour les cinq chemins Symfony), `bd7ef1ab` (`kind` exact prouvé, JSON Patch : index `01`
  refusé, liste seulement sous `rules`/`tls`/`hosts`/`paths`), `5e700577` (audit : domaine non hôte refusé en 2,
  marqueur lu d'un seul `awk`, 8 sondes à segment point dont `token`, `revoke`, `.well-known`), `d71322de`
  (`tools/mcp-client-register.sh` + test branché dans `tools-tests` : sûr sous zsh, Job arrêté avant la ConfigMap sur
  Ctrl-C, image vide refusée ; Job : `client-id`/`name` multiligne refusé), `99434b0b` (README : fence orpheline,
  `jq` sur règle sans `http` et annotations nginx hors `auth-*`, références à `PreprodBasicAuthEscapes`).
  Notés sans correction : `has_allow_method` garde un `grep -q` en fin de pipe ; SIGTERM du script sans cas propre ;
  annotations d'un autre contrôleur que ingress-nginx non listées. Question : la borne de 6 segments variables.
  Relue (`diff 271c2fc6...99434b0b`) : `/code-review` 4 importants (pod du Job survivant au Ctrl-C faute de
  `--cascade=foreground` ; segment « . » seul plus jamais engendré, régression mesurée contre l'ancienne simulation ;
  README préprod puis prod sans garde ; `has_allow_method` sous pipefail) et 4 nits ; audit S4-1 moyen (= « . »),
  S4-2 faible (`..` intercalé après un segment statique du milieu, défaut antérieur), S4-3 info (`//`), S4-4..S4-6
  faibles (cascade, ConfigMap orpheline si signal pendant `create`, `cp` sans `--` et liens symboliques suivis),
  S4-7 info (`--context`), S4-9 info (Unicode invisible dans `client-id`/`name`, validation de la commande PHP),
  S4-10 faible (sondes « . », `//`, `/healthz`, `oauth-authorization-server`), S4-12/S4-13 info.
- **Série de corrections 5, faite** (point fixe `cc1a714a`, contrôlée par le fil principal : 86 tests verts,
  `mcp-client-register`, `run-job` verts) : `0bbee285` (E1, opus : recherche exhaustive bornée sur le chemin décodé,
  graphies uniformes, 8 régressions rouges puis vertes, toutes les méthodes de la route), `e14226ee` (E2 : fonctions
  d'en-têtes en un seul `awk`, 4 sondes `/api/./mcp`, `/api//mcp`, `../../healthz`, `../../.well-known/oauth-authorization-server`),
  `bbe6f52f` (E3 : `--cascade=foreground` au Ctrl-C, `cm=1` avant `create`, fichiers ordinaires ≤ 4 Kio, contexte
  affiché et retapé sur stdin ; README : préprod et prod en deux blocs séparés, `umask` retiré, préfixe et ConfigMap
  du contrôleur), `756edfcf` (rejeu JSON Patch sans liste devinée). S4-9 levé sans modification (Value Objects).
  Relue (`diff cc1a714a...756edfcf`) : `/code-review` 3 importants (contexte confirmé non épinglé ; `cm=1` supprime
  la ConfigMap d'un autre sur AlreadyExists ; arrêt du Job > 90 s puis ConfigMap supprimée, Ctrl-C muet) et 6 nits ;
  audit 0 critique/haut/moyen, 7 faibles (S5-1 `.`/`..`/vide dans le répertoire statique non simulé ; S5-2 200 admis
  à tort sur `oauth-authorization-server` ; S5-3 autre route, autre méthode, même chemin ; S5-4 = contexte ; S5-5
  TOCTOU démontré ; S5-6 = AlreadyExists ; S5-7 `trap ''` hérité, pas de `--request-timeout`) et 9 infos.
- **Série de corrections 6, faite** (point fixe `756edfcf`, contrôlée par le fil principal) : `e64219ba` + `20559abd`
  (F1 : `kc()` et shim `kubectl` en tête du `PATH` de `run-job.sh`, confirmation `contexte/namespace`, `AlreadyExists`
  → `cm=0`, `cm=0` si l'arrêt du Job échoue sur signal, `--request-timeout`, copie `cp -P` avant l'invite, `started=0`
  après `run-job` ; README sans commentaire dans les blocs), `6e4f2613` + `73d5a301` (F2 : échec fermé sur `.`, `..`,
  `//`, `%` ; sept méthodes ; vecteur `index.php` ; `$statics`/`$directorySegments` retirés de l'alphabet ; liste ou
  table décidée par le nom du champ), `a8f74b20` (F3 : 200 admis seulement sur `/healthz` à sa signature exacte).
  Relue (`diff 756edfcf...a8f74b20`) : audit S6-A **moyen** (le vrai kubectl 1.35 écrit « already exists », pas
  `AlreadyExists` : S5-6 toujours ouvert, faux kubectl du test menteur), S6-B (échec d'arrêt dans `run-job.sh` →
  ConfigMap supprimée), S6-C (`RUN_JOB_KUBECTL`/`WAIT_ROLLOUT_KUBECTL` exportés ou `TMPDIR` à `:` contournent le shim),
  S6-D (fonction `kubectl` exportée → boucle), S6-E (route large non signalée sans `$directorySegments`), infos S6-F..N ;
  `/code-review` 2 importants (le test ne prouve plus que la route attendue sert son chemin ; = S6-C) et 7 mineurs.
- **Série de corrections 7, faite** (point fixe `a8f74b20`, tête `ce6da77c`, contrôlée par le fil principal) :
  G1 (opus) `272ffda2`..`224a56a0` (S6-A : field-manager aléatoire + uid, `release_configmap()` ne supprime que la
  nôtre, faux kubectl au message réel ; S6-B : relecture du Job après échec de `run-job.sh`, `run-job.sh` inchangé car
  la Pipeline (sonde hba) et `smoke-messenger-probe.sh` testent `rc -eq 1` ; S6-C : `env -u WAIT_ROLLOUT_SLEEP -u
  WAIT_ROLLOUT_CLOCK`, `RUN_JOB_KUBECTL`/`WAIT_ROLLOUT_KUBECTL`/`RUN_JOB_WAIT` forcés, `$dir` à `:` refusé ; S6-D :
  `type -P` absolu ≠ shim ; S6-I : `timeout 5 dd bs=4097 count=1 iflag=nofollow,fullblock` ; S6-M « environ 100 s » ;
  README même contexte `cp-ghostotof/preprod|prod`), G2 (opus) `f579c9ff`..`fa9fe47f` (route attendue servie pour ses
  méthodes, alphabet des routes larges complété, méthodes déclarées jouées, racine et barre finale simulées,
  `array_is_list` sous `LIST_FIELDS`, fixture `{"0": a}` à la main ; `make back-test` 6905 verts, `back-quality` vert),
  G3 (sonnet) `ce6da77c` (`probe_headers_body` : `head -c 65536`, NUL → `\001`, `\036` dans les en-têtes → `illisible`,
  CR des seuls en-têtes, garde `x`, signature `ok`/`ok\n` seulement).
- **Relecture de la série 7 (`diff a8f74b20...ce6da77c`)** :
  - `/code-review medium` **fait** : 1 important — après un échec de `run-job.sh`, `started=0` est posé AVANT la
    relecture du Job alors que `cm=1` : un Ctrl-C pendant la relecture (≤ 20 s) saute l'arrêt du Job et supprime la
    ConfigMap (garder `started=1` ou `cm=0` jusqu'à la décision) ; nits : `BASH_ENV` et fonctions exportées (`jq`, `dd`…)
    passent encore (`env -u BASH_ENV`, réduire la promesse à kubectl dans l'en-tête et le README) ; propriété par
    managedFields en `-o jsonpath` non vérifiée sur kubectl 1.35 (`-o json` + jq) ; contexte non cité dans la commande
    manuelle affichée (helper `quote`) ; `local -x` exporte toutes les variables de la sonde (`audit-prod.sh:447`) ;
    découpe sur CRLFCRLF seul, un LF nu donne `has_body=0` (`:452`) ; `pathsRefusedToTheirRoute` laisse passer une autre
    exception de `match()` sans message (`RouteRawPathParityTest.php:652`) ; pre_existing : réponse 1xx/103 ou 200 de
    proxy lue comme finale (`:453`).
  - Audit sécurité (opus) **fait** (relancé après le reboot) : 0 critique, 0 haut, 0 moyen. L'important ci-dessus
    classé faible (pire effet : ConfigMap supprimée sous un Job actif, FailedMount, message « issue incertaine » absent).
    Infos : S7-1 `$dir` relatif admis (`TMPDIR` relatif ; seul `:` refusé) ; S7-2 `[ "$real_kubectl" != "$dir/bin/kubectl" ]`
    contrôle mort (avant le `mkdir`) ; S7-3 `timeout 5 dd` sans `--foreground` : Ctrl-C ignoré jusqu'à 15 s ; S7-4 (faible,
    confiance basse) Ctrl-C pendant le `create` traité par l'API après la relecture → ConfigMap restée sans message ;
    S7-5 README « rien d'exporté ne le détourne » faux (`BASH_FUNC_type%%` détourne `type -P`, vérifié) ; S7-6 SIGTERM au
    seul PID différé jusqu'à la fin de `run-job.sh` (README « d'abord » faux) ; S7-7 `PreprodBasicAuthScopeTest` : pas
    non numérique sous une séquence hors `LIST_FIELDS` rejoué comme une clé (kustomize échoue). RAS sur
    `RouteRawPathParityTest` et `probe_headers_body`.
  - Petit ajout noté : une ligne sur le protocole de `probe_headers_body` (garde `x`, code `illisible`) dans
    `.claude/rules/outillage-smoke.md`.
  - Laissés écrits (G1/G2/G3) : course relecture→suppression par nom (pas de précondition d'uid au `delete`) ; nom du
    fournisseur `numericOrDashStepsUnderAnEmptyNonListField` ; `RedirectableUrlMatcher` non simulé ; corps lent < 64 Kio
    retarde la sonde de 15 s au plus ; un 404 avec U+001E dans un en-tête échoue (échec fermé voulu).
  **Relecture de la série 7 close** (point fixe de la suivante : `ce6da77c`).
- **Série de corrections 8, close** : H1 **fait** (`c8e90376`..`c25c63d9`, 8 commits, 74 `ok`, `run-job.test.sh`
  vert, vérifié par le fil principal). Questions ouvertes de H1 (comportement gardé) : SIGTERM au seul PID pendant
  `run-job.sh` supprime un Job réussi et dit « incertaine » (`on_signal` doit-il relire le Job ?) ; la piste (a) peut
  supprimer un Job terminé et ajouter ~100 s au signal ; fonctions exportées sous un nom de commande non corrigées
  (`declare -Fx` conseillé). H2 **fait** (`408d79e4` `local -x` réduit à `LC_ALL` + faux awk témoin, `65b9804e` protocole
  de `probe_headers_body` dans `outillage-smoke.md`, `376366b5` S7-7 : garde « tient une liste » en add et replace ;
  `make back-test` et `back-quality` verts selon H2, tests shell revérifiés par le fil principal). Laissé : SC2034
  préexistant sur `CURL_OPTS_ANONYMOUS` dans `pb_run`. **Série 8 relue** (`/code-review medium diff
  ce6da77c...HEAD` + auditeur opus) : 0 critique, 0 haut. Corrigés en série 9 : S8-2 (SIGHUP pendant `run-job.sh` :
  `cleanup` supprimait la ConfigMap sans arrêter le Job, prouvé), S8-1 (Ctrl-C pendant le nettoyage), S8-7 (`CDPATH`
  exporté fausse `ROOT`), faux awk de `audit-prod.test.sh` qui retire la première entrée du PATH, limite `annotations:
  []` de la garde PHP à écrire. Laissés écrits : S8-3 (Ctrl-C entre `cm=0` et `started=0`), S8-4 (message préventif à
  tort entre `cm=1` et le `create`), S8-5 (caractères de contrôle dans le nom de contexte), S8-6 (rc -2/-15 pendant la
  copie), S8-8 (`delete job` peut viser le Job d'un autre opérateur, cf. C8), S8-9 (écart Symfony Yaml / yaml.v3) ;
  nits `timeout` sans `-k` et `$NS` non quoté (validé `preprod|prod`). Détail d'origine : H1 (opus, cran gardé de G1) `tools/mcp-client-register.sh`, son test,
  `k8s/README.md` : l'important (`started`/`cm` après échec de `run-job.sh`), S7-1, S7-2, S7-3, S7-4 (message si
  interrompu), S7-5 + `env -u BASH_ENV` et promesse réduite à kubectl, S7-6 (README : SIGTERM au groupe), contexte cité
  dans `manual_delete`. H2 (sonnet) `tools/audit-prod.sh` (`local -x` réduit à `LC_ALL`), son test,
  `.claude/rules/outillage-smoke.md` (protocole de `probe_headers_body`), `PreprodBasicAuthScopeTest` (S7-7).
  Laissés écrits : managedFields en `-o jsonpath` non vérifié sur kubectl 1.35 (échec fermé : ConfigMap laissée) ;
  découpe CRLFCRLF seule (échec fermé) ; exception de `match()` sans message (échec fermé) ; 1xx/103 préexistant.
- **Série de corrections 9, lancée** : I1 (opus, cran de H1) `tools/mcp-client-register.sh`, son test, `k8s/README.md`
  §signaux : trap HUP (129), `cleanup` ne libère pas la ConfigMap tant que `started≠0` (message `$manual_delete`),
  `started=0` après un arrêt réussi, `trap '' INT TERM HUP` en tête de `cleanup`, `CDPATH=` pour `ROOT`, gestionnaires
  robustes à un stderr en échec, en-tête et README corrigés (statut 129, la coupure du terminal n'est plus « laissée »).
  I2 (fil principal) : faux awk par chemin absolu, commentaire `annotations: []` dans `PreprodBasicAuthScopeTest`.
  **Série 9 écrite** : I1 `8b8a5d6a` (SIGHUP), `ec1b330f` (Ctrl-C pendant le nettoyage), `cd4f84f7` (CDPATH),
  `a8f47691` (stderr en échec), `793e9b0a` (SIGPIPE ignoré par `on_signal`, hors brief, séparable), `39745044` (docs) ;
  I2 `93db224a` (faux awk par `PB_REAL_AWK`, SC2034 de `pb_run` neutralisé avec sa raison : le job shellcheck de la
  Pipeline l'aurait refusé, limite `annotations: []`). Vérifié : `mcp-client-register.test.sh`, `run-job.test.sh`,
  `audit-prod.test.sh` verts, `PreprodBasicAuthScopeTest` vert, shellcheck complet de la Pipeline rc 0.
  **Série 9 relue** (`/code-review medium diff dcc776ff...HEAD`) : 6 constats, tous corrigés en série 10.
- **Série de corrections 10, écrite** (fil principal) : mesuré hors ligne sur kubectl 1.35 (faux serveur sur
  127.0.0.1), Go garde INT et HUP ignorés, pas TERM (rc 143 aussitôt), et meurt de SIGPIPE ignoré (rc 141).
  `b3afe330` : stdout du `delete job` d'`on_signal` et du `delete configmap` de `release_configmap` vers
  `/dev/null` ; suppression en échec dite avec `$manual_delete` (plus de `|| true` muet) ; `ROOT` par `cd -P` ;
  test : `troot` dès la création de TMP (l'ancien test échouait sous un TMPDIR lié, 6 cas, mesuré), faux kubectl
  `FAKE_GO` (python3 rétablit TERM et SIGPIPE), HUP et TERM au nettoyage, lien symbolique, `-p -o` ; en-tête et
  README (TERM, borne « 20 s par requête, une découverte en ajoute »). `a56ab045` : commentaire de la clé entière
  dans `PreprodBasicAuthScopeTest`. Rouges avant correction (3 cas), verts après ; `run-job.test.sh`, shellcheck
  complet, `PreprodBasicAuthScopeTest` verts.
  **Série 10 relue** (`/code-review medium diff 1ab76061...HEAD`) : 6 constats (1 important, stderr de kubectl dans
  le tube cassé ; 1 préexistant, lien vers le script lui-même ; 4 nits), tous corrigés en série 11.
- **Série de corrections 11, écrite** (fil principal, `cd4da6e9`) : stderr des `delete` d'arrêt et de libération
  relu par `$(… 2>&1 > /dev/null)`, puis relayé par bash ; `trap '' INT TERM HUP PIPE` au nettoyage ; `ROOT` par
  `readlink -f` du script, en échec fermé ; en-tête (INT et HUP vont au bout, pas TERM). Tests : `go_warn`
  (`FAKE_GO_WARN`), `signal_run -r`, second TERM pendant l'arrêt du Job, statut 0 après un signal au nettoyage,
  erreur de kubectl relayée, lien vers le script. Rouges avant correction (2 cas), verts après (104 `ok`, aussi
  sous un TMPDIR lié) ; `run-job.test.sh`, shellcheck complet, `back-style-fix` verts.
- **Task 4A, faite** (`45a7719b`, agent sonnet) : bloc `connection` de `ConnectAssistantContent` (FR/EN),
  `neverServed` et `privacy.text` réécrits, 8 tests (rouges puis verts), fixture `usePortfolioContent.spec.ts`
  complétée ; `make front-test`, `front-lint`, `front-build` verts, miroir backend vert.
  **Série 11 relue** (`/code-review medium`) : 6 constats (1 important, course dans le test : le signal pouvait
  tomber avant que python3 ait rétabli TERM ; 4 nits de commentaires ; 1 préexistant noté sans correction : hors
  des gestionnaires, un tube cassé tue bash à son prochain message, nettoyage en échec fermé, l. 409 et 473).
- **Task 4B, faite** (`0e76c124`, agent sonnet) : section « connexion MCP » de `ConnectAssistantPage.vue`
  (`aria-labelledby`, un `h3` par guide, `ol` en `RichText`, guide inconnu ignoré), 33 tests de la page ;
  `front-test` (2967), `front-lint`, `front-build` verts.
- **Task 5, faite** (`0cfd9a05`, agent sonnet) : politique de confidentialité, section « Connexions MCP » (données,
  empreintes, base légale 6-1-b, durées relues dans `services.yaml`, purge quotidienne, journal d'audit) et
  transferts réécrits (le site ne transfère rien ; le client MCP et le fournisseur d'IA choisis par la personne
  reçoivent jetons et corpus) ; date 30 novembre 2026. Rouge 10/16, vert 16/16 ; `front-test` (2978), lint,
  build, `ConnectAssistantPageMirrorsCatalogueTest` verts. Points ouverts : une ligne dans « Finalités » et
  « Destinataires » de la politique ? durée du journal d'audit « à confirmer » au registre.
- **Série de corrections 12, écrite** (fil principal, `7804b647`) : `pause` pose un marqueur « …-armed » une fois
  TERM rétabli (par python3 sous `FAKE_GO`) ; les cas du nettoyage et le second TERM l'attendent. Course
  reproduite (python3 retardé d'une demi-seconde : 4 échecs), corrigée (104 `ok` avec le retard, retard retiré) ;
  commentaires (stderr relayé jusqu'à 100 s après l'annonce, `readlink -f` requis, `CDPATH=''` défensif) ;
  mutation : sans `readlink -f` ni `CDPATH=''`, les cas CDPATH et lien échouent. 104 `ok`, aussi sous un TMPDIR
  lié ; `run-job.test.sh`, shellcheck complet verts.
  **Prochaine action** (dépassée, voir ci-dessous) : relire 4A–5 et la série 12, corriger, puis Tasks 6A, 6B.
- **Relecture de 4A–5 et de la série 12, rendue** : constats corrigés par la série 13 (textes de la politique et de la
  page alignés sur le registre ; avis ChatGPT en paragraphe, titres h3 distincts du bloc de connexion).
- **Task 6A, faite** (`5c083669`) : ADR 0006 (D-A, l'ancienne phrase « lève Basic Auth sur les seuls chemins MCP et
  OAuth » remplacée) et registre §3.4 (exception Basic Auth de préprod, date d'alignement).
- **Série de corrections 13, faite** (agent sonnet/high) : `ec6882d8` (11 textes FR/EN de la politique et de la page,
  rouges d'abord : 20 échecs) et `94da5a56` (`byClient` en union `steps`/`note`, `clientHeadingPrefix` « Depuis » /
  « From », 7 échecs rouges). Écart justifié : le titre EN réel est « Set up your client », pas « Configure your
  client ». Front : lint, 194 fichiers et 3000 tests, build, `ConnectAssistantPageMirrorsCatalogueTest` verts.
- **Task 6B, faite** (fil principal, commitée avec cette note) : `.claude/rules/deploiement.md` (troisième objet Ingress
  de préprod, dix-huit pod specs, neuf Jobs hors kustomize), `.claude/rules/deploiement-pipeline.md` (Job lu d'une
  ConfigMap, délais 300/360), `.claude/rules/mcp-oauth.md` (autorisation et consentement derrière la Basic Auth),
  `tasks/todo.md` (notes de release T14, sort des reports de T8, T9, T12) ; `check-claude-rules.sh` vert.
- **Relecture de la série 13, rendue** (`/code-review medium diff 5c083669...HEAD`) : 1 important, 7 mineurs. Corrigés
  par la série 14 : #1 (la politique comptait « deux services » hors UE, la veille en appelle d'autres), #2 (aucune
  garde de parité entre la politique et `app.mcp.cimd.allowed_domains`), #7 (`steps` pouvait être vide). Écartés : #3
  (OpenAI en exemple, cohérent avec le registre §8), #4 (avis en texte brut, comme les autres avis), #6 (le résumé renvoie
  à la politique). Non corrigé : #5 (préfixe du titre joint dans le gabarit, risque faible). Antérieur, à signaler : #8
  (PhpStorm passe par Claude Code en terminal).
- **Série de corrections 14, faite** (fil principal) : `47660401` (transferts reformulés FR/EN, spec rouge puis vert,
  littéraux de formulation gardés), `0f7904c4` (`PrivacyPolicyMirrorsAllowedClientDomainsTest`, rouge sur mutation de
  fr.ts), `f61dc6aa` (tuple non vide, `vue-tsc` rouge sur une procédure vide). Contrôles : front lint, 3000 tests,
  build ; `make back-quality` exit 0 ; `make back-test` OK, 6909 tests.
  **Prochaine action** : les quatre relectures complètes (`diff 08589274...HEAD`), corriger, PR vers la mère, fusion
  quand tout est vert.
- **Quatre relectures complètes (`diff 08589274...HEAD`), rendues** :
  - `/code-review medium` : 7 constats. Corrigés par la série 15 : #3 (`kubectl logs` final sans `--request-timeout`), #5
    (la règle ne citait pas `tools/mcp-client-register.sh` parmi les sources de `run-job.test.sh`), #7 (ADR 0006 : C1
    citée « du même paragraphe »), #6 (unicité des identifiants de guide, aucune garde). Écartés : #1 (`claude mcp login`
    « inventée » : `claude mcp --help` de Claude Code 2.1.332 la liste, faux positif), #2 (avis ChatGPT alors que
    `chatgpt.com` est autorisé : D-E validée, le serveur lit bien le document), #4 (suppression préalable de la ConfigMap
    sans contrôle de propriété : limite C8, deux opérateurs).
  - Spec : registre §3.4 périmé (le corpus « transite » par la session, vrai en SDK 0.8.1, faux en 0.9 et épinglé par
    `GetNominativeCorpusToolTest`) → corrigé. Non corrigés : la page Claude Code ne dit pas « après le premier refus »
    (nit, les deux chemins donnés marchent sans refus) ; dérive de périmètre (script d'enregistrement, parité des chemins
    bruts, audit élargi, normalisation de `DOMAIN`, Job durci : nés de D-D et des relectures, notés) ; statuts de l'audit
    mesurés en dev (à confirmer en L5) ; défi Bearer comparé à la lettre (suit D-B).
  - Standards A : aucun manquement dur ; jugements notés (labels de relecture dans ~53 commentaires, définis dans cette
    note archivée ; `check_mcp_oauth_transport` long ; deux awk presque jumeaux ; hôte de préprod recopié ; mini-kustomize
    dans `PreprodBasicAuthScopeTest` ; durée de `audit-prod.test.sh` en CI).
  - Standards B : corrigés #1 (`paths:` de `deploiement-pipeline.md` sans le script ni ses tests), #2 (= `/code-review`
    #7), #3 (garde de parité de la politique décrite dans `mcp-oauth-cimd.md`), #5 (« Mes connexions MCP » lu dans
    `nav.mcpConnections`). Non corrigés : commits de plus de quatre fichiers, duplications de spec, union de `guideId`
    face à `id: string`, préfixe de titre concaténé, ordre (a)(d)(b)(c) de `outillage-smoke.md` et index de
    `.claude/CLAUDE.md` non mis à jour (laissé à l'auteur), `mcp.md` et `mcp-oauth.md` à ~90 % du plafond.
- **Série de corrections 15, faite** (fil principal) : `fa26531d` (journaux relus par `kq`, cas rouge puis vert, 105
  `ok`), `04762912` (registre §3.4, ADR C1, règles), `2a56af33` (unicité des guides, rouge sur mutation de fr.ts).
- **Audit de sécurité (`diff 08589274...HEAD`), rendu** : aucun constat critique, haut ou moyen ; 2 bas (A1, A2), 13 info.
  Corrigés par la série 16 : A2 (la vérification de §2bis ne voyait que les Ingress : commande des Services non
  `ClusterIP` ajoutée, sortie attendue vide ; pas de garde hors ligne, un motif texte buterait sur le commentaire de
  `postgres-pg_hba.conf` qui cite NodePort), A4 (« notamment » devant les refus audités), A5 (supprimée « par la purge
  quotidienne suivante »), A6 (séquences d'échappement imprimées depuis le réseau), A7 (condition 401 groupée). Non
  corrigés : A1 (durée du journal d'audit non chiffrée : la rotation de l'hébergeur n'est pas mesurée, à l'auteur), A3
  (ChatGPT : D-E), A8 (sonde (c) sans `--proto =https` : l'URL est https, sans redirection suivie, aucun impact), A9
  (`kc` sans `--request-timeout` avant `run-job.sh` : un blocage avant lancement n'enregistre rien ; le faux kubectl
  distingue les deux suppressions par cette absence), A10 (C8), A11 (`sizeLimit`, `enableServiceLinks` : motif des autres
  Jobs, antérieur), A12 (`$IMAGE` sans contrôle de format, antérieur), A13 (fonctions bash exportées : accepté, écrit),
  A14 (hôtes CIMD partagés, #651), A15 (ConfigMap modifiable entre création et montage : C8, un seul opérateur).
- **Série de corrections 16, faite** (fil principal) : `a8087cf5` (`printable` dans l'audit, deux cas rouges — 2 BEL et
  1 BEL imprimés — puis verts, 518 `ok` ; le Content-Type des métadonnées passe aussi par `printable`, site non couvert
  par un cas : le faux curl ne simule pas `%{content_type}`), `4cee92ad` (politique FR/EN, épingles du spec intactes,
  53 tests verts), `df4dcc9b` (§2bis, `git diff -U0` : un seul bloc ajouté).
- **Relecture de la série 16, rendue** (`/code-review medium diff 2a56af33...HEAD`) : 5 constats, tous corrigés en
  série 17 : #1 (`resource` / `issuer` lus par `jq -r` imprimés bruts), #2 (Content-Type et `Expires` de `security.txt`
  bruts), #3 (`echo "$HEADERS_RAW"` déversait les en-têtes bruts), #4 (le test prouvait l'absence de la séquence, jamais
  la ligne nettoyée), #5 (le filtre jq de §2bis bloquait à tort sur un Service `ExternalName`).
- **Série de corrections 17, faite** (fil principal) : `3373b5df` (`printable_lines` pour les dumps, le texte de la page
  et les en-têtes de cache ; `printable` sur security.txt et les métadonnées ; le code de statut des sondes à dump brut
  nettoyé dès l'extraction, curl 8.14 acceptant `HTTP/1.1 401<ESC>]0;t<BEL> x`, mesuré ; le faux curl remplit
  `%{content_type}` et écrit le corps sans `-o` ; nouveau cas `ctrl-received` : 10 échecs avant correction, 529 `ok`
  après ; invariant consigné dans `outillage-smoke.md`), `d6c1aa91` (§2bis : `ExternalName` écarté sauf `externalIPs`,
  ce que les deux portes ne cherchent pas). Coût accepté : une lettre accentuée s'imprime en autant de `?` que
  d'octets. Contrôles : shellcheck de la CI, `check-claude-rules.sh`, `run-job.test.sh` (76 `ok`),
  `mcp-client-register.test.sh` (105 `ok`), front (194 fichiers, 3000 tests, lint, build) verts ; back (6909 tests,
  `back-quality` exit 0) lancé après les commits de la série 16, aucun fichier de `backend/` touché depuis.
- **Relecture de la série 17, rendue** (`/code-review medium diff df4dcc9b...HEAD`) : 5 constats. Corrigés en série 18 :
  #1 (antérieur, #647 : `value="$(jq -er …)"` retirait les sauts de ligne finals, `"…/api/mcp\n"` passait OK), #2 (le
  contrôle global ne voyait qu'ESC `]` et BEL), #5 (la doc du faux curl taisait le corps sur la sortie standard). #4
  (messages de curl sur stderr non nettoyés) mesuré puis consigné en limite acceptée. Noté sans correction : #3
  (antérieur : sous `pipefail`, un curl qui échoue après ses en-têtes imprime les en-têtes de cache puis « aucun en-tête
  de cache/compression » ; affichage seul, section informative, aucun OK à tort).
- **Série de corrections 18, faite** (fil principal) : `5b8d9f1d` (`jq -ej` et un `x` de garde ôté après capture ;
  nouveau cas `oauth-newline` ; CSI ajouté à la séquence piégée et contrôle global « aucun BEL, aucun ESC hors des
  couleurs » ; doc du faux curl ; règle `outillage-smoke.md`). Rouge : le cas `issuer` suivi de `\n` passait OK (plus 3
  attentes à corriger dans le test : l'audit met en minuscules les en-têtes bavards et les Content-Type, `?[2k`) ; vert :
  531 `ok`. Mesures locales (127.0.0.1, curl 8.14.1) : une cible de redirection à octet de contrôle est refusée (sortie 3,
  « Malformed input to a URL function ») sans écho ; un certificat auto-signé échoue sur sa chaîne sans son sujet ; avec
  `--cacert`, un CN sans SAN discordant est répété brut. Contrôles : shellcheck de la CI, `check-claude-rules.sh`.
- **Relecture de la série 18, rendue** (`/code-review medium diff d6c1aa91...HEAD`) : 4 constats. Corrigés en série 19 :
  #1 important (un octet nul final disparaissait dans `$(…)`, `"…/api/mcp\u0000"` passait OK), #2 (cas `resource`,
  sauts multiples et `x` final reçu non couverts), #3 (`control_left` retirait tout SGR, un `ESC [ 8 m` reçu passait).
  #4 (clé en double : jq juge la dernière) consigné en limite acceptée dans la règle : le serveur répond par une
  `JsonResponse`, un tableau PHP ne porte pas deux fois une clé.
- **Série de corrections 19, faite** (fil principal) : `e447ab46` (filtre jq `select(explode | all(. != 0))`, message
  « avec un octet nul » ; cas `oauth-newline`, `oauth-guard`, `oauth-nul` ; liste exacte des couleurs de l'audit
  `0`, `1`, `1;36`, `31`, `32`, `33` ; règle). Rouge : `oauth-nul` OK à tort (1 échec, 533 `ok`) ; vert : 534 `ok`.
  Contrôles : shellcheck de la CI, `check-claude-rules.sh`.
- **Relecture de la série 19, rendue** (`/code-review medium diff 5b8d9f1d...HEAD`) : 6 constats, tous corrigés en série
  20 : #1 important (un octet nul **brut** dans le corps se perdait à la capture `response="$(curl …)"`, avant jq : seul
  `\u0000` était refusé), #2 (la règle sur-affirmait le refus de l'octet nul), #3 (le cas `oauth-nul` ne distinguait pas un
  refus de l'octet nul d'un JSON illisible), #4 (commentaire de `CTRL_SEQ` périmé), #5 (aucun cas ne prouvait que la liste
  exacte des couleurs compte un SGR reçu), #6 (un message pour quatre causes).
- **Série de corrections 20, faite** (fil principal) : `d0c19ac5` (capture `| LC_ALL=C tr '\0' '\001'` comme
  `probe_headers_body`, jq refuse alors le document ; messages selon le code de jq, 4 « champ … absent, non textuel ou avec un
  octet nul », 5 « document … illisible ou pas un objet JSON » ; le faux curl écrit `X-Fake-Body-Raw` sur la sortie standard
  sans `-o` ni `-D -` ; cas octet nul brut, champ non textuel, témoin `\u0001` dans l'audit du `\u0000`, garde de
  `control_left` sur deux fichiers construits ; règle). Mesuré avant (jq 1.7) : sortie 5 pour `{`, `<html>`, `[1]`, `"s"`
  et un `\001` brut dans une chaîne ; 4 pour un corps vide, un champ absent ou non textuel. Rouge : 535 `ok`, 3 FAIL (octet
  nul brut OK à tort, deux messages) ; vert : 538 `ok`. Contrôles : shellcheck de la CI, `check-claude-rules.sh`.
- **Relecture de la série 20, rendue** (`/code-review medium diff e447ab46...HEAD`) : 4 constats (2 mineurs, 2
  antérieurs), tous corrigés en série 21 : un corps vide ou `null` se disait « champ absent » ; le refus de l'octet nul
  brut tenait au code de sortie de jq 1.7 (jq 1.6 sort en 2 sur une erreur d'analyse) ; jq, en flux, lisait deux
  documents à la suite et `-j` collait leurs valeurs (`{"resource":"…/api"}{"resource":"/mcp"}` passait pour la valeur
  exacte) ; la capture n'avait pas de borne de taille.
- **Série de corrections 21, faite** (fil principal) : `19b4fd2f` (capture bornée à 64 Kio et un octet par `head -c`,
  garde `x`, refus au-delà ; octet nul brut, devenu `\001`, refusé en bash avant jq, quelle que soit sa version ;
  `jq -s` exige un seul objet, tout code autre que 4 se dit « document … illisible ou pas un seul objet JSON » ; le faux
  curl écrit `X-Fake-Body-Big` sur la sortie standard sans `-o` ni `-D -` ; cas `oauth-stream` et `oauth-big` ; règle
  `outillage-smoke.md`). Mesuré avant (jq 1.7, `-sej`) : 5 pour `''`, un blanc, `null`, deux documents, `{`, `<html>`,
  `[1]`, `"s"`, un `\001` brut ; 4 pour `{"a":5}`, `{}`, `\u0000` ; 0 pour une valeur valide. Rouge : 539 `ok`, 3 FAIL
  (deux documents OK à tort, message de `null`, message du gros corps) ; vert : 542 `ok`. Contrôles : shellcheck de la
  CI, `check-claude-rules.sh` (rc 0, revérifiés sur `19b4fd2f`).
- **Série 21 non relue** : la pause pour redémarrage est tombée avant sa relecture (voir « Pause pour redémarrage »,
  en tête de cette note).
- **Question ouverte (série 15)** : le §6 bis du registre et la politique (« ne fait que transiter par la base de données »)
  disent encore que le texte du `role` passe par la session ; c'était la 0.8.1. La règle des sessions dit qu'en 0.9 aucune
  réponse n'y entre, mais aucun test ne l'épingle pour le prompt (seul le corpus l'est) : la sur-déclaration est sans
  danger ; la retirer suppose d'abord un test, à décider par l'auteur.
- **Question ouverte (série 13)** : le registre §8 ne mentionne ni la veille technique ni la traduction du backoffice
  (plateforme `anthropic` de `config/packages/ai.yaml` ; l'assistant de carrière passe par Scaleway). La politique les
  couvre par sa phrase générale (services possiblement hors UE, sans donnée personnelle d'un visiteur ou d'un compte),
  en ne nommant que la veille ; compléter le registre, et nommer ou non Anthropic, revient à l'auteur.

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
- 2026-12-01, question 13 : **option C**. Un job parallèle dédié (`tools-audit-test`) lance
  `tools/tests/audit-prod.test.sh` une seule fois, `timeout-minutes: 15` et commentaire « habituel » mesuré, avec les
  seuls prérequis d'outillage de ce test ; dans `tools-tests`, les deux lancements de l'audit retirés et
  `git-config-isolation.test.sh` ne le rejoue plus (exclusion nommée et commentée, l'isolation des autres suites
  intacte) ; commentaire « habituel » de `tools-tests` corrigé d'après la mesure ; le nouveau job ajouté partout où un
  `needs:` cite `tools-tests` ; aucun ruleset modifié (un check requis à ajouter est une action à confirmer). Question
  17 : garder le défaut, la laisser ouverte. Puis pousser, attendre la Pipeline verte, fusionner vers la mère,
  supprimer la branche, fermer #653, `gh run watch` sur la mère, suivi portfolio ; s'arrêter avant L3.
- Ne vaut que jusqu'à la mère : tout pas vers `develop`, une release ou la préprod (L3 et suivantes) attend
  l'accord explicite de l'utilisateur.
- 2026-12-01, deuxième pause (`cross-spawn`, GHSA-ghv9-86vm-4v8m) : **option (c)**, le correctif à la fois dans T14 et
  sur une branche `fix/*` vers `develop`. Pour ce seul correctif, l'utilisateur autorise : couper `fix/*` depuis
  `origin/develop` à jour, ouvrir la PR vers `develop` et **la fusionner quand tout est vert** (Pipeline `success`,
  checks requis verts, `clean`). Rien d'autre vers `develop`, aucune release, rien vers `main`, la préprod ni la prod.
- 2026-12-01 : ajouter `tools-audit-test` à `DEVELOP_REQUIRED_CHECKS` de `tools/github-settings.sh`, **dans T14**, le
  fichier seul : ne pas exécuter le script, aucun ruleset ni réglage GitHub modifié ; l'utilisateur le relancera.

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
- Limites des corrections : les épingles overlays, durcissement et fin de commande du Job écrites sur un manifeste
  conforme (pas de mutation) ; statuts de l'audit mesurés en dev, à confirmer au premier audit de préprod (L5).
- Limites de la série 2 : les six chemins hors Basic Auth sont recopiés entre `PreprodBasicAuthScopeTest` et
  `RouteRawPathParityTest` (aucune garde de parité) ; la garde `preg_match` en échec n'a pas été vue rouge ; un 406 d'un
  autre amont portant `Access-Control-Expose-Headers: Mcp-Session-Id` passerait ; le message de la préprod sans Basic
  Auth n'épelle pas la variable (garde lexicale de `smoke-http.test.sh`) ; C1 « aucun état de brouillon » vérifié par
  l'absence de champ, pas requête par requête. Questions pour l'utilisateur : garde « Job actif » plutôt que « Job
  existant » (rejeu après échec) ; pas de statut publié/brouillon prévu au backoffice ?
- Audit série 1, I3 : ingress-nginx n'est plus maintenu → ticket de migration à proposer à la clôture.
- Relecture série 8 : S8-3, S8-4, S8-5, S8-6, S8-8, S8-9 et les nits `timeout -k` / `$NS` (détail dans la série 8
  ci-dessus) ; faux positif `{"0": a}` de la garde « table » accepté (échec fermé).
- ~~ADR 0006 l. 533-534 périmé (« lève Basic Auth sur les seuls chemins MCP et OAuth »)~~ : corrigé par la Task 6A (`5c083669`).
- Règle `deploiement.md`, puce `backend-config` : « migrate-job, seed-job and both CronJobs, all deliberately outside
  kustomize » est périmé, comme le commentaire de `k8s/base/kustomization.yaml` l. 47-52 : trois CronJobs, tous dans
  les `resources` de kustomize (l. 12-14) ; la raison tient par les Jobs hors kustomize (huit lisent `backend-config`,
  dont `mcp-client-register-job`). Antérieur à T14, non corrigé (documentation, sévérité basse).

- Relecture série 21 (`/code-review medium`, `diff d0c19ac5...HEAD`) : 5 nits, aucun corrigé (sans risque réel).
  (1) `tools/audit-prod.sh` l. 386 : la borne de 64 Kio compte aussi la ligne de `-w` (une vingtaine d'octets) : un corps
  de 65 520 octets serait refusé ; les vrais documents font quelques centaines d'octets. (2) l. 381-382 : au-delà de la
  coupe, `head -c` ferme le tube et curl `-sS` imprime `curl: (23) Failure writing output…` sur stderr (texte fixe, aucun
  octet reçu ; même comportement que `probe_headers_body`, variante de la limite « messages de curl sur stderr non
  nettoyés »). (3) `tools/tests/audit-prod.test.sh`, cas `oauth-big` : un corps de 70 000 `x` ne prouve pas qu'aucun code
  n'est lu dans une réponse tronquée (un corps qui finit par `\n200 application/json` le prouverait). (4)
  `outillage-smoke.md` l. 295 : « does not depend on jq's version » vaut pour le NUL brut seul ; les octets `\002` à
  `\037` ne sont refusés que par jq (la comparaison exacte refuserait quand même). (5) Index de `.claude/CLAUDE.md` :
  déjà la question 14.
- Séries 22 à 24 (questions et limites écrites par les agents) :
  - les cas SIGPIPE de `logs-select.test.sh` (l. 337 et 378) se sautent en CI, où SIGPIPE arrive ignoré ;
  - lancer les suites du job sous `trap '' PIPE` est une question sur `pipeline.yml`, hors périmètre ;
  - la règle `outillage-smoke.md` ne se charge que pour les fichiers de smoke et d'audit ;
  - le faux curl n'écrit pas `curl: (23)` (limite écrite dans la règle) ;
  - SIGINT ignoré à l'entrée et signal reçu pendant la copie avec GNU `timeout` : « copie impossible », comme avant la
    série 24 (fail-closed).
- Relecture de la série 25 (nits) :
  - les cas TERM et HUP reprennent `copy_interrupted`, qui ne vérifie pas le statut exact (le cas INT non plus) ;
  - « 5 s au plus » (`mcp-client-register.sh` l. ~183) suppose que `dd` cède au TERM de `timeout` ; sans `-k`, un `dd`
    bloqué en état D (montage figé) retarde le signal sans limite ;
  - deux signaux pendant la copie : le dernier l'emporte (INT puis TERM donne 143) ;
  - rien ne teste le retard d'un TERM visant le seul script (question 17) ;
  - antérieur : les deux cas Python l. ~517 et ~545 écrivent dans `$FAKE_DIR/stderr` mais restent marqués `plain`.

- Relectures des séries 27 et 28 (2026-12-01) :
  - `cross-spawn` 7.1.2 et non 7.1.0 (le plus petit correctif) : version de deux jours, aucune règle de quarantaine
    dans le dépôt ; la même ligne va sur `develop` (`fix/cross-spawn-7-1-2`) ;
  - `tools/github-settings.sh` l. 17 et libellés de l'étape c (l. 129-130) : « checks requis = la phase 1 » est faux
    (`frontend-image-headers`, `backend-nginx-rate-limits`, `rabbitmq-conf`, `postgres-hba` ne sont pas requis),
    préexistant ;
  - le commentaire de la série 28 ne cite que `@dependabot rebase` : une branche humaine ouverte avant se met à jour
    par fusion de `develop` puis push ;
  - `check-release-gates.sh` n'attrape pas l'oubli d'un job de `needs` dans les checks requis de `develop` (sa règle 3
    le fait pour `main`, et seulement pour les jobs qui suivent `deploy-preprod`) ; question ouverte : garde dans le script ou ticket de suivi.

## Annexe — brouillon du corps de PR (recopié du scratchpad avant le redémarrage)

À remettre à jour à l'ouverture : nombre d'`ok` de l'audit si une série 22 en ajoute, preuves relancées sur la tête.

````markdown
Tâche 14 de la spec 0007 (#653), **partie 1 seulement** : tout ce qui se livre sans préprod. La partie 2 du plan (L3 à L10 : `develop`, release, préprod, essais des vrais clients, prod) attend l'accord de l'auteur.

## Summary

Préprod : les trois chemins machine d'une connexion MCP sortent de la Basic Auth, rien d'autre (D-A).

```diff
 préprod, objets Ingress
 ├── cp-ghostotof                 Basic Auth   SPA, /api/* (autorisation, consentement, compte compris)
 ├── cp-ghostotof-oauth-metadata  sans        2 documents /.well-known/… en Exact
+└── cp-ghostotof-mcp-oauth       sans        /api/mcp, /api/oauth/token, /api/oauth/revoke en Exact
```

`PreprodBasicAuthScopeTest` et `RouteRawPathParityTest` ferment la liste (encodages, segments `.`/`..`, barres doublées) ; l'audit le prouve sur le vrai service.

```diff
 tools/audit-prod.sh
+  6quater    portée de la Basic Auth (préprod seulement)
+  6quinquies chemins machine : aucun défi Basic, 308 vers https:// au même chemin, défi Bearer exact
```

Enregistrer un client MCP sans `kubectl exec` (D-D) :

```text
tools/mcp-client-register.sh
  crée la ConfigMap mcp-client-register (champs du client)
  run-job.sh k8s/base/mcp-client-register-job.yaml   # Job hors kustomize
    app:mcp:client:register (lit la ConfigMap)
  supprime la ConfigMap (aussi sur signal)
```

Textes, FR et EN :

```diff
 « Brancher votre assistant »
+  bloc de connexion par client : procédure (liste ordonnée) ou avis (ChatGPT : palier de confiance pas encore ouvert)
 Politique de confidentialité
+  connexions MCP, destinataires, transferts alignés sur le registre §3.4 et §8
+  PrivacyPolicyMirrorsAllowedClientDomainsTest : la politique nomme exactement app.mcp.cimd.allowed_domains
```

Docs : ADR 0006 (D-A), registre §3.4, règles `deploiement*.md` et `mcp-oauth.md`, `k8s/README.md` (« Enregistrer un client MCP »), notes de release et sort des reports des tâches 8, 9 et 12 dans `tasks/todo.md`.

## Evidence

Contrôles sur la tête de branche :

- `make back-test` : OK, 6909 tests, 132043 assertions ; `make back-quality` (PHPStan, Rector, Psalm, `lsp:check`) : sortie 0.
- `make front-test` : 194 fichiers, 3000 tests ; `make front-lint` et `make front-build` : sortie 0.
- `tools/tests/audit-prod.test.sh` : 542 `ok` (3 à 4 min) ; `tools/tests/mcp-client-register.test.sh` : 105 `ok` ; `tools/tests/run-job.test.sh` : 76 `ok` ; le shellcheck du job `tools-tests` et `tools/check-claude-rules.sh` : sortie 0.

Chaque correction a d'abord été vue rouge pour la bonne raison, puis verte :

- `PreprodBasicAuthScopeTest` : rouge 4/7 avant l'Ingress ; `RouteRawPathParityTest` : 4 mutations vues rouges.
- Audit, sondes 6quater et 6quinquies : 26 cas nouveaux rouges avant le code.
- Séquences d'échappement que l'audit imprimait depuis le réseau : 2 cas, puis 10 échecs (`ctrl-received` : forme nettoyée absente, 9 lignes avec BEL), puis verts.
- Signaux de `mcp-client-register.sh` (Ctrl-C, TERM, HUP, tube sans lecteur, avertissement de kubectl) : 3 puis 2 cas rouges avant leurs corrections.
- Textes de la page et de la politique : 20 puis 7 échecs ; `PrivacyPolicyMirrorsAllowedClientDomainsTest` et l'unicité des identifiants de guide rouges sur mutation de `fr.ts` ; `vue-tsc` rouge sur une procédure vide.

## Merge Danger

**Door:** two-way

Vers la mère seulement : rien n'est déployé tant que la mère ne passe pas par `develop` puis une release. Aucune migration, aucune variable d'environnement.

**Blast Radius:** préprod

Au premier déploiement de préprod, trois chemins y deviennent joignables sans Basic Auth : `/api/mcp` y sert le contenu anonyme et du palier de base (accepté : la préprod ne contient que du contenu publiable), `/token` et `/revoke` exigent un client enregistré. La prod n'a pas de Basic Auth : rien n'y change, hormis les textes de la page et de la politique.

Closes #653 (ne ferme rien vers la mère : fermée à la main après la fusion).

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01SexJivTrKeHyUYAtAYLBDt
````
