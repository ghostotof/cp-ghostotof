#!/usr/bin/env bash
#
# github-settings.test.sh
# ---------------------------------------------------------------------------
# Test hors ligne de la garde de tools/github-settings.sh (#653) : chaque
# check requis des rulesets doit être un job du pipeline.yml de `origin/develop`,
# sans quoi toute PR vers `develop` attend « Expected » sans fin.
#
# Le script n'est lancé que sous un PATH qui place devant tout le reste un faux
# `git` (il sert le workflow de test à la place de `origin/develop`) et un faux
# `gh` (il note ses appels et ne touche aucun réseau) : jamais un appel réel à
# l'API GitHub, jamais un `fetch` réel. Une écriture = un appel `gh api -X
# PATCH|PUT|POST|DELETE`.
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
# git : `fetch` réussit sauf FAKE_GIT_FETCH_FAIL=1 ; `show origin/develop:<chemin>`
# sert FAKE_PIPELINE sauf FAKE_GIT_SHOW_FAIL=1 (fichier illisible). Tout autre
# usage échoue (99) : le script ne doit rien lire d'autre dans git.
cat >"$BIN/git" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG_DIR/git.log"
[ "${1:-}" = "-C" ] && shift 2
case "${1:-}" in
  fetch)
    if [ "${FAKE_GIT_FETCH_FAIL:-0}" = 1 ]; then
      echo "fatal: unable to access 'origin' (faux git)" >&2
      exit 128
    fi
    ;;
  show)
    if [ "${FAKE_GIT_SHOW_FAIL:-0}" = 1 ] || [ "${2:-}" != "origin/develop:.github/workflows/pipeline.yml" ]; then
      echo "fatal: path does not exist (faux git)" >&2
      exit 128
    fi
    cat "$FAKE_PIPELINE"
    ;;
  *) echo "faux git : usage inattendu : $*" >&2; exit 99 ;;
esac
SH
# gh : note l'appel, n'imprime rien, réussit.
cat >"$BIN/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FAKE_LOG_DIR/gh.log"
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
# run_case <fichier workflow> [VAR=valeur…] : lance le script sous les faux
# binaires ; code dans $code, sortie dans $TMP/out, journaux dans $LOGS.
run_case() {
  local workflow_file="$1"
  shift
  rm -rf "$LOGS"
  mkdir -p "$LOGS"
  code=0
  env PATH="$BIN:$PATH" FAKE_LOG_DIR="$LOGS" FAKE_PIPELINE="$workflow_file" "$@" \
    bash "$SCRIPT" --repo faux/depot >"$TMP/out" 2>&1 || code=$?
}
writes_seen()  { [ -f "$LOGS/gh.log" ] && grep -qE -- '-X (PATCH|PUT|POST|DELETE)' "$LOGS/gh.log"; }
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
if grep -qE '(^| )fetch( --quiet)? origin develop$' "$LOGS/git.log" 2>/dev/null; then
  pass "tous présents : origin/develop est récupéré avant de juger"
else
  fail "tous présents : origin/develop est récupéré avant de juger" "git.log : $(cat "$LOGS/git.log" 2>/dev/null || echo vide)"
fi
if grep -qF 'origin/develop:.github/workflows/pipeline.yml' "$LOGS/git.log" 2>/dev/null; then
  pass "tous présents : le workflow est lu dans origin/develop, pas dans l'arbre de travail"
else
  fail "tous présents : le workflow est lu dans origin/develop" "git.log : $(cat "$LOGS/git.log" 2>/dev/null || echo vide)"
fi
if [ "$code" -eq 0 ] && writes_seen; then
  pass "tous présents : code 0, le faux gh voit les écritures"
else
  fail "tous présents : code 0, le faux gh voit les écritures" "code $code : $(head -c 400 "$TMP/out")"
fi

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
if ! writes_seen && [ "$(gh_calls)" -eq 0 ]; then
  pass "check de develop absent : aucun appel gh (donc aucune écriture)"
else
  fail "check de develop absent : aucun appel gh" "$(cat "$LOGS/gh.log")"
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

# --- 6. fetch en échec : arrêt, statut 3, aucune écriture -------------------------
run_case "$TMP/all.yml" FAKE_GIT_FETCH_FAIL=1
if [ "$code" -eq 3 ] && out_has "fetch" && ! out_has "Expected" && [ "$(gh_calls)" -eq 0 ]; then
  pass "fetch en échec : code 3, message de fetch, aucun appel gh"
else
  fail "fetch en échec : code 3, message de fetch, aucun appel gh" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 7. fichier illisible : arrêt, même statut 3 mais message distinct du fetch -----------------------
run_case "$TMP/all.yml" FAKE_GIT_SHOW_FAIL=1
if [ "$code" -eq 3 ] && out_has "illisible" && ! out_has "fetch" && [ "$(gh_calls)" -eq 0 ]; then
  pass "fichier illisible : code 3, message distinct de celui du fetch, aucun appel gh"
else
  fail "fichier illisible : code 3, message distinct de celui du fetch, aucun appel gh" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 8. fichier sans `jobs:` : arrêt ------------------------------------------------
printf 'name: Pipeline\non:\n  push:\n' >"$TMP/no-jobs.yml"
run_case "$TMP/no-jobs.yml"
if [ "$code" -eq 3 ] && out_has "jobs" && [ "$(gh_calls)" -eq 0 ]; then
  pass "fichier sans jobs: : code 3, aucun appel gh"
else
  fail "fichier sans jobs: : code 3, aucun appel gh" "code $code : $(head -c 400 "$TMP/out")"
fi
: >"$TMP/empty.yml"
run_case "$TMP/empty.yml"
if [ "$code" -eq 3 ] && [ "$(gh_calls)" -eq 0 ]; then
  pass "fichier vide : code 3, aucun appel gh"
else
  fail "fichier vide : code 3, aucun appel gh" "code $code : $(head -c 400 "$TMP/out")"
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
