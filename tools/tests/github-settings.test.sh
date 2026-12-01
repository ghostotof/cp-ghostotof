#!/usr/bin/env bash
#
# github-settings.test.sh
# ---------------------------------------------------------------------------
# Test hors ligne de la garde de tools/github-settings.sh (#653) : chaque
# check requis des rulesets doit être un job du pipeline.yml de la branche
# `develop` du dépôt CIBLE (lu par l'API), sans quoi toute PR vers `develop`
# attend « Expected » sans fin.
#
# Le script n'est lancé que sous un PATH qui place devant tout le reste un faux
# `gh` (il sert le workflow de test pour l'appel qui lit le fichier, note tous
# ses appels et ne touche aucun réseau) et un faux `git` qui échoue au moindre
# appel (la garde ne doit plus rien lire dans le clone) : jamais un appel réel à
# l'API GitHub. Une écriture = un appel `gh api -X PATCH|PUT|POST|DELETE`.
#
# Usage :  tools/tests/github-settings.test.sh
# ---------------------------------------------------------------------------
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/github-settings.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin"
mkdir -p "$BIN"

failures=0
pass()  { printf '  ok   %s\n' "$1"; }
fail()  { printf '  FAIL %s\n       %s\n' "$1" "$2"; failures=$((failures + 1)); }

# ---- faux binaires ---------------------------------------------------------------
# git : n'a plus rien à faire ici. Tout appel est noté puis refusé (99) : la garde
# juge le dépôt cible par l'API, jamais le clone (ni `fetch`, ni `show`).
cat >"$BIN/git" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG_DIR/git.log"
echo "faux git : usage inattendu : $*" >&2
exit 99
SH
# gh : note chaque appel (une ligne) et, pour `--input -`, le corps reçu sur
# l'entrée standard (gh.stdin). L'appel qui lit le pipeline.yml de `develop`
# (GET .../contents/<fichier>?ref=develop) sert FAKE_PIPELINE à qui demande le
# contenu BRUT (`Accept: application/vnd.github.raw`), un JSON sans contenu sinon,
# comme l'API ; FAKE_GH_CONTENT_FAIL=1 le fait échouer. Tout le reste : rien
# imprimé, succès.
cat >"$BIN/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG_DIR/gh.log"
raw=0 contents=0 stdin=0
prev=""
for arg in "$@"; do
  [ "$arg" = "Accept: application/vnd.github.raw" ] && raw=1
  case "$arg" in */contents/.github/workflows/pipeline.yml\?ref=develop) contents=1 ;; esac
  [ "$prev" = "--input" ] && [ "$arg" = "-" ] && stdin=1
  prev="$arg"
done
if [ "$stdin" = 1 ]; then cat >>"$FAKE_LOG_DIR/gh.stdin"; fi
if [ "$contents" = 1 ]; then
  if [ "${FAKE_GH_CONTENT_FAIL:-0}" = 1 ]; then
    echo "gh: Not Found (HTTP 404) (faux gh)" >&2
    exit 1
  fi
  if [ "$raw" = 1 ]; then cat "$FAKE_PIPELINE"; else echo '{"type":"file","encoding":"base64"}'; fi
fi
exit 0
SH
chmod +x "$BIN/git" "$BIN/gh"

# ---- noms des checks, lus dans le script lui-même ----------------------------------
# Le jeu d'essai suit le script : renommer ou ajouter un check ne le périme pas.
array_of() { grep -E "^$1=\(" "$SCRIPT" | sed -e 's/^[^(]*(//' -e 's/).*$//'; }
main_checks="$(array_of MAIN_REQUIRED_CHECKS)"
develop_checks="$(array_of DEVELOP_REQUIRED_CHECKS)"
[ -n "$main_checks" ] && [ -n "$develop_checks" ] || { echo "tableaux de checks illisibles dans $SCRIPT" >&2; exit 2; }
first_main="${main_checks%% *}"
last_develop="${develop_checks##* }"

# workflow <fichier> <noms…> : un pipeline.yml minimal, un job par nom.
workflow() {
  local file="$1" name
  shift
  {
    printf 'name: Pipeline\non:\n  push:\njobs:\n'
    for name in "$@"; do
      printf '  %s:\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n    steps:\n      - run: echo %s\n' "$name" "$name"
    done
  } >"$file"
}
# shellcheck disable=SC2086 # les listes sont des mots séparés par des blancs
workflow "$TMP/all.yml" $main_checks $develop_checks

LOGS="$TMP/logs"
repo_arg=faux/depot
# run_case <fichier workflow> [VAR=valeur…] : lance le script sous les faux
# binaires ; code dans $code, sortie dans $TMP/out, journaux dans $LOGS.
run_case() {
  local workflow_file="$1"
  shift
  rm -rf "$LOGS"
  mkdir -p "$LOGS"
  code=0
  env PATH="$BIN:$PATH" FAKE_LOG_DIR="$LOGS" FAKE_PIPELINE="$workflow_file" "$@" \
    bash "$SCRIPT" --repo "$repo_arg" >"$TMP/out" 2>&1 || code=$?
}
writes_seen()  { [ -f "$LOGS/gh.log" ] && grep -qE -- '-X (PATCH|PUT|POST|DELETE)' "$LOGS/gh.log"; }
no_git()       { [ ! -e "$LOGS/git.log" ]; }
gh_calls()     { if [ -f "$LOGS/gh.log" ]; then wc -l <"$LOGS/gh.log"; else echo 0; fi; }
out_has()      { grep -qF -- "$1" "$TMP/out"; }
# listed_missing : les lignes « - <nom> (ruleset <x>) » du message, en « nom:x »,
# triées. expected_missing <noms retirés…> : ce que le message doit lister, un nom
# retiré comptant pour chaque tableau qui le contient. Comparaison exacte : un nom
# en trop ou en moins échoue, et un nom contenu dans un autre ne passe pas pour lui.
listed_missing() { sed -n 's/^  - \(.*\) (ruleset \(.*\))$/\1:\2/p' "$TMP/out" | sort; }
expected_missing() {
  local name
  for name in "$@"; do
    printf '%s\n' $main_checks | grep -qx -- "$name" && printf '%s:main\n' "$name"
    printf '%s\n' $develop_checks | grep -qx -- "$name" && printf '%s:develop\n' "$name"
  done | sort
}

echo "github-settings.sh : garde des checks requis (#653)"

# --- 1. tous présents : la garde passe, les écritures partent ------------------
run_case "$TMP/all.yml"
get_line="api -H Accept: application/vnd.github.raw repos/faux/depot/contents/.github/workflows/pipeline.yml?ref=develop"
if grep -qxF -- "$get_line" "$LOGS/gh.log"; then
  pass "tous présents : le fichier est lu par l'API, en brut, sur la ref develop du dépôt cible"
else
  fail "tous présents : le fichier est lu par l'API, en brut, sur la ref develop du dépôt cible" "gh.log : $(head -c 400 "$LOGS/gh.log" 2>/dev/null || echo vide)"
fi
if no_git; then
  pass "tous présents : aucun appel git (ni fetch, ni show, ni arbre de travail)"
else
  fail "tous présents : aucun appel git" "git.log : $(cat "$LOGS/git.log")"
fi
if [ "$code" -eq 0 ] && writes_seen; then
  pass "tous présents : code 0, le faux gh voit les écritures"
else
  fail "tous présents : code 0, le faux gh voit les écritures" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 1 bis. un dépôt passé par --repo : la garde juge CE dépôt, pas le clone -------
repo_arg=un/fork
run_case "$TMP/all.yml"
fork_get="repos/un/fork/contents/.github/workflows/pipeline.yml?ref=develop"
if [ "$code" -eq 0 ] && grep -qF -- "$fork_get" "$LOGS/gh.log" && ! grep -qF 'faux/depot' "$LOGS/gh.log" && writes_seen; then
  pass "--repo un/fork : le fichier est lu dans un/fork, et toute écriture vise un/fork"
else
  fail "--repo un/fork : lecture et écritures sur le même dépôt" "code $code : $(head -c 600 "$LOGS/gh.log")"
fi
repo_arg=faux/depot

# --- 2. un check de develop absent : arrêt avant toute écriture -----------------
mapfile -t kept < <(printf '%s\n' $develop_checks | grep -vx -- "$last_develop")
# shellcheck disable=SC2086
workflow "$TMP/no-develop-check.yml" $main_checks "${kept[@]}"
run_case "$TMP/no-develop-check.yml"
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "$last_develop")" ] && out_has "Expected"; then
  pass "check de develop absent : code 4, le message nomme « $last_develop » seul et dit pourquoi"
else
  fail "check de develop absent : code 4, nom exact et raison dans le message" "code $code : $(head -c 400 "$TMP/out")"
fi
if ! writes_seen && [ "$(gh_calls)" -eq 1 ]; then
  pass "check de develop absent : un seul appel gh (la lecture du fichier), aucune écriture"
else
  fail "check de develop absent : un seul appel gh, aucune écriture" "$(cat "$LOGS/gh.log")"
fi
if out_has "fusion" && out_has "develop"; then
  pass "check de develop absent : le message dit quand relancer (après la fusion dans develop)"
else
  fail "check de develop absent : le message dit quand relancer" "$(head -c 400 "$TMP/out")"
fi

# --- 3. un check de main absent (main est jugé contre le même fichier) ----------
mapfile -t kept < <(printf '%s\n' $main_checks | grep -vx -- "$first_main")
# shellcheck disable=SC2086
workflow "$TMP/no-main-check.yml" "${kept[@]}" $develop_checks
run_case "$TMP/no-main-check.yml"
# Seul un check de main manque : les checks de develop sont tous là.
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "$first_main")" ] && ! writes_seen; then
  pass "check de main absent : code 4, le message nomme « $first_main » seul, aucune écriture"
else
  fail "check de main absent : code 4, nom exact, aucune écriture" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 4. plusieurs manquants : chacun est nommé ----------------------------------
# Les checks de main sont présents : seuls les deux derniers de develop manquent.
# Découpe en tableau bash, sans `head -n -2` (GNU seulement).
read -r -a develop_all <<<"$develop_checks"
develop_kept=("${develop_all[@]:0:${#develop_all[@]}-2}")
two_removed=("${develop_all[@]: -2}")
# shellcheck disable=SC2086
workflow "$TMP/two-missing.yml" $main_checks "${develop_kept[@]}"
run_case "$TMP/two-missing.yml"
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "${two_removed[@]}")" ]; then
  pass "plusieurs manquants : exactement « ${two_removed[*]} », rien d'autre"
else
  fail "plusieurs manquants : exactement les deux retirés" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 5. un nom qui n'est ni une clé de job à 2 espaces : pas un job --------------
{
  cat "$TMP/no-develop-check.yml"
  printf '  autre-job:\n    needs: [%s]\n    steps:\n      # %s:\n      - run: echo "%s:"\n    %s:\n' \
    "$last_develop" "$last_develop" "$last_develop" "$last_develop"
} >"$TMP/decoy.yml"
run_case "$TMP/decoy.yml"
if [ "$code" -eq 4 ] && out_has "$last_develop" && ! writes_seen; then
  pass "nom cité en needs, en commentaire ou en clé à 4 espaces : toujours absent"
else
  fail "nom cité en needs, en commentaire ou en clé à 4 espaces : toujours absent" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 5 bis. un workflow en CRLF : le \r de fin de ligne n'est pas dans le nom du job ----
sed 's/$/\r/' "$TMP/all.yml" >"$TMP/all-crlf.yml"
run_case "$TMP/all-crlf.yml"
if [ "$code" -eq 0 ] && writes_seen; then
  pass "workflow en CRLF, tous présents : code 0, les écritures partent"
else
  fail "workflow en CRLF, tous présents : code 0" "code $code : $(head -c 400 "$TMP/out")"
fi
sed 's/$/\r/' "$TMP/no-develop-check.yml" >"$TMP/no-develop-check-crlf.yml"
run_case "$TMP/no-develop-check-crlf.yml"
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "$last_develop")" ]; then
  pass "workflow en CRLF, un check absent : code 4, seul « $last_develop » est nommé"
else
  fail "workflow en CRLF, un check absent : code 4, seul le manquant est nommé" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 6. lecture par l'API en échec : arrêt, statut 3, aucune écriture --------------
run_case "$TMP/all.yml" FAKE_GH_CONTENT_FAIL=1
if [ "$code" -eq 3 ] && out_has "a échoué" && ! out_has "Expected" && [ "$(gh_calls)" -eq 1 ] && ! writes_seen && no_git; then
  pass "lecture en échec : code 3, message d'échec, la lecture est le seul appel gh, aucun git"
else
  fail "lecture en échec : code 3, message d'échec, aucune écriture" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 7. réponse vide : même statut 3, message distinct de l'échec ---------------------
: >"$TMP/empty.yml"
run_case "$TMP/empty.yml"
if [ "$code" -eq 3 ] && out_has "vide" && ! out_has "a échoué" && [ "$(gh_calls)" -eq 1 ] && ! writes_seen; then
  pass "réponse vide : code 3, message distinct de celui de l'échec, aucune écriture"
else
  fail "réponse vide : code 3, message distinct, aucune écriture" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 8. fichier sans `jobs:` : arrêt ------------------------------------------------
printf 'name: Pipeline\non:\n  push:\n' >"$TMP/no-jobs.yml"
run_case "$TMP/no-jobs.yml"
if [ "$code" -eq 3 ] && out_has "aucun job" && [ "$(gh_calls)" -eq 1 ] && ! writes_seen; then
  pass "fichier sans jobs: : code 3, aucune écriture"
else
  fail "fichier sans jobs: : code 3, aucune écriture" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 9. pas de contournement par l'environnement ------------------------------------
run_case "$TMP/no-develop-check.yml" SKIP_REQUIRED_CHECKS_GUARD=1 FORCE=1 CI=true
if [ "$code" -eq 4 ] && ! writes_seen; then
  pass "aucune variable d'environnement ne contourne la garde"
else
  fail "aucune variable d'environnement ne contourne la garde" "code $code : $(head -c 400 "$TMP/out")"
fi

if [ "$failures" -gt 0 ]; then
  printf '\n%d échec(s)\n' "$failures"
  exit 1
fi
printf '\nTous les cas passent.\n'
