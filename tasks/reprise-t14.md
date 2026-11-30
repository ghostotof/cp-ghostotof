# T14 (#653) — Reprise

État tenu par `/cpg-dev` : lu en premier par `/cpg-dev reprise spec-0007-t14`.

## Où en est la tâche

- **État au 2026-11-30** : étape **05 close, Tasks 1 à 6B et séries de corrections 12 à 14 faites** ; prochaine : les quatre relectures complètes (voir plus bas). Historique : étape **04 close** — plan `tasks/plan-t14-livrer-phase-2.md` commité (`6b0da56a`, 8 tâches de partie 1 : 1, 2, 3, 4A, 4B, 5, 6A, 6B ; partie 2 : étapes L1 à L10, préprod). Contrôlé par le fil principal (aucun marqueur, arbre propre). Étape **05** : un agent par tâche (sonnet/high), l'un après l'autre. Prochaine action : voir la dernière série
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
