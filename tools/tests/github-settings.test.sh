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
# Un check manquant (code 4) ne saute que l'écriture du ruleset qui le porte :
# `main` (étape b) pour un nom de MAIN_REQUIRED_CHECKS, `develop` (étape c) pour un
# nom de DEVELOP_REQUIRED_CHECKS, les deux au besoin. Les autres étapes (g, k, l :
# le contrôle d'un secret après rotation ; f : les tags) se déroulent, et le script
# sort en 4 à la fin, le bilan sur la sortie standard. Si une étape suivante échoue,
# un trap EXIT réimprime les manquants et le script garde le code de l'échec. Une
# lecture impossible ou un dépôt courant introuvable (code 3) arrête tout avant le
# moindre appel d'écriture ; la branche `develop` doit exister dans le dépôt cible.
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
# `gh repo view …` : le dépôt courant (FAKE_REPO_VIEW), vide ou en échec à la demande.
if [ "${1:-}" = repo ] && [ "${2:-}" = view ]; then
  [ "${FAKE_REPO_VIEW_FAIL:-0}" = 1 ] && { echo "gh: could not determine the repository (faux gh)" >&2; exit 1; }
  [ -n "${FAKE_REPO_VIEW:-}" ] && printf '%s\n' "$FAKE_REPO_VIEW"
  exit 0
fi
# FAKE_GH_FAIL_ON=<fragment> : tout appel dont la ligne contient ce fragment échoue
# avec FAKE_GH_FAIL_CODE (défaut 1), comme un `gh api` en panne au milieu du script.
if [ -n "${FAKE_GH_FAIL_ON:-}" ]; then
  case "$*" in *"$FAKE_GH_FAIL_ON"*) echo "gh: HTTP 502 (faux gh)" >&2; exit "${FAKE_GH_FAIL_CODE:-1}" ;; esac
fi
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
# binaires ; code dans $code, sortie standard dans $TMP/stdout, erreur standard
# dans $TMP/stderr, les deux (stdout puis stderr) dans $TMP/out, journaux dans
# $LOGS. `repo_arg` vide : aucun `--repo` (le script interroge `gh repo view`).
run_case() {
  local workflow_file="$1" repo_opts=()
  shift
  [ -z "$repo_arg" ] || repo_opts=(--repo "$repo_arg")
  rm -rf "$LOGS"
  mkdir -p "$LOGS"
  code=0
  env PATH="$BIN:$PATH" FAKE_LOG_DIR="$LOGS" FAKE_PIPELINE="$workflow_file" "$@" \
    bash "$SCRIPT" ${repo_opts[@]+"${repo_opts[@]}"} >"$TMP/stdout" 2>"$TMP/stderr" || code=$?
  cat "$TMP/stdout" "$TMP/stderr" >"$TMP/out"
}
writes_seen()  { [ -f "$LOGS/gh.log" ] && grep -qE -- '-X (PATCH|PUT|POST|DELETE)' "$LOGS/gh.log"; }
# ruleset_written <début du nom> : le corps d'un ruleset de ce nom a été envoyé (PUT/POST).
ruleset_written() { [ -f "$LOGS/gh.stdin" ] && grep -qF -- "\"name\":\"$1" "$LOGS/gh.stdin"; }
# Les deux rulesets qui portent les checks requis (étapes b et c).
checks_rulesets_written() { ruleset_written 'main ' || ruleset_written 'develop '; }
# gh_called <fragment> : un appel gh dont la ligne contient ce fragment.
gh_called()    { [ -f "$LOGS/gh.log" ] && grep -qF -- "$1" "$LOGS/gh.log"; }
no_git()       { [ ! -e "$LOGS/git.log" ]; }
gh_calls()     { if [ -f "$LOGS/gh.log" ]; then wc -l <"$LOGS/gh.log"; else echo 0; fi; }
out_has()      { grep -qF -- "$1" "$TMP/out"; }
# listed_missing : les lignes « - <nom> (ruleset <x>) » du message, en « nom:x »,
# triées, sans doublon (le message est répété à la fin de la sortie). expected_missing <noms retirés…> : ce que le message doit lister, un nom
# retiré comptant pour chaque tableau qui le contient. Comparaison exacte : un nom
# en trop ou en moins échoue, et un nom contenu dans un autre ne passe pas pour lui.
listed_missing() { sed -n 's/^  - \(.*\) (ruleset \(.*\))$/\1:\2/p' "$TMP/out" | sort -u; }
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
if [ "$code" -eq 0 ] && ruleset_written 'main ' && ruleset_written 'develop ' && ruleset_written 'tags '; then
  pass "tous présents : code 0, les trois rulesets sont écrits"
else
  fail "tous présents : code 0, les trois rulesets sont écrits" "code $code : $(head -c 400 "$TMP/out")"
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

# --- 1 ter. sans --repo : le dépôt courant, rendu par `gh repo view`, sert aux deux ------
repo_arg=""
run_case "$TMP/all.yml" FAKE_REPO_VIEW=un/courant
current_get="repos/un/courant/contents/.github/workflows/pipeline.yml?ref=develop"
if [ "$code" -eq 0 ] && gh_called "repo view" && grep -qF -- "$current_get" "$LOGS/gh.log" \
   && ! grep -qF 'faux/depot' "$LOGS/gh.log" && ! grep -qF 'repos//' "$LOGS/gh.log" && gh_called "-X PATCH repos/un/courant" && writes_seen; then
  pass "sans --repo : la lecture vise repos/un/courant/contents/...?ref=develop, les écritures aussi"
else
  fail "sans --repo : lecture et écritures sur le dépôt rendu par gh repo view" "code $code : $(head -c 600 "$LOGS/gh.log")"
fi

# --- 1 quater. sans --repo, dépôt courant introuvable : arrêt (3) avant toute écriture -----
for variant in "FAKE_REPO_VIEW=" "FAKE_REPO_VIEW_FAIL=1"; do
  run_case "$TMP/all.yml" "$variant"
  if [ "$code" -eq 3 ] && out_has "dépôt courant" && [ "$(gh_calls)" -eq 1 ] && ! writes_seen && ! grep -qF 'contents' "$LOGS/gh.log"; then
    pass "sans --repo, $variant : code 3, message clair, gh repo view est le seul appel, aucune lecture ni écriture"
  else
    fail "sans --repo, $variant : code 3, message clair, aucun appel d'écriture" "code $code : $(head -c 400 "$TMP/out") | $(head -c 300 "$LOGS/gh.log" 2>/dev/null)"
  fi
done
repo_arg=faux/depot

# --- 2. un check de develop absent : arrêt avant toute écriture -----------------
name_list=(); while IFS= read -r line; do name_list+=("$line"); done < <(printf '%s\n' $develop_checks | grep -vx -- "$last_develop")
kept=("${name_list[@]}")
# shellcheck disable=SC2086
workflow "$TMP/no-develop-check.yml" $main_checks "${kept[@]}"
run_case "$TMP/no-develop-check.yml"
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "$last_develop")" ] && out_has "Expected"; then
  pass "check de develop absent : code 4, le message nomme « $last_develop » seul et dit pourquoi"
else
  fail "check de develop absent : code 4, nom exact et raison dans le message" "code $code : $(head -c 400 "$TMP/out")"
fi
if ! ruleset_written 'develop ' && ruleset_written 'main '; then
  pass "check de develop absent : le ruleset develop n'est pas écrit, le ruleset main l'est"
else
  fail "check de develop absent : seul le ruleset develop est sauté" "$(cat "$LOGS/gh.stdin" 2>/dev/null || echo vide)"
fi
if out_has "NON appliqué : le ruleset develop (étape c)" && ! out_has "ruleset main (étape b)" && ! out_has "rulesets main et develop"; then
  pass "check de develop absent : le message dit que seul le ruleset develop n'est pas appliqué"
else
  fail "check de develop absent : le message nomme le seul ruleset develop" "$(tail -n 12 "$TMP/out")"
fi
if gh_called 'secret list --repo faux/depot --env production' && gh_called 'repos/faux/depot/keys' && gh_called '--app dependabot'; then
  pass "check de develop absent : les étapes de lecture (g, k, l) se déroulent"
else
  fail "check de develop absent : les étapes de lecture (g, k, l) se déroulent" "$(cat "$LOGS/gh.log")"
fi
if ruleset_written 'tags '; then
  pass "check de develop absent : le ruleset des tags v*, sans rapport avec les checks, est écrit"
else
  fail "check de develop absent : le ruleset des tags v* est écrit" "$(cat "$LOGS/gh.stdin" 2>/dev/null || echo vide)"
fi
# Jamais un succès silencieux : le message est répété à la fin de la sortie.
missing_line="  - $last_develop (ruleset develop)"
# Lu sur la SORTIE STANDARD seule (`> log.txt` ne doit pas perdre la garde), comme les
# étapes ; l'erreur standard est vide : seuls les messages d'erreur fatale (3) y vont.
if [ "$(grep -cxF -- "$missing_line" "$TMP/stdout")" -eq 2 ] && [ "$(tail -n 8 "$TMP/stdout" | grep -cxF -- "$missing_line")" -eq 1 ] \
   && tail -n 1 "$TMP/stdout" | grep -qF "Relancer"; then
  pass "check de develop absent : le message des manquants est répété à la fin de la sortie standard"
else
  fail "check de develop absent : le message des manquants est répété à la fin de la sortie standard" "stdout : $(tail -n 12 "$TMP/stdout")"
fi
if grep -qF "Terminé, SAUF le ruleset develop (étape c), non appliqué(s)." "$TMP/stdout" && [ ! -s "$TMP/stderr" ]; then
  pass "check de develop absent : « Terminé, SAUF… » sur la sortie standard, rien sur l'erreur standard"
else
  fail "check de develop absent : « Terminé, SAUF… » sur la sortie standard, erreur standard vide" "stdout : $(tail -n 12 "$TMP/stdout") | stderr : $(head -c 300 "$TMP/stderr")"
fi
if out_has "fusion" && out_has "develop"; then
  pass "check de develop absent : le message dit quand relancer (après la fusion dans develop)"
else
  fail "check de develop absent : le message dit quand relancer" "$(head -c 400 "$TMP/out")"
fi

# --- 3. un check de main absent (main est jugé contre le même fichier) ----------
name_list=(); while IFS= read -r line; do name_list+=("$line"); done < <(printf '%s\n' $main_checks | grep -vx -- "$first_main")
kept=("${name_list[@]}")
# shellcheck disable=SC2086
workflow "$TMP/no-main-check.yml" "${kept[@]}" $develop_checks
run_case "$TMP/no-main-check.yml"
# Seul un check de main manque : les checks de develop sont tous là.
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "$first_main")" ] \
   && ! ruleset_written 'main ' && ruleset_written 'develop ' && ruleset_written 'tags '; then
  pass "check de main absent : code 4, le message nomme « $first_main » seul, le ruleset main est sauté, develop et tags sont écrits"
else
  fail "check de main absent : code 4, nom exact, seul le ruleset main est sauté" "code $code : $(head -c 400 "$TMP/out") | $(cat "$LOGS/gh.stdin" 2>/dev/null || echo vide)"
fi
if out_has "NON appliqué : le ruleset main (étape b)" && ! out_has "ruleset develop (étape c)" && ! out_has "rulesets main et develop"; then
  pass "check de main absent : le message dit que seul le ruleset main n'est pas appliqué"
else
  fail "check de main absent : le message nomme le seul ruleset main" "$(tail -n 12 "$TMP/out")"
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
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "${two_removed[@]}")" ] \
   && ! ruleset_written 'develop ' && ruleset_written 'main '; then
  pass "plusieurs manquants (develop) : exactement « ${two_removed[*]} », seul le ruleset develop est sauté"
else
  fail "plusieurs manquants (develop) : exactement les deux retirés, ruleset develop sauté seul" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 4 bis. un manquant dans chaque tableau : les deux rulesets sont sautés ------------
name_list=(); while IFS= read -r line; do name_list+=("$line"); done < <(printf '%s\n' $main_checks | grep -vx -- "$first_main")
kept_main=("${name_list[@]}")
name_list=(); while IFS= read -r line; do name_list+=("$line"); done < <(printf '%s\n' $develop_checks | grep -vx -- "$last_develop")
kept_develop=("${name_list[@]}")
workflow "$TMP/both-missing.yml" "${kept_main[@]}" "${kept_develop[@]}"
run_case "$TMP/both-missing.yml"
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "$first_main" "$last_develop")" ] \
   && ! checks_rulesets_written && ruleset_written 'tags ' \
   && out_has "NON appliqué : les rulesets main et develop (étapes b et c)"; then
  pass "un manquant dans chaque tableau : code 4, ni main ni develop écrit, le message nomme les deux"
else
  fail "un manquant dans chaque tableau : code 4, les deux rulesets sautés" "code $code : $(head -c 500 "$TMP/out")"
fi

# --- 4 ter. une étape postérieure échoue alors qu'un check manque ---------------------
# set -e fait sortir le script avec le code de gh : sans le trap EXIT, ni « SAUF »
# ni la liste des manquants. Le code de l'échec (7 ici) est CONSERVÉ : le message le dit.
run_case "$TMP/no-develop-check.yml" FAKE_GH_FAIL_ON="-X PUT repos/faux/depot/vulnerability-alerts" FAKE_GH_FAIL_CODE=7
if [ "$code" -eq 7 ] && ! grep -qF "Terminé" "$TMP/stdout" \
   && [ "$(grep -cxF -- "$missing_line" "$TMP/out")" -eq 2 ] && [ "$(grep -cxF -- "$missing_line" "$TMP/stdout")" -eq 2 ] \
   && ! grep -qF "INTERROMPU" "$TMP/stderr" && ! grep -qF "NON appliqué" "$TMP/stderr" \
   && grep -qF "INTERROMPU" "$TMP/stdout" && grep -qF "NON appliqué : le ruleset develop (étape c)" "$TMP/stdout" \
   && grep -qF "code 7" "$TMP/stdout" && grep -qF "pas la sortie 4" "$TMP/stdout"; then
  pass "étape h en échec avec un check manquant : code 7 conservé, manquants et ruleset non appliqué réimprimés sur stdout"
else
  fail "étape h en échec avec un check manquant : code 7, manquants réimprimés" "code $code : $(tail -n 14 "$TMP/stdout")"
fi
if ruleset_written 'main ' && ! ruleset_written 'develop ' && ! gh_called 'private-vulnerability-reporting'; then
  pass "étape h en échec : le script s'est bien arrêté là (ruleset main écrit, develop non, étape i jamais atteinte)"
else
  fail "étape h en échec : arrêt à l'étape h" "$(cat "$LOGS/gh.log")"
fi
# Sans check manquant, le même échec sort avec son code, sans message de garde.
run_case "$TMP/all.yml" FAKE_GH_FAIL_ON="-X PUT repos/faux/depot/vulnerability-alerts" FAKE_GH_FAIL_CODE=7
if [ "$code" -eq 7 ] && ! grep -qF "INTERROMPU" "$TMP/out" && ! grep -qF "NON appliqué" "$TMP/out"; then
  pass "étape h en échec, tous les checks présents : code 7, aucun message de garde"
else
  fail "étape h en échec, tous les checks présents : code 7, aucun message de garde" "code $code : $(tail -n 8 "$TMP/out")"
fi

# --- 5. un nom qui n'est ni une clé de job à 2 espaces : pas un job --------------
{
  cat "$TMP/no-develop-check.yml"
  printf '  autre-job:\n    needs: [%s]\n    steps:\n      # %s:\n      - run: echo "%s:"\n    %s:\n' \
    "$last_develop" "$last_develop" "$last_develop" "$last_develop"
} >"$TMP/decoy.yml"
run_case "$TMP/decoy.yml"
if [ "$code" -eq 4 ] && out_has "$last_develop" && ! ruleset_written 'develop '; then
  pass "nom cité en needs, en commentaire ou en clé à 4 espaces : toujours absent"
else
  fail "nom cité en needs, en commentaire ou en clé à 4 espaces : toujours absent" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 5 bis. un workflow en CRLF : le \r de fin de ligne n'est pas dans le nom du job ----
awk '{ printf "%s\r\n", $0 }' "$TMP/all.yml" >"$TMP/all-crlf.yml"
run_case "$TMP/all-crlf.yml"
if [ "$code" -eq 0 ] && writes_seen; then
  pass "workflow en CRLF, tous présents : code 0, les écritures partent"
else
  fail "workflow en CRLF, tous présents : code 0" "code $code : $(head -c 400 "$TMP/out")"
fi
awk '{ printf "%s\r\n", $0 }' "$TMP/no-develop-check.yml" >"$TMP/no-develop-check-crlf.yml"
run_case "$TMP/no-develop-check-crlf.yml"
if [ "$code" -eq 4 ] && [ "$(listed_missing)" = "$(expected_missing "$last_develop")" ]; then
  pass "workflow en CRLF, un check absent : code 4, seul « $last_develop » est nommé"
else
  fail "workflow en CRLF, un check absent : code 4, seul le manquant est nommé" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 6. lecture par l'API en échec : arrêt, statut 3, aucune écriture --------------
run_case "$TMP/all.yml" FAKE_GH_CONTENT_FAIL=1
if [ "$code" -eq 3 ] && grep -qF "a échoué" "$TMP/stderr" && [ ! -s "$TMP/stdout" ] && ! out_has "Expected" && [ "$(gh_calls)" -eq 1 ] && ! writes_seen && no_git; then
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
if [ "$code" -eq 4 ] && ! ruleset_written 'develop '; then
  pass "aucune variable d'environnement ne contourne la garde"
else
  fail "aucune variable d'environnement ne contourne la garde" "code $code : $(head -c 400 "$TMP/out")"
fi

# --- 10. --help : l'aide s'arrête au bloc de commentaires d'en-tête --------------------
# Sans le repère « Usage », l'aide ne doit pas dérouler le code du script.
help_out=$(bash "$SCRIPT" --help); help_code=$?
if [ "$help_code" -eq 0 ] && [ "$(printf '%s\n' "$help_out" | tail -n 1 | cut -c1-8)" = "Usage : " ] \
   && ! printf '%s\n' "$help_out" | grep -qF "set -euo pipefail"; then
  pass "--help : code 0, l'aide se termine sur la ligne « Usage », sans code"
else
  fail "--help : code 0, l'aide se termine sur la ligne « Usage »" "code $help_code : $(printf '%s\n' "$help_out" | tail -n 3)"
fi
grep -v '^# Usage :' "$SCRIPT" >"$TMP/no-usage.sh"
help_out=$(bash "$TMP/no-usage.sh" --help); help_code=$?
if [ "$help_code" -eq 0 ] && ! printf '%s\n' "$help_out" | grep -qF "set -euo pipefail" \
   && [ "$(printf '%s\n' "$help_out" | wc -l)" -lt "$(wc -l <"$SCRIPT")" ]; then
  pass "--help sans repère « Usage » : seul l'en-tête est imprimé, pas le script entier"
else
  fail "--help sans repère « Usage » : seul l'en-tête est imprimé" "code $help_code : $(printf '%s\n' "$help_out" | wc -l) ligne(s)"
fi

if [ "$failures" -gt 0 ]; then
  printf '\n%d échec(s)\n' "$failures"
  exit 1
fi
printf '\nTous les cas passent.\n'
