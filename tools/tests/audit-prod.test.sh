#!/usr/bin/env bash
#
# audit-prod.test.sh
# ---------------------------------------------------------------------------
# Test hors ligne de ce que tools/audit-prod.sh fait de ses bibliothèques et de
# sa Basic Auth (#748, R62 ; constats C6-7 et C6-8). Pas de test de ses
# vérifications : elles se mesurent contre un site réel (job audit-preprod).
#
# Aucun appel réseau : `dig`, `curl` et `openssl` sont des faux, placés en tête
# du PATH, qui notent leur appel dans $FAKE_CALLS puis échouent sans rien dire.
# Le script, copié dans $TMP/tools/ avec ses bibliothèques, court donc jusqu'au
# bout (sortie 1 : tous ses contrôles échouent) sans rien joindre.
#
# Usage :  tools/tests/audit-prod.test.sh
# ---------------------------------------------------------------------------
set -euo pipefail

TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

failures=0
pass()  { printf '  ok   %s\n' "$1"; }
fail()  { printf '  FAIL %s\n       %s\n' "$1" "$2"; failures=$((failures + 1)); }

# run_case (check_no_child_sees_basic_auth, check_finds_library_under_cdpath, check_root_script_dir_is_slash,
# check_hollow_basic_auth_values), write_env_noting : les cas et les faux communs aux smokes et à l'audit.
# shellcheck source=tools/tests/lib/smoke-cases.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/smoke-cases.sh"

# Les faux : ils notent « <nom> <arguments> » et échouent (sortie 7 pour curl,
# comme une connexion refusée ; 1 pour les autres), sans sortie.
# Une exception pour curl : si FAKE_CURL_HTTP_CODE_FOR_WWW est posée, un appel
# `-w '%{http_code}'` sur une URL https://www. rend ce code sur stdout (sortie 0),
# la réponse d'un hôte qui exige la Basic Auth (401) ou non.
# Les trois faux notent aussi leur environnement, sous une ligne `== <nom>`, dans le fichier que nomme $FAKE_TOOL_ENV quand il est
# posé (St15-25) : ils passent avant ceux de write_env_noting dans le PATH, et curl, qui porte le `-K`, est le fils qui compte.
mkdir -p "$TMP/bin"
for fake in dig openssl; do
  cat > "$TMP/bin/$fake" <<FAKE
#!/usr/bin/env bash
printf '%s %s\n' "$fake" "\$*" >> "\$FAKE_CALLS"
[ -z "\${FAKE_TOOL_ENV:-}" ] || { echo '== $fake'; env; } >> "\$FAKE_TOOL_ENV"
exit 1
FAKE
  chmod +x "$TMP/bin/$fake"
done
cat > "$TMP/bin/curl" <<'FAKE'
#!/usr/bin/env bash
printf '%s %s\n' curl "$*" >> "$FAKE_CALLS"
[ -z "${FAKE_TOOL_ENV:-}" ] || { echo '== curl'; env; } >> "$FAKE_TOOL_ENV"
# Les mêmes arguments, un par champ (séparés par U+001F, un argument peut porter des blancs), pour juger chaque élément.
printf '%s\x1f' "$@" >> "$FAKE_CALLS.argv"
printf '\n' >> "$FAKE_CALLS.argv"
# FAKE_CURL_RESPONSES : un fichier de lignes `URL|CODE|REDIRECT|EN-TÊTE`. Pour une URL listée (la dernière du appel), le faux écrit
# `HTTP/2 CODE` puis l'en-tête sur la cible de `-D` (`-` : la sortie standard), remplace `%{http_code}` et `%{redirect_url}` dans la
# valeur de `-w` (et `%{content_type}`) et sort 0 (`@@` dans l'en-tête : plusieurs lignes ; `URL#H` : l'appel porte `-H`). Un
# `X-Fake-Body` va sur la cible de `-o` ; sans `-o`, sur la sortie standard, après les en-têtes si `-D -`, seul sinon, avant la
# valeur de `-w` (la page d'accueil, security.txt et les métadonnées OAuth le lisent ainsi). Une URL absente garde le comportement d'avant (sortie 7, comme une connexion refusée).
if [ -n "${FAKE_CURL_RESPONSES:-}" ]; then
  while IFS='|' read -r r_url r_code r_redirect r_header; do
    # Un appel qui porte `-H` (la sonde du défi Bearer) se cherche sous `URL#H` : la même URL rend autre chose avec et sans en-tête.
    want="${!#}"
    for arg in "$@"; do [ "$arg" = "-H" ] && { want+="#H"; break; }; done
    [ "$r_url" = "$want" ] || continue
    r_header="${r_header//@@/$'\r\n'}"
    # `<RS>` : un U+001E dans une valeur d'en-tête (S6-N : un en-tête renvoyé en écho peut en porter un).
    r_header="${r_header//<RS>/$'\036'}"
    # `X-Fake-Body-Raw: <spec>` : corps écrit tel quel par `printf %b` (CR, NUL, sauts de ligne, sans saut final ajouté) ;
    # `X-Fake-Body-Big: <N>` : N octets `x` (un gros corps). Comme `X-Fake-Body:`, ces lignes ne sont pas des en-têtes.
    raw_body="" has_raw=0 big_n="" has_big=0
    for fake_key in Body-Raw Body-Big; do
      [[ "$r_header" == *"X-Fake-$fake_key: "* ]] || continue
      fake_val="${r_header#*"X-Fake-$fake_key: "}"
      fake_val="${fake_val%%$'\r\n'*}"
      r_header="${r_header/"X-Fake-$fake_key: $fake_val"/}"
      r_header="$(printf '%s' "$r_header" | sed -e '/^\r\{0,1\}$/d')"
      if [ "$fake_key" = Body-Raw ]; then has_raw=1 raw_body="$fake_val"; else has_big=1 big_n="$fake_val"; fi
    done
    # Une ligne `X-Fake-Body: <texte>` n'est pas un en-tête : c'est le corps, écrit (avec un saut de ligne final, comme nginx) sur la cible de `-o`.
    fake_body="" has_fake_body=0
    if [[ "$r_header" == *"X-Fake-Body: "* ]]; then
      has_fake_body=1
      fake_body="${r_header#*X-Fake-Body: }"
      fake_body="${fake_body%%$'\r\n'*}"
      r_header="$(printf '%s' "$r_header" | sed -e 's/X-Fake-Body: [^\r]*//' -e '/^\r\{0,1\}$/d')"
    fi
    dump_target="" write_format="" body_target=""
    args=("$@")
    for ((i = 0; i < ${#args[@]} - 1; i++)); do
      case "${args[$i]}" in -D) dump_target="${args[$((i + 1))]}" ;; -o) body_target="${args[$((i + 1))]}" ;; -w) write_format="${args[$((i + 1))]}" ;; esac
    done
    dump="HTTP/2 $r_code"$'\r\n'
    [ -z "$r_header" ] || dump+="$r_header"$'\r\n'
    if [ "$dump_target" = "-" ]; then
      printf '%s' "$dump"
      # Sans `-o`, curl écrit le corps sur la sortie standard, après une ligne vide qui clôt les en-têtes.
      [ "$has_fake_body" = 1 ] && [ -z "$body_target" ] && printf '\r\n%s\n' "$fake_body"
      [ "$has_raw" = 1 ] && { printf '\r\n'; printf '%b' "$raw_body"; }
      [ "$has_big" = 1 ] && { printf '\r\n'; head -c "$big_n" /dev/zero | tr '\0' x; }
    elif [ -n "$dump_target" ]; then printf '%s' "$dump" > "$dump_target"; fi
    if [ "$has_fake_body" = 1 ] && [ -n "$body_target" ] && [ "$body_target" != /dev/null ]; then printf '%s\n' "$fake_body" > "$body_target"; fi
    # Sans `-o` ni `-D -`, curl écrit le corps seul sur la sortie standard, avant la valeur de `-w` (la page d'accueil brute, le corps
    # de security.txt, les métadonnées OAuth).
    if [ "$has_fake_body" = 1 ] && [ -z "$body_target" ] && [ "$dump_target" != "-" ]; then printf '%s\n' "$fake_body"; fi
    # De même pour un corps brut (un octet nul dans les métadonnées OAuth) ou un gros corps.
    if [ "$has_raw" = 1 ] && [ -z "$body_target" ] && [ "$dump_target" != "-" ]; then printf '%b' "$raw_body"; fi
    if [ "$has_big" = 1 ] && [ -z "$body_target" ] && [ "$dump_target" != "-" ]; then head -c "$big_n" /dev/zero | tr '\0' x; fi
    # `%{content_type}` : la valeur du dernier en-tête Content-Type de la réponse, vide sans lui, comme curl.
    r_type="$(printf '%s\n' "${r_header//$'\r'/}" | sed -n 's/^[Cc]ontent-[Tt]ype:[[:space:]]*//p' | tail -1)"
    write_format="${write_format//%\{http_code\}/$r_code}"
    write_format="${write_format//%\{redirect_url\}/$r_redirect}"
    write_format="${write_format//%\{content_type\}/$r_type}"
    [ -z "$write_format" ] || printf '%b' "$write_format"
    exit 0
  done < "$FAKE_CURL_RESPONSES"
fi
if [ -n "${FAKE_CURL_HTTP_CODE_FOR_WWW:-}" ] && [[ "$*" == *'%{http_code}'* ]] && [[ "${!#}" == https://www.* ]]; then
  printf '%s' "$FAKE_CURL_HTTP_CODE_FOR_WWW"
  exit 0
fi
exit 7
FAKE
chmod +x "$TMP/bin/curl"

# copy_tools <nom> <invalide|réelle> : une copie de tools/ où smoke-http.sh est soit la
# vraie bibliothèque, soit un fichier à erreur de syntaxe.
copy_tools() {
  local dir="$TMP/$1"
  mkdir -p "$dir/tools/lib"
  cp "$TOOLS/audit-prod.sh" "$dir/tools/"
  cp "$TOOLS/lib/security-headers.sh" "$TOOLS/lib/tls-certificate.sh" "$dir/tools/lib/"
  if [ "$2" = invalide ]; then
    printf 'if then\n' > "$dir/tools/lib/smoke-http.sh"
  else
    cp "$TOOLS/lib/smoke-http.sh" "$dir/tools/lib/"
  fi
}

# run_audit <nom> [préfixe de commande…] : lance la copie $TMP/<nom>/tools/audit-prod.sh contre un domaine
# qui n'existe pas, derrière le préfixe s'il y en a un (`bash -x`) ; $rc, $TMP/<nom>.calls, $TMP/<nom>.out,
# $TMP/<nom>.err. LC_ALL=C : bash dit « syntax error » en anglais quelle que soit la langue du poste. TMPDIR
# est confiné pour voir ce que le script laisse derrière lui. RUN_SCRIPT, s'il est posé, remplace le chemin de la
# copie (le cas du CDPATH, qui lance `tools/audit-prod.sh` depuis le dossier de la copie). run_traced <nom> : le
# même, sous `bash -x`. Les lanceurs des cas qui lancent l'audit (CASE_RUNNER, smoke-cases.sh) rendent $rc.
run_audit() {
  local name="$1"
  shift
  : > "$TMP/$name.calls"
  : > "$TMP/$name.calls.argv"
  mkdir -p "$TMP/$name.tmpdir"
  set +e
  LC_ALL=C FAKE_CALLS="$TMP/$name.calls" TMPDIR="$TMP/$name.tmpdir" PATH="$TMP/bin:$PATH" \
    "$@" "${RUN_SCRIPT:-$TMP/$name/tools/audit-prod.sh}" "${AUDIT_TEST_DOMAIN-example.invalid}" >"$TMP/$name.out" 2>"$TMP/$name.err"
  rc=$?
  set -e
}
run_traced() { run_audit "$1" bash -x; }
run_nominal() { run_audit "$1"; return "$rc"; }
run_hollow() { run_traced "$1"; return "$rc"; }

# --- C6-7 : sans AUDIT_BASIC_AUTH, la bibliothèque de la Basic Auth n'est pas
# sourcée du tout : une smoke-http.sh invalide ne change rien à l'audit (il court
# jusqu'au bout, sortie 1 par ses propres échecs, jamais 2 ni l'erreur de bash).
copy_tools sansauth invalide
run_audit sansauth
if [ "$rc" -eq 1 ] && ! grep -q 'syntax error' "$TMP/sansauth.err" && ! grep -q 'bibliothèque' "$TMP/sansauth.err" \
   && [ -s "$TMP/sansauth.calls" ]; then
  pass "sans AUDIT_BASIC_AUTH, une smoke-http.sh invalide n'est pas sourcée : l'audit court (sortie 1)"
else
  fail "sans AUDIT_BASIC_AUTH" "rc=$rc ; err : $(cat "$TMP/sansauth.err")"
fi

# --- C6-7 : avec AUDIT_BASIC_AUTH, la même bibliothèque invalide arrête le script
# avant toute requête, en le disant (« introuvable ou invalide ») et avec l'erreur
# de bash.
copy_tools avecauth invalide
invalid_lib_auth="$(generated_basic_auth)"
AUDIT_BASIC_AUTH="$invalid_lib_auth" run_audit avecauth
if [ "$rc" -eq 2 ] && grep -q 'introuvable ou invalide : tools/lib/smoke-http.sh' "$TMP/avecauth.err" \
   && grep -q 'syntax error' "$TMP/avecauth.err" && [ ! -s "$TMP/avecauth.calls" ]; then
  pass "avec AUDIT_BASIC_AUTH, une smoke-http.sh invalide → sortie 2, « introuvable ou invalide », erreur de bash, aucune requête"
else
  # Le stderr et les appels se montrent sans la valeur générée (C18-8, R225).
  fail "bibliothèque invalide avec AUDIT_BASIC_AUTH" "rc=$rc ; err : $(lines_without_values "$TMP/avecauth.err" "$invalid_lib_auth") ; \
appels : $(lines_without_values "$TMP/avecauth.calls" "$invalid_lib_auth")"
fi
unset invalid_lib_auth

# --- C6-7 : les deux autres bibliothèques disent aussi « invalide », l'erreur
# de bash visible.
for lib in security-headers tls-certificate; do
  copy_tools "lib-$lib" reelle
  printf 'if then\n' > "$TMP/lib-$lib/tools/lib/$lib.sh"
  run_audit "lib-$lib"
  if [ "$rc" -eq 2 ] && grep -q "introuvable ou invalide : tools/lib/$lib.sh" "$TMP/lib-$lib.err" \
     && grep -q 'syntax error' "$TMP/lib-$lib.err"; then
    pass "$lib.sh invalide → sortie 2, « introuvable ou invalide », erreur de bash"
  else
    fail "$lib.sh invalide" "rc=$rc ; err : $(cat "$TMP/lib-$lib.err")"
  fi
done

# --- Un retour à la ligne dans AUDIT_BASIC_AUTH : sortie 2 avant toute requête,
# valeur jamais citée.
copy_tools newline reelle
AUDIT_BASIC_AUTH=$'u:p\nurl = "x"' run_audit newline
if [ "$rc" -eq 2 ] && grep -q 'AUDIT_BASIC_AUTH contient un retour à la ligne' "$TMP/newline.err" \
   && [ ! -s "$TMP/newline.calls" ] && ! grep -qF 'url = ' "$TMP/newline.out" "$TMP/newline.err"; then
  pass "AUDIT_BASIC_AUTH avec un retour à la ligne → sortie 2, aucune requête, valeur jamais citée"
else
  fail "retour à la ligne" "rc=$rc ; err : $(cat -A "$TMP/newline.err")"
fi

# --- C6-8 : le fichier -K ne survit pas au script, et la Basic Auth n'apparaît
# jamais dans les arguments d'un appel.
copy_tools nominal reelle
nominal_auth="$(generated_basic_auth)"
AUDIT_BASIC_AUTH="$nominal_auth" run_audit nominal
if grep -q 'curl .*-K ' "$TMP/nominal.calls" && ! values_found_in "$nominal_auth" -- "$TMP/nominal.calls"; then
  pass "Basic Auth : curl reçoit -K <fichier>, jamais la valeur"
else
  # Les appels se montrent sans la valeur, avec le nombre de ceux qui la portent (C18-8, R225).
  fail "Basic Auth en argument" "appels sans la valeur : $(lines_without_values "$TMP/nominal.calls" "$nominal_auth" | head -3) ; \
appels qui la portent : $(lines_with_values "$TMP/nominal.calls" "$nominal_auth" | wc -l)"
fi
if [ -z "$(ls -A "$TMP/nominal.tmpdir")" ]; then
  pass "le fichier -K est supprimé à la sortie"
else
  fail "fichier -K laissé" "$(ls -A "$TMP/nominal.tmpdir")"
fi

# --- D2 de la quatorzième relecture : aucun processus fils ne voit la variable. Les faux `dirname`, `mktemp`, `date`, `openssl`
# et `rm` de write_env_noting (que le cas écrit) notent leur environnement, ceux de $TMP/bin (`dig`, `openssl`, `curl`, plus haut)
# aussi, et ces derniers passent avant eux dans le PATH (run_audit les met en tête) : le fichier nomme donc `openssl` par le faux de
# $TMP/bin. L'audit retire la variable (smoke_use_auth_config) avant d'en lancer un ; le témoin commun lit le fichier, non vide.
copy_tools witness reelle
run_case check_no_child_sees_basic_auth \
  "audit : aucun processus fils (dirname, mktemp, date, openssl, rm) ne reçoit la Basic Auth" - \
  CASE_RUNNER=run_nominal CASE_ENV_FILE="$TMP/witness-env.txt" CASE_EXPECTED_RC=1
# St15-25 : le témoin voit aussi curl, le fils qui compte (il porte le `-K`). Sans cette ligne, le fichier ne nommerait pas l'outil
# qui reçoit l'identifiant, et un vert ne dirait rien de lui.
if grep -q '^== curl$' "$TMP/witness-env.txt"; then
  pass "audit : le témoin des fils a noté l'environnement de curl"
else
  fail "audit : témoin sans curl" "outils notés : $(grep '^== ' "$TMP/witness-env.txt" | sort -u | tr '\n' ' ')"
fi

# --- R182 (Q2, CR15-3) : la limite du nom invalide. Un nom que la bibliothèque refuse rend 2 avant la lecture : la variable n'est
# pas retirée du shell, et c'est le seul chemin où elle reste exportée. Aucun script du dépôt ne l'atteint (la première garde de
# smoke-http.test.sh impose l'appel littéral), et ce cas prouve ce qui en fait une limite et non un trou : sur ce chemin le `trap`
# de l'audit ne lance aucun processus (`smoke_cleanup` n'a rien à retirer, donc pas de `rm`), si bien qu'aucun fils ne voit la
# variable. Une copie de l'audit dont l'appel porte un nom invalide, lancée avec le témoin commun : sortie 2, aucune ligne `== rm`.
write_env_noting "$TMP/badname-bin" dirname mktemp date openssl rm
: > "$TMP/badname-env.txt"
copy_tools badname reelle
sed -i 's/smoke_use_auth_config AUDIT_BASIC_AUTH ||/smoke_use_auth_config AUDIT-BASIC ||/' "$TMP/badname/tools/audit-prod.sh"
FAKE_TOOL_ENV="$TMP/badname-env.txt" PATH="$TMP/badname-bin:$PATH" AUDIT_BASIC_AUTH="$(generated_basic_auth)" run_audit badname
if [ "$(grep -c 'smoke_use_auth_config AUDIT-BASIC ||' "$TMP/badname/tools/audit-prod.sh")" -eq 1 ] && [ "$rc" -eq 2 ] \
   && grep -q '^_smoke_write_auth_config : nom de variable invalide' "$TMP/badname.err" && [ ! -s "$TMP/badname.calls" ] \
   && ! grep -q '^== ' "$TMP/badname-env.txt"; then
  pass "audit : un nom invalide rend 2 et le trap ne lance aucun processus (aucun faux outil noté, rm compris)"
else
  fail "audit : nom invalide" \
    "rc=$rc ; err : $(cat -A "$TMP/badname.err") ; outils lancés : $(grep '^== ' "$TMP/badname-env.txt" | tr '\n' ' ')"
fi

# --- C14-11 : un CDPATH piégé et un chemin relatif (check_finds_library_under_cdpath) : le cas lance `tools/audit-prod.sh` depuis
# le dossier de la copie, avec une Basic Auth (sans elle, l'audit ne lit pas la bibliothèque).
copy_tools cdpath reelle
run_case check_finds_library_under_cdpath \
  "audit : CDPATH posé et chemin relatif, l'audit trouve ses bibliothèques (sortie 1 par ses propres échecs)" - \
  CASE_RUNNER=run_nominal CASE_SCRIPT="$TMP/cdpath/tools/audit-prod.sh" CASE_ERR="$TMP/cdpath.err" CASE_CALLS="$TMP/cdpath.calls" \
  CASE_EXPECTED_RC=1
# Sp15-22 : un script à la racine (check_root_script_dir_is_slash).
run_case check_root_script_dir_is_slash "audit : un script à la racine lit « / » comme dossier de sa bibliothèque" - \
  CASE_SCRIPT="$TOOLS/audit-prod.sh"

# --- C7-8 : le fichier -K naît dans un dossier privé propre à la bibliothèque, sous
# TMPDIR (pas directement dedans), et ce dossier disparaît à la sortie : aucun
# répertoire de la bibliothèque n'est laissé dans TMPDIR.
k_path="$(grep -o -- '-K [^ ]*' "$TMP/nominal.calls" | head -1 | cut -d' ' -f2)"
if [ -n "$k_path" ] && [ "$(dirname "$(dirname "$k_path")")" = "$TMP/nominal.tmpdir" ] && [ -z "$(ls -A "$TMP/nominal.tmpdir")" ]; then
  pass "le fichier -K vivait dans un dossier privé sous TMPDIR, et aucun répertoire n'y reste après la sortie"
else
  fail "dossier privé de la Basic Auth" "chemin -K : ${k_path:-absent} ; TMPDIR : $(ls -A "$TMP/nominal.tmpdir")"
fi

# --- #750 : curl envoie `Authorization: Basic` dès la première requête, quel que soit le
# schéma. Un appel http:// qui porte `-K <fichier d'identifiants>` met l'identifiant de la
# préprod en clair sur le réseau ; les sondes de redirection (section 3) partent donc sans
# Basic Auth, et seuls les appels https:// vers l'apex la portent. Lu sur les appels du run
# `nominal` (curl d'abord, l'URL en dernier argument).
# url_calls <nom> <préfixe d'URL> : les appels curl dont l'URL commence par le préfixe.
url_calls() {
  local line
  while IFS= read -r line; do
    case "$line" in
      "curl "*) case "${line##* }" in "$2"*) printf '%s\n' "$line" ;; esac ;;
    esac
  done < "$TMP/$1.calls"
}
has_k() { grep -qE -- '(^| )-K( |$)'; }

http_calls="$(url_calls nominal 'http://')"
if [ -z "$http_calls" ]; then
  fail "aucun appel http:// ne porte -K" "aucun appel http:// noté : le cas ne prouverait rien"
elif has_k <<< "$http_calls"; then
  fail "aucun appel http:// ne porte -K" "la Basic Auth part en clair : ${http_calls//$'\n'/ | }"
else
  pass "aucun appel http:// ne porte -K"
fi

www_calls="$(url_calls nominal 'https://www.example.invalid')"
if [ -z "$www_calls" ]; then
  fail "la sonde de redirection https://www. part sans -K" "aucun appel https://www. noté"
elif has_k <<< "$www_calls"; then
  fail "la sonde de redirection https://www. part sans -K" "${www_calls//$'\n'/ | }"
else
  pass "la sonde de redirection https://www. part sans -K"
fi

# Les métadonnées OAuth de la section 6ter partent sans Basic Auth exprès (un client MCP les lit
# sans savoir y répondre), les sondes de la portée de la Basic Auth et des chemins machine aussi : elles sont écartées,
# tout autre appel vers l'apex porte `-K`.
apex_calls="$(url_calls nominal 'https://example.invalid')"
without_k=""
while IFS= read -r line; do
  case "${line##* }" in "https://example.invalid/.well-known/oauth-"*) continue ;; esac
  # Les sondes des chemins machine et de la portée de la Basic Auth (check_mcp_oauth_transport, check_preprod_basic_scope)
  # partent sans Basic Auth exprès : une liste fermée d'URL, jamais un préfixe.
  case "${line##* }" in
    https://example.invalid/ | https://example.invalid/fr/oauth/consent | https://example.invalid/api/oauth/authorize \
      | https://example.invalid/api/oauth/consent | https://example.invalid/api/me/mcp-connections \
      | https://example.invalid/api/login_check | https://example.invalid/api/backoffice | https://example.invalid/api/mcp/ \
      | https://example.invalid/api/oauth/token/ | https://example.invalid/api/oauth/tokenx \
      | https://example.invalid/api/oauth/revoke/ | https://example.invalid/api/oauth/revokex | https://example.invalid/api/mcpx \
      | https://example.invalid/api/oauth | https://example.invalid/api/oauth/ \
      | https://example.invalid/api/mcp | https://example.invalid/api/oauth/token | https://example.invalid/api/oauth/revoke \
      | https://example.invalid/api/backoffice/../mcp | https://example.invalid/api/backoffice/%2e%2e/mcp \
      | https://example.invalid/api/x/..%2Fmcp | https://example.invalid/api/backoffice/../oauth/token \
      | https://example.invalid/api/backoffice/%2e%2e/oauth/token | https://example.invalid/api/backoffice/../oauth/revoke \
      | https://example.invalid/api/backoffice/../../.well-known/oauth-protected-resource/api/mcp \
      | https://example.invalid/api/backoffice/%2e%2e/%2e%2e/.well-known/oauth-protected-resource/api/mcp \
      | https://example.invalid/api/./mcp | https://example.invalid/api//mcp \
      | https://example.invalid/api/backoffice/../../healthz \
      | https://example.invalid/api/backoffice/../../.well-known/oauth-authorization-server/api/oauth) continue ;;
  esac
  [ -n "$line" ] && ! has_k <<< "$line" && without_k+="$line | "
done <<< "$apex_calls"
if [ -z "$apex_calls" ]; then
  fail "chaque appel https:// vers l'apex porte -K (la préprod reste authentifiée)" "aucun appel https:// vers l'apex noté"
elif [ -n "$without_k" ]; then
  fail "chaque appel https:// vers l'apex porte -K (la préprod reste authentifiée)" "sans -K : $without_k"
else
  pass "chaque appel https:// vers l'apex porte -K (la préprod reste authentifiée)"
fi

# --- C11-2 : un appel qui porte `-K` ne suit une redirection que vers https (`--proto-redir =https`) : une
# redirection vers http:// ou un autre schéma ne recevrait jamais l'identifiant. Un appel sans `-K` (l'audit de la
# vraie prod, ou les sondes anonymes) n'a aucune raison de le porter : il ne le porte pas.
has_proto_redir() { grep -qE -- '(^| )--proto-redir =https( |$)'; }
# calls_of <nom> <avec|sans> : les appels curl d'un run qui portent (ou non) `-K`, un par ligne.
calls_of() {
  local line
  while IFS= read -r line; do
    case "$line" in "curl "*) ;; *) continue ;; esac
    if has_k <<< "$line"; then [ "$2" = avec ] && printf '%s\n' "$line"; else [ "$2" = sans ] && printf '%s\n' "$line"; fi
  done < "$TMP/$1.calls"
  return 0
}
# lacking <avec|sans> <nom> [<prédicat>] : les appels qui devraient porter l'option que lit le prédicat
# (has_proto_redir par défaut) et ne la portent pas (avec -K), ou qui la portent sans devoir (sans -K), bornés à deux
# pour un message lisible.
lacking() {
  local line count=0 reads="${3:-has_proto_redir}"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if { [ "$1" = avec ] && ! "$reads" <<< "$line"; } || { [ "$1" = sans ] && "$reads" <<< "$line"; }; then
      count=$((count + 1))
      [ "$count" -le 2 ] && printf '%s | ' "${line:0:90}"
    fi
  done <<< "$(calls_of "$2" "$1")"
  return 0
}

with_k="$(calls_of nominal avec)"
bad="$(lacking avec nominal)"
if [ -z "$with_k" ]; then
  fail "chaque appel qui porte -K porte --proto-redir =https" "aucun appel avec -K noté : le cas ne prouverait rien"
elif [ -n "$bad" ]; then
  fail "chaque appel qui porte -K porte --proto-redir =https" "sans l'option : $bad"
else
  pass "chaque appel qui porte -K porte --proto-redir =https ($(wc -l <<< "$with_k") appels)"
fi

# Le témoin : sans Basic Auth (l'audit de la vraie prod) et pour les appels anonymes d'un run authentifié.
without_k="$(calls_of sansauth sans)"$'\n'"$(calls_of nominal sans)"
bad="$(lacking sans sansauth)$(lacking sans nominal)"
if [ -z "${without_k//$'\n'/}" ]; then
  fail "aucun appel sans -K ne porte --proto-redir" "aucun appel sans -K noté : le cas ne prouverait rien"
elif [ -n "$bad" ]; then
  fail "aucun appel sans -K ne porte --proto-redir" "avec l'option : $bad"
else
  pass "aucun appel sans -K ne porte --proto-redir (avec et sans Basic Auth)"
fi

# --- D2 de la treizième relecture : `--proto-redir` ne borne que les redirections ; la première requête part du
# schéma de l'URL, que curl devine en `http://` quand elle n'en porte pas. Chaque appel qui porte `-K` porte donc
# aussi `--proto =https` (curl refuse alors toute URL qui n'est pas en https, la sienne comprise) ; un appel sans
# `-K` ne le porte pas : les sondes anonymes de la section 3 visent des URL en `http://` exprès.
has_proto() { grep -qE -- '(^| )--proto =https( |$)'; }
bad="$(lacking avec nominal has_proto)"
if [ -z "$with_k" ]; then
  fail "chaque appel qui porte -K porte --proto =https" "aucun appel avec -K noté : le cas ne prouverait rien"
elif [ -n "$bad" ]; then
  fail "chaque appel qui porte -K porte --proto =https" "sans l'option : $bad"
else
  pass "chaque appel qui porte -K porte --proto =https ($(wc -l <<< "$with_k") appels)"
fi
bad="$(lacking sans sansauth has_proto)$(lacking sans nominal has_proto)"
if [ -z "${without_k//$'\n'/}" ]; then
  fail "aucun appel sans -K ne porte --proto =https" "aucun appel sans -K noté : le cas ne prouverait rien"
elif [ -n "$bad" ]; then
  fail "aucun appel sans -K ne porte --proto =https" "avec l'option : $bad"
else
  pass "aucun appel sans -K ne porte --proto =https (avec et sans Basic Auth)"
fi

# --- R183 (C15-4 de la quinzième relecture) : un proxy d'environnement posé après la bibliothèque (elle retire ceux qu'elle trouve
# une fois) suivrait l'identifiant. Chaque appel qui porte `-K` porte donc aussi `--noproxy *` (curl 8.5.0 : `CURLOPT_NOPROXY, "*"`,
# aucun proxy, quelle que soit la variable) ; un appel sans `-K` ne le porte pas.
has_noproxy() { grep -qE -- '(^| )--noproxy \*( |$)'; }
bad="$(lacking avec nominal has_noproxy)"
if [ -z "$with_k" ]; then
  fail "chaque appel qui porte -K porte --noproxy *" "aucun appel avec -K noté : le cas ne prouverait rien"
elif [ -n "$bad" ]; then
  fail "chaque appel qui porte -K porte --noproxy *" "sans l'option : $bad"
else
  pass "chaque appel qui porte -K porte --noproxy * ($(wc -l <<< "$with_k") appels)"
fi
bad="$(lacking sans sansauth has_noproxy)$(lacking sans nominal has_noproxy)"
if [ -z "${without_k//$'\n'/}" ]; then
  fail "aucun appel sans -K ne porte --noproxy" "aucun appel sans -K noté : le cas ne prouverait rien"
elif [ -n "$bad" ]; then
  fail "aucun appel sans -K ne porte --noproxy" "avec l'option : $bad"
else
  pass "aucun appel sans -K ne porte --noproxy (avec et sans Basic Auth)"
fi

# --- R169 (D1 de la quatorzième relecture, Q6) : chaque appel de curl de l'audit commence par `-q`, sondes anonymes comprises :
# un `.curlrc` (sous `CURL_HOME`, `XDG_CONFIG_HOME` ou `HOME`) n'est lu que si `-q` n'est pas le premier argument, et un `.curlrc`
# qui porte `location-trusted` ferait suivre à l'identifiant une redirection vers n'importe quel hôte (curl 8.5.0, mesuré le
# 2026-11-01 : `CURLOPT_UNRESTRICTED_AUTH` sans `-q`, rien avec `-q` en premier, de retour avec `-q` en second). Lu sur le run
# `nominal`, un appel par ligne de `nominal.calls.argv` : `-q` d'abord, ensuite seulement des options de la liste de l'audit
# (une seule URL, en dernier) ; un appel qui porte `-K` n'a que des URL en `https://`.
# audit_call_problems <nom> : une ligne par appel qui s'écarte de cette forme, vide sinon.
# Cette liste est celle de l'audit, non celle de _smoke_option_arity : l'audit lance `curl` lui-même, sans passer par smoke_fetch,
# avec `-L`, `-o`, `-w`, `-K`, `--proto`, `--proto-redir` et `--noproxy`, que la liste de smoke_fetch n'admet pas (il pose lui-même
# `-K`, `--proto*`, `--noproxy` et `-w`, et refuse `-L` et `-o` avec la Basic Auth) : l'audit jugé par elle verrait ses appels refusés.
audit_call_problems() {
  local line index word skip rank url_count
  local -a words
  while IFS= read -r line; do
    IFS=$'\x1f' read -r -a words <<< "$line"
    if [ "${words[0]:-}" != "-q" ]; then
      printf 'sans -q en premier : %s\n' "${line//$'\x1f'/ }"
      continue
    fi
    skip=0
    url_count=0
    for index in "${!words[@]}"; do
      [ "$index" -eq 0 ] && continue
      word="${words[$index]}"
      rank=$((index + 1))
      if [ "$skip" -eq 1 ]; then skip=0; continue; fi
      case "$word" in
        -sS | -L | --path-as-is) ;;
        --connect-timeout | --max-time | -K | --proto | --proto-redir | --noproxy | -D | -o | -w | -H) skip=1 ;;
        -*) printf 'option hors de la liste, argument n° %s : %s\n' "$rank" "${line//$'\x1f'/ }" ;;
        *)
          url_count=$((url_count + 1))
          if [ "$index" -ne $((${#words[@]} - 1)) ]; then printf 'URL qui n'"'"'est pas la dernière : %s\n' "${line//$'\x1f'/ }"; fi
          if [[ "$line" == *$'\x1f-K\x1f'* && "$word" != https://* ]]; then
            printf 'URL non https:// avec -K : %s\n' "${line//$'\x1f'/ }"
          fi
          ;;
      esac
    done
    if [ "$url_count" -ne 1 ]; then printf '%s URL : %s\n' "$url_count" "${line//$'\x1f'/ }"; fi
  done < "$TMP/$1.calls.argv"
}
nominal_problems="$(audit_call_problems nominal)"
if [ ! -s "$TMP/nominal.calls.argv" ]; then
  fail "chaque appel de curl de l'audit : -q en premier, options de la liste, une URL" "aucun appel noté : le cas ne prouverait rien"
elif [ -n "$nominal_problems" ]; then
  fail "chaque appel de curl de l'audit : -q en premier, options de la liste, une URL" "$(head -3 <<< "$nominal_problems")"
else
  calls_count="$(wc -l < "$TMP/nominal.calls.argv")"
  pass "chaque appel de curl de l'audit, sondes anonymes comprises : -q d'abord, options de la liste, une URL ($calls_count appels)"
fi
sansauth_problems="$(audit_call_problems sansauth)"
if [ ! -s "$TMP/sansauth.calls.argv" ] || [ -n "$sansauth_problems" ]; then
  fail "sans Basic Auth, chaque appel de curl commence aussi par -q" "${sansauth_problems:-aucun appel noté}"
else
  pass "sans Basic Auth, chaque appel de curl commence aussi par -q"
fi
# Le même jugement lu sur le source : chaque commande `curl` du script est suivie de `-q` (les commentaires sont écartés).
uncovered=""
witness=0
while IFS= read -r numbered; do
  code="${numbered#*:}"
  code="${code#"${code%%[![:space:]]*}"}"
  case "$code" in '#'*) continue ;; esac
  rest="$code"
  while [[ "$rest" =~ (^|[^[:alnum:]_./-])curl[[:space:]]+([^[:space:]]*) ]]; do
    witness=$((witness + 1))
    if [ "${BASH_REMATCH[2]}" != "-q" ]; then uncovered+="${numbered%%:*} : ${BASH_REMATCH[0]} | "; fi
    rest="${rest#*"${BASH_REMATCH[0]}"}"
  done
done < <(grep -n 'curl ' "$TOOLS/audit-prod.sh" || true)
if [ "$witness" -eq 0 ]; then
  fail "chaque commande curl de audit-prod.sh est suivie de -q (lu sur le source)" "aucune commande trouvée : le cas ne prouverait rien"
elif [ -n "$uncovered" ]; then
  fail "chaque commande curl de audit-prod.sh est suivie de -q (lu sur le source)" "sans -q : $uncovered"
else
  pass "chaque commande curl de audit-prod.sh est suivie de -q (lu sur le source, $witness appels)"
fi

# --- CR11-9 : une sonde de redirection qui reçoit 401 dit que l'hôte demande la Basic Auth (la sonde part sans
# elle exprès) au lieu de passer pour une redirection cassée. Un autre code ne porte pas ce message. La valeur
# de la Basic Auth (générée) n'apparaît nulle part.
copy_tools sonde401 reelle
probe_auth="$(generated_basic_auth)"
FAKE_CURL_HTTP_CODE_FOR_WWW=401 AUDIT_BASIC_AUTH="$probe_auth" run_audit sonde401
probe_line="$(grep -F 'https://www.example.invalid' "$TMP/sonde401.out" | head -1 || true)"
if [[ "$probe_line" == *' 401 '* && "$probe_line" == *"l'hôte demande la Basic Auth"* ]] \
   && ! values_found_in "$probe_auth" -- "$TMP/sonde401.out" "$TMP/sonde401.err" "$TMP/sonde401.calls"; then
  pass "une sonde https://www. en 401 dit que l'hôte demande la Basic Auth"
else
  # La ligne de la sonde se relit sans la valeur (C18-8, R225).
  probe_line="$(lines_without_values "$TMP/sonde401.out" "$probe_auth" | grep -F 'https://www.example.invalid' | head -1 || true)"
  fail "une sonde https://www. en 401 dit que l'hôte demande la Basic Auth" "ligne de la sonde, sans la valeur : ${probe_line:-absente}"
fi

copy_tools sonde200 reelle
FAKE_CURL_HTTP_CODE_FOR_WWW=301 AUDIT_BASIC_AUTH="$(generated_basic_auth)" run_audit sonde200
probe_line="$(grep -F 'https://www.example.invalid' "$TMP/sonde200.out" | head -1 || true)"
if [[ "$probe_line" == *' 301 '* && "$probe_line" != *'Basic Auth'* ]]; then
  pass "une sonde https://www. en 301 ne porte pas ce message"
else
  fail "une sonde https://www. en 301 ne porte pas ce message" "ligne de la sonde : ${probe_line:-absente}"
fi

# --- CR12-9 : une sonde de redirection = un seul appel curl, qui lit le code et la cible d'une même réponse
# (`-w '%{http_code} %{redirect_url}'`) : deux appels pouvaient lire deux réponses différentes. Lu sur le run
# nominal : chacune des trois URL de la section 3 reçoit exactement un appel, qui porte les deux variables.
# probe_calls <nom> <url> : les appels curl dont le DERNIER argument est exactement l'URL, un par ligne.
probe_calls() {
  local line
  while IFS= read -r line; do
    case "$line" in "curl "*) [ "${line##* }" = "$2" ] && printf '%s\n' "$line" ;; esac
  done < "$TMP/$1.calls"
  return 0
}
for probe_url in 'http://example.invalid' 'http://www.example.invalid' 'https://www.example.invalid'; do
  one_probe="$(probe_calls nominal "$probe_url")"
  if [ -z "$one_probe" ]; then
    fail "une sonde de redirection = un appel curl ($probe_url)" "aucun appel noté : le cas ne prouverait rien"
  elif [ "$(wc -l <<< "$one_probe")" -eq 1 ] && [[ "$one_probe" == *"-w %{http_code} %{redirect_url} "* ]]; then
    pass "une sonde de redirection = un appel curl, code et cible d'une même réponse ($probe_url)"
  else
    fail "une sonde de redirection = un appel curl ($probe_url)" "$(wc -l <<< "$one_probe") appel(s) : ${one_probe//$'\n'/ | }"
  fi
done

# --- Q5 de la douzième série : l'indice « la sonde part sans la Basic Auth » (#750) n'a de sens que si l'audit
# porte la Basic Auth (la préprod). Contre la vraie prod, un 401 de la sonde s'imprime seul, sans l'indice : la
# Basic Auth n'y est pas en cause. Le cas avec la Basic Auth (l'indice présent) est celui de CR11-9, plus haut.
copy_tools sonde401prod reelle
FAKE_CURL_HTTP_CODE_FOR_WWW=401 run_audit sonde401prod
probe_line="$(grep -F 'https://www.example.invalid' "$TMP/sonde401prod.out" | head -1 || true)"
if [[ "$probe_line" == *' 401'* && "$probe_line" != *'Basic Auth'* && "$probe_line" != *'#750'* ]]; then
  pass "sans Basic Auth, un 401 de sonde s'imprime sans l'indice"
else
  fail "sans Basic Auth, un 401 de sonde s'imprime sans l'indice" "ligne de la sonde : ${probe_line:-absente}"
fi

# --- CR14-3 : l'indice du 401 lit un drapeau de l'audit (la Basic Auth est portée), jamais SMOKE_AUTH_CONFIG : une valeur héritée
# de l'environnement, sans AUDIT_BASIC_AUTH, n'ajoute pas l'indice (l'audit ne porte alors aucune Basic Auth).
copy_tools sonde401herite reelle
FAKE_CURL_HTTP_CODE_FOR_WWW=401 SMOKE_AUTH_CONFIG=/herite/fichier run_audit sonde401herite
probe_line="$(grep -F 'https://www.example.invalid' "$TMP/sonde401herite.out" | head -1 || true)"
if [[ "$probe_line" == *' 401'* && "$probe_line" != *'Basic Auth'* && "$probe_line" != *'#750'* ]]; then
  pass "un SMOKE_AUTH_CONFIG hérité, sans Basic Auth portée, n'ajoute pas l'indice au 401 d'une sonde"
else
  fail "SMOKE_AUTH_CONFIG hérité et indice du 401" "ligne de la sonde : ${probe_line:-absente}"
fi

# --- C8-1 : sous `bash -x`, la valeur de AUDIT_BASIC_AUTH n'apparaît nulle part dans
# la trace (le test de présence ne la développe pas, la bibliothèque la lit sous
# `set +x`). Valeur générée, l'utilisateur et le mot de passe cherchés chacun.
copy_tools traced reelle
traced_auth="$(generated_basic_auth)"
AUDIT_BASIC_AUTH="$traced_auth" run_traced traced
if [ -s "$TMP/traced.err" ] && grep -q 'curl-auth.conf' "$TMP/traced.err" \
   && ! values_found_in "${traced_auth%%:*}" "${traced_auth#*:}" -- "$TMP/traced.err" "$TMP/traced.out"; then
  pass "bash -x : la valeur de AUDIT_BASIC_AUTH n'apparaît ni dans la trace ni dans la sortie"
else
  fail "valeur tracée" "$(lines_with_values "$TMP/traced.err" "${traced_auth%%:*}" "${traced_auth#*:}" | head -3)"
fi

# --- Décisions 3 de la neuvième série et 4 de la dixième (smoke_use_auth_config) : AUDIT_BASIC_AUTH
# posée mais vide (le secret de préprod manquant) arrête l'audit : sortie 2, « secret de Basic Auth
# vide » sur stderr, aucun appel à dig/curl/openssl, aucun dossier dans TMPDIR. Un audit sans Basic Auth
# lirait le 401 de la préprod comme des dizaines d'échecs.
copy_tools vide reelle
AUDIT_BASIC_AUTH='' run_audit vide
case_vars_set "$TMP/vide.err" "$TMP/vide.calls" "$TMP/vide.out"
run_case check_empty_basic_auth \
  "AUDIT_BASIC_AUTH vide : sortie 2, « secret de Basic Auth vide », aucun appel, aucun dossier" "$rc" \
  "${CASE_VARS[@]}" CASE_TMPDIR="$TMP/vide.tmpdir"

# Le même sous `bash -x` : la trace ne porte de la variable que son nom (le test de
# présence ne la développe pas, le vide est jugé sur le chemin du fichier).
copy_tools videtraced reelle
AUDIT_BASIC_AUTH='' run_traced videtraced
if [ "$rc" -eq 2 ] && grep -q 'secret de Basic Auth vide' "$TMP/videtraced.err" \
   && ! grep -qE 'AUDIT_BASIC_AUTH=|AUDIT_BASIC_AUTH:-' "$TMP/videtraced.err" "$TMP/videtraced.out"; then
  pass "AUDIT_BASIC_AUTH vide sous bash -x : sortie 2, rien de la variable que son nom dans la trace"
else
  fail "AUDIT_BASIC_AUTH vide tracée" "rc=$rc ; $(grep -n 'AUDIT_BASIC_AUTH' "$TMP/videtraced.err" | head -5)"
fi

# Une valeur sans « : » (un identifiant sans mot de passe, ou des blancs) : sortie 2 avant toute
# requête, « sans « : » », la valeur ni dans la sortie ni dans la trace.
copy_tools sansdeuxpoints reelle
colonless_auth="seul$RANDOM$RANDOM"
AUDIT_BASIC_AUTH="$colonless_auth" run_traced sansdeuxpoints
if [ "$rc" -eq 2 ] && grep -q 'AUDIT_BASIC_AUTH : Basic Auth sans « : »' "$TMP/sansdeuxpoints.err" \
   && [ ! -s "$TMP/sansdeuxpoints.calls" ] && [ -z "$(ls -A "$TMP/sansdeuxpoints.tmpdir")" ] \
   && ! values_found_in "$colonless_auth" -- "$TMP/sansdeuxpoints.out" "$TMP/sansdeuxpoints.err"; then
  pass "AUDIT_BASIC_AUTH sans « : » : sortie 2, aucun appel, aucun dossier, valeur ni citée ni tracée"
else
  fail "AUDIT_BASIC_AUTH sans « : »" "rc=$rc ; err : $(lines_without_values "$TMP/sansdeuxpoints.err" "$colonless_auth" | head -3)"
fi

# --- C11-8 : un utilisateur vide (`:`, `:p`) ou un mot de passe vide (`u:`) n'est pas une Basic Auth : sortie 2
# avant toute requête, « sans utilisateur ou sans mot de passe », aucun dossier, la valeur ni dans la sortie
# ni dans la trace de `bash -x`. Valeurs générées.
copy_tools creuse reelle
# Le lanceur du cas (run_hollow, plus haut) : l'audit sous `bash -x`, dont la trace est cherchée aussi ; il rend le code de sortie.
run_case check_hollow_basic_auth_values "AUDIT_BASIC_AUTH à côté vide" - CASE_RUNNER=run_hollow \
  CASE_ERR="$TMP/creuse.err" CASE_OUT="$TMP/creuse.out" CASE_CALLS="$TMP/creuse.calls" CASE_TMPDIR="$TMP/creuse.tmpdir"

# --- C6-8 : le `trap` est posé AVANT la création du fichier : un arrêt entre les
# deux (signal, `exit` d'une expansion) laisserait sinon le fichier de la Basic
# Auth derrière. Lu sur le source : aucune exécution ne tombe dans cette fenêtre
# d'un instant, mais l'ordre des deux lignes est exactement ce qui la ferme.
trap_line="$(grep -n "^  trap '.*' EXIT" "$TOOLS/audit-prod.sh" | head -1 | cut -d: -f1)"
file_line="$(grep -n 'smoke_use_auth_config AUDIT_BASIC_AUTH' "$TOOLS/audit-prod.sh" | head -1 | cut -d: -f1)"
if [ -n "$trap_line" ] && [ -n "$file_line" ] && [ "$trap_line" -lt "$file_line" ]; then
  pass "le trap (ligne $trap_line) précède la création du fichier -K (ligne $file_line)"
else
  fail "ordre trap / fichier" "trap ligne ${trap_line:-absente}, fichier ligne ${file_line:-absente}"
fi

# --- #653 (T14, Task 2) : l'audit prouve, côté réseau, ce que l'Ingress `cp-ghostotof-mcp-oauth` promet. Deux sections : la portée de la
# Basic Auth de préprod (check_preprod_basic_scope, seulement quand l'audit la porte) et les chemins machine (check_mcp_oauth_transport :
# pas de défi Basic, 308 en HTTP clair, défi Bearer exact). Le faux curl lit FAKE_CURL_RESPONSES (`URL|CODE|REDIRECT|EN-TÊTE`).
# L'audit sort toujours 1 ici (le faux refuse tout le reste) : les cas lisent donc les lignes de LEUR section, jamais le code de sortie.
B='https://example.invalid'
H='http://example.invalid'
BEARER_CHALLENGE="WWW-Authenticate: Bearer resource_metadata=\"$B/.well-known/oauth-protected-resource/api/mcp\", scope=\"nominative:read\", error=\"invalid_token\""
SCOPE_SECTION='Portée de la Basic Auth de préprod'
TRANSPORT_SECTION='Chemins machine de la connexion MCP'
# nominal_responses : ce que répondent la préprod et le serveur quand tout est comme promis.
# Les chemins de 6quater (liste fermée) : la SPA, le compte, puis les voisins immédiats des chemins `Exact` de l'Ingress.
SCOPE_PATHS="/ /fr/oauth/consent /api/oauth/authorize /api/oauth/consent /api/me/mcp-connections /api/login_check /api/backoffice \
/api/mcp/ /api/oauth/token/ /api/oauth/tokenx /api/oauth/revoke/ /api/oauth/revokex /api/mcpx /api/oauth /api/oauth/"
# Les chemins à segment point (envoyés bruts, `--path-as-is`) : aucun ne doit rendre la réponse du backend MCP, ni celle du point de
# jeton ou de révocation (405 + `Allow: POST`), ni le document `/.well-known/oauth-*` (200). Mesuré en dev le 2026-11-30 : 404 JSON partout.
DOT_PATHS="/api/backoffice/../mcp /api/backoffice/%2e%2e/mcp /api/x/..%2Fmcp \
/api/backoffice/../oauth/token /api/backoffice/%2e%2e/oauth/token /api/backoffice/../oauth/revoke \
/api/backoffice/../../.well-known/oauth-protected-resource/api/mcp /api/backoffice/%2e%2e/%2e%2e/.well-known/oauth-protected-resource/api/mcp \
/api/./mcp /api//mcp /api/backoffice/../../.well-known/oauth-authorization-server/api/oauth"
# Seule sonde à segment point dont nginx normalise légitimement le chemin vers une route servie SANS Basic Auth : `/healthz`
# (`location = /healthz` du nginx du frontend et du sidecar du backend : 200, `text/plain`, corps `ok`). Le document du serveur
# d'autorisation est servi par Symfony, qui reçoit l'URI BRUTE : un 200 y est une autre route, donc un ECHEC (S5-2).
# Un 200 n'y est admis (INFO) qu'avec la signature exacte de /healthz.
ADMIT_PATHS="/api/backoffice/../../healthz"
HEALTHZ_SIGNATURE='Content-Type: text/plain@@X-Fake-Body: ok'
# Les trois chemins machine : mêmes sondes (a) et (b).
MACHINE_PATHS="/api/mcp /api/oauth/token /api/oauth/revoke"
nominal_responses() {
  local path
  for path in $SCOPE_PATHS; do
    printf '%s|401||WWW-Authenticate: Basic realm="preprod"\n' "$B$path"
  done
  # Statuts mesurés en dev le 2026-11-30 (GET anonyme sans en-tête, nginx du dev sur :8080) : 406 sur /api/mcp, 405 + `Allow: POST` sur les deux POST.
  printf '%s|406||Content-Type: text/plain@@Access-Control-Expose-Headers: Mcp-Session-Id, WWW-Authenticate\n' "$B/api/mcp"
  printf '%s|401||%s\n' "$B/api/mcp#H" "$BEARER_CHALLENGE"
  # Segment point brut (mesuré en dev le 2026-11-30, `curl --path-as-is`) : 404 JSON du backend, sans le marqueur du SDK MCP.
  for path in $DOT_PATHS $ADMIT_PATHS; do
    printf '%s|404||Content-Type: application/json\n' "$B$path"
  done
  printf '%s|405||Allow: POST\n' "$B/api/oauth/token"
  printf '%s|405||Allow: POST\n' "$B/api/oauth/revoke"
  for path in /.well-known/oauth-protected-resource/api/mcp /.well-known/oauth-authorization-server/api/oauth $MACHINE_PATHS; do
    printf '%s|308|%s|Location: %s\n' "$H$path" "$B$path" "$B$path"
  done
}
# with_response <fichier> <URL> <ligne> : le fichier de réponses, la ligne de l'URL remplacée par `<ligne>` (`URL|CODE|REDIRECT|EN-TÊTE`).
with_response() {
  # La ligne passe par l'environnement : `awk -v` interpréterait les `\"` du texte.
  LINE="$3" awk -F'|' -v url="$2" '$1 == url { print ENVIRON["LINE"]; next } { print }' "$1"
}
# section_of <nom> <titre> : les lignes de la sortie de l'audit sous le titre de section, jusqu'à la suivante.
section_of() {
  awk -v title="$2" 'index($0, "=== ") { show = index($0, title) > 0; next } show' "$TMP/$1.out"
}
# audit_with_responses <nom> <fichier de réponses> [avec|sans] : l'audit, avec ou sans Basic Auth (avec par défaut).
audit_with_responses() {
  copy_tools "$1" reelle
  if [ "${3:-avec}" = avec ]; then
    FAKE_CURL_RESPONSES="$2" AUDIT_BASIC_AUTH="$(generated_basic_auth)" run_audit "$1"
  else
    FAKE_CURL_RESPONSES="$2" run_audit "$1"
  fi
}
# expect_clean <nom> <section> <libellé> : la section existe, porte des lignes OK et aucun ECHEC.
expect_clean() {
  local text
  text="$(section_of "$1" "$2")"
  if [ -n "$text" ] && grep -q 'OK' <<< "$text" && ! grep -q 'ECHEC' <<< "$text"; then
    pass "$3"
  else
    fail "$3" "section « $2 » : ${text:-absente}"
  fi
}
# expect_failure_naming <nom> <section> <fragment> <libellé> : la section porte un ECHEC qui nomme le fragment, et l'audit sort 1.
expect_failure_naming() {
  local text
  text="$(section_of "$1" "$2")"
  if [ "$rc" -eq 1 ] && grep 'ECHEC' <<< "$text" | grep -qF -- "$3"; then
    pass "$4"
  else
    fail "$4" "rc=$rc ; section « $2 » : ${text:-absente}"
  fi
}

nominal_responses > "$TMP/responses.nominal"

# Préprod : 401 Basic sur le consentement, l'autorisation, le compte et la SPA.
audit_with_responses scope-ok "$TMP/responses.nominal"
expect_clean scope-ok "$SCOPE_SECTION" "préprod : 401 Basic sur le consentement, l'autorisation, le compte et la SPA"
for scope_path in $SCOPE_PATHS; do
  with_response "$TMP/responses.nominal" "$B$scope_path" "$B$scope_path|200||" > "$TMP/responses.scope-200"
  audit_with_responses "scope-200" "$TMP/responses.scope-200"
  expect_failure_naming scope-200 "$SCOPE_SECTION" "$scope_path" "préprod : un 200 sur $scope_path (sans Basic) fait échouer l'audit et nomme le chemin"
done
# Un 401 sans défi Basic (un autre schéma) n'est pas la Basic Auth de l'hôte.
with_response "$TMP/responses.nominal" "$B/api/oauth/consent" "$B/api/oauth/consent|401||WWW-Authenticate: Bearer" > "$TMP/responses.scope-bearer"
audit_with_responses scope-bearer "$TMP/responses.scope-bearer"
expect_failure_naming scope-bearer "$SCOPE_SECTION" "/api/oauth/consent" "préprod : un 401 sans défi Basic fait échouer l'audit"

# Prod : aucune sonde de Basic Auth (pas de Basic Auth portée), et la section n'est pas écrite.
audit_with_responses scope-prod "$TMP/responses.nominal" sans
scope_prod_calls=""
for scope_path in $SCOPE_PATHS; do
  scope_prod_calls+="$(probe_calls scope-prod "$B$scope_path")"
done
if [ -s "$TMP/scope-prod.calls" ] && [ -z "$scope_prod_calls" ] && [ -z "$(section_of scope-prod "$SCOPE_SECTION")" ]; then
  pass "prod : aucune sonde de Basic Auth (aucune des cinq URL n'est appelée)"
else
  fail "prod : aucune sonde de Basic Auth" "appels : ${scope_prod_calls:-aucun} ; section : $(section_of scope-prod "$SCOPE_SECTION")"
fi

# Chemins machine : aucun défi Basic, dans les deux environnements.
audit_with_responses transport-ok "$TMP/responses.nominal"
expect_clean transport-ok "$TRANSPORT_SECTION" "chemins machine : aucun défi Basic, 308 vers https://, défi Bearer exact (préprod)"
audit_with_responses transport-prod "$TMP/responses.nominal" sans
expect_clean transport-prod "$TRANSPORT_SECTION" "chemins machine : les mêmes contrôles contre la prod, sans Basic Auth"
for machine_path in $MACHINE_PATHS; do
  with_response "$TMP/responses.nominal" "$B$machine_path" "$B$machine_path|401||WWW-Authenticate: Basic realm=\"preprod\"" > "$TMP/responses.machine-basic"
  audit_with_responses machine-basic "$TMP/responses.machine-basic"
  expect_failure_naming machine-basic "$TRANSPORT_SECTION" "$machine_path" "chemins machine : un défi Basic sur $machine_path fait échouer l'audit"
done
# Le défi Basic se lit sans égard à la casse de son nom.
with_response "$TMP/responses.nominal" "$B/api/oauth/token" "$B/api/oauth/token|401||www-authenticate: basic realm=\"x\"" > "$TMP/responses.machine-case"
audit_with_responses machine-case "$TMP/responses.machine-case"
expect_failure_naming machine-case "$TRANSPORT_SECTION" "/api/oauth/token" "chemins machine : un défi « www-authenticate: basic » (casse) fait aussi échouer"

# (a) exige le statut que le BACKEND rend (mesuré en dev) : un 404 du frontend, un 502 ou la SPA en 200 ne sont pas « sans défi Basic ».
for machine_path in $MACHINE_PATHS; do
  for wrong in "404||Content-Type: text/html" "502||" "200||Content-Type: text/html"; do
    with_response "$TMP/responses.nominal" "$B$machine_path" "$B$machine_path|$wrong" > "$TMP/responses.machine-status"
    audit_with_responses machine-status "$TMP/responses.machine-status"
    expect_failure_naming machine-status "$TRANSPORT_SECTION" "$machine_path" "chemins machine : HTTP ${wrong%%|*} sur $machine_path (pas la réponse du backend) fait échouer l'audit"
  done
done
# Un 405 sans `Allow: POST` n'est pas celui du backend.
with_response "$TMP/responses.nominal" "$B/api/oauth/revoke" "$B/api/oauth/revoke|405||" > "$TMP/responses.machine-noallow"
audit_with_responses machine-noallow "$TMP/responses.machine-noallow"
expect_failure_naming machine-noallow "$TRANSPORT_SECTION" "/api/oauth/revoke" "chemins machine : un 405 sans « Allow: POST » fait échouer l'audit"
# Basic n'importe où dans la liste de schémas, sur la ligne ou sur une seconde ligne.
for mixed in 'WWW-Authenticate: Bearer realm="x", Basic realm="y"' 'WWW-Authenticate: Bearer realm="x"@@WWW-Authenticate: Basic realm="y"' 'WWW-Authenticate: Digest a=b,BASIC realm="y"'; do
  with_response "$TMP/responses.nominal" "$B/api/oauth/token" "$B/api/oauth/token|405||Allow: POST@@${mixed}" > "$TMP/responses.machine-mixed"
  audit_with_responses machine-mixed "$TMP/responses.machine-mixed"
  expect_failure_naming machine-mixed "$TRANSPORT_SECTION" "défi WWW-Authenticate Basic" "chemins machine : un défi Basic en 2e schéma ou 2e ligne (« ${mixed:0:42}… ») fait échouer l'audit"
done
# Le mot « Basic » dans une valeur entre guillemets n'est pas un schéma : pas de faux échec.
with_response "$TMP/responses.nominal" "$B/api/oauth/token" "$B/api/oauth/token|405||Allow: POST@@WWW-Authenticate: Bearer realm=\"a, Basic b\"" > "$TMP/responses.machine-quoted"
audit_with_responses machine-quoted "$TMP/responses.machine-quoted"
expect_clean machine-quoted "$TRANSPORT_SECTION" "chemins machine : « Basic » dans un paramètre entre guillemets n'est pas un défi Basic"

# http:// → 308 https:// sur les documents et le point de jeton.
for http_path in /.well-known/oauth-protected-resource/api/mcp /.well-known/oauth-authorization-server/api/oauth $MACHINE_PATHS; do
  with_response "$TMP/responses.nominal" "$H$http_path" "$H$http_path|200||" > "$TMP/responses.http-200"
  audit_with_responses http-200 "$TMP/responses.http-200"
  expect_failure_naming http-200 "$TRANSPORT_SECTION" "$http_path" "http:// : un 200 sur $http_path (au lieu de la 308) fait échouer l'audit"
  with_response "$TMP/responses.nominal" "$H$http_path" "$H$http_path|308|$B/autre|" > "$TMP/responses.http-other"
  audit_with_responses http-other "$TMP/responses.http-other"
  expect_failure_naming http-other "$TRANSPORT_SECTION" "$http_path" "http:// : une 308 vers un autre chemin sur $http_path fait échouer l'audit"
done
with_response "$TMP/responses.nominal" "$H/api/oauth/token" "$H/api/oauth/token|308|http://example.invalid/api/oauth/token|" > "$TMP/responses.http-clear"
audit_with_responses http-clear "$TMP/responses.http-clear"
expect_failure_naming http-clear "$TRANSPORT_SECTION" "/api/oauth/token" "http:// : une 308 vers http:// (pas https://) fait échouer l'audit"
with_response "$TMP/responses.nominal" "$H/api/oauth/token" "$H/api/oauth/token|301|$B/api/oauth/token|" > "$TMP/responses.http-301"
audit_with_responses http-301 "$TMP/responses.http-301"
expect_failure_naming http-301 "$TRANSPORT_SECTION" "/api/oauth/token" "http:// : une 301 (même cible) n'est pas la 308 attendue"

# Défi Bearer exact (D-B) : la forme, jamais la recherche d'un nom.
for bad_challenge in \
  "WWW-Authenticate: Bearer resource_metadata=\"$B/.well-known/oauth-protected-resource/api/mcp\", scope=\"nominative:read\"" \
  "WWW-Authenticate: Bearer resource_metadata=\"$B/.well-known/oauth-protected-resource/api/mcp\", scope=\"nominative:read\", error=\"invalid_token\", error_description=\"x\"" \
  "WWW-Authenticate: Bearer resource_metadata=\"https://openai.example/.well-known/oauth-protected-resource/api/mcp\", scope=\"nominative:read\", error=\"invalid_token\""; do
  with_response "$TMP/responses.nominal" "$B/api/mcp#H" "$B/api/mcp#H|401||$bad_challenge" > "$TMP/responses.bearer-bad"
  audit_with_responses bearer-bad "$TMP/responses.bearer-bad"
  expect_failure_naming bearer-bad "$TRANSPORT_SECTION" "/api/mcp" "défi Bearer exact : « ${bad_challenge:17:70}… » fait échouer l'audit"
done
with_response "$TMP/responses.nominal" "$B/api/mcp#H" "$B/api/mcp#H|401||" > "$TMP/responses.bearer-none"
audit_with_responses bearer-none "$TMP/responses.bearer-none"
expect_failure_naming bearer-none "$TRANSPORT_SECTION" "/api/mcp" "défi Bearer exact : un 401 sans WWW-Authenticate fait échouer l'audit"

# (c) une seule ligne WWW-Authenticate : un second défi (même Bearer exact en premier) fait échouer.
with_response "$TMP/responses.nominal" "$B/api/mcp#H" "$B/api/mcp#H|401||$BEARER_CHALLENGE@@WWW-Authenticate: Bearer realm=\"autre\"" > "$TMP/responses.bearer-two"
audit_with_responses bearer-two "$TMP/responses.bearer-two"
expect_failure_naming bearer-two "$TRANSPORT_SECTION" "/api/mcp" "défi Bearer exact : un second WWW-Authenticate fait échouer l'audit"

# Une valeur reçue du réseau s'imprime sans caractère de contrôle : une séquence d'échappement réécrirait le terminal de
# l'opérateur et pourrait y masquer un ECHEC. La séquence piégée en porte deux : OSC (titre de fenêtre, close par BEL) et CSI
# (effacement de la ligne). Chaque attente exige la ligne sous sa forme nettoyée (ESC et BEL devenus `?`), preuve que CE point
# d'impression nettoie, et, dans toute la sortie, aucun BEL ni aucun ESC hors des couleurs que l'audit émet lui-même (liste
# exacte, voir `control_left`).
CTRL_SEQ=$'\033]0;audit-vert\007\033[2K'
CTRL_SHOWN='?]0;audit-vert??[2K'
# control_left <nom> : le nombre de lignes de la sortie qui gardent un BEL, ou un ESC une fois retirées les seules couleurs que
# l'audit et ses bibliothèques émettent (liste exacte : un `ESC [ 8 m` reçu, texte invisible, reste compté) ; `grep -c` imprime 0
# et sort 1 sans ligne trouvée : `|| true`, sous `set -e`.
control_left() {
  LC_ALL=C sed -E $'s/\033\\[(0|1|1;36|31|32|33)m//g' "$TMP/$1.out" | LC_ALL=C grep -c $'[\033\007]' || true
}
# La garde elle-même : les couleurs de l'audit ne comptent pas, un SGR reçu compte (texte invisible, couleur à paramètres).
printf '  \033[1;36m=== s\033[0m \033[1mg\033[0m \033[31mr\033[0m \033[32mv\033[0m \033[33mj\033[0m\n' > "$TMP/sgr-audit.out"
printf 'x \033[8m\ny \033[0;31m\n' > "$TMP/sgr-received.out"
if [ "$(control_left sgr-audit)" -eq 0 ] && [ "$(control_left sgr-received)" -eq 2 ]; then
  pass "contrôle global : les couleurs de l'audit passent, un SGR reçu (ESC [ 8 m, ESC [ 0;31 m) est compté"
else
  fail "contrôle global : les couleurs de l'audit passent, un SGR reçu (ESC [ 8 m, ESC [ 0;31 m) est compté" \
    "audit : $(control_left sgr-audit) ligne(s), reçu : $(control_left sgr-received) ligne(s) (0 et 2 attendus)"
fi
# expect_printed_clean <nom> <section> <filtre> <forme nettoyée> <libellé> : une ligne de la section retenue par le motif grep
# <filtre> (`ECHEC`, `OK`, ou `.` pour toute ligne) porte la forme nettoyée, et la sortie entière ne garde aucune séquence.
expect_printed_clean() {
  local text left
  text="$(section_of "$1" "$2")"
  left="$(control_left "$1")"
  if grep -- "$3" <<< "$text" | grep -qF -- "$4" && [ "$left" -eq 0 ]; then
    pass "$5"
  else
    fail "$5" "section « $2 » sans ligne « $4 », ou séquence imprimée : $left ligne(s) avec ESC ou BEL"
  fi
}
# expect_no_control_sequence <nom> <section> <forme nettoyée> <libellé> : de plus, l'audit sort 1 et la ligne est un ECHEC.
expect_no_control_sequence() {
  if [ "$rc" -eq 1 ]; then expect_printed_clean "$1" "$2" ECHEC "$3" "$4"; else fail "$4" "rc=$rc, 1 attendu"; fi
}
{
  with_response "$TMP/responses.nominal" "$H/api/mcp" "$H/api/mcp|308|https://ailleurs.invalid/${CTRL_SEQ}|"
  printf '%s|301|%s|\n' "$H" "https://ailleurs.invalid/${CTRL_SEQ}"
} > "$TMP/responses.ctrl-redirect"
audit_with_responses ctrl-redirect "$TMP/responses.ctrl-redirect"
expect_no_control_sequence ctrl-redirect "$TRANSPORT_SECTION" "ailleurs.invalid/${CTRL_SHOWN}" \
  "redirection : la cible reçue s'imprime nettoyée (sonde (b))"
expect_printed_clean ctrl-redirect "Redirections" . "ailleurs.invalid/${CTRL_SHOWN}" \
  "redirection : la cible reçue s'imprime nettoyée (section « Redirections »)"
with_response "$TMP/responses.nominal" "$B/api/mcp#H" "$B/api/mcp#H|401||WWW-Authenticate: Bearer ${CTRL_SEQ}" > "$TMP/responses.ctrl-bearer"
audit_with_responses ctrl-bearer "$TMP/responses.ctrl-bearer"
expect_no_control_sequence ctrl-bearer "$TRANSPORT_SECTION" "Bearer ${CTRL_SHOWN}" "défi Bearer : la valeur reçue s'imprime nettoyée"
# Les autres points d'impression d'une valeur reçue, en un seul audit : le code de statut lu dans la ligne de statut brute (curl
# 8.14 accepte `HTTP/1.1 401<ESC>]0;t<BEL> x`, mesuré le 2026-11-30), les dumps d'en-têtes, le texte de la page, security.txt et
# les métadonnées OAuth (le corps JSON porte la séquence en `\u001b`, que jq décode).
with_response "$TMP/responses.nominal" "$B/api/backoffice" \
  "$B/api/backoffice|401${CTRL_SEQ}||WWW-Authenticate: Basic realm=\"preprod\"" > "$TMP/responses.ctrl-scope"
{
  with_response "$TMP/responses.ctrl-scope" "$B/api/./mcp" "$B/api/./mcp|404${CTRL_SEQ}||Content-Type: application/json"
  printf '%s|200||Server: nginx%s@@Cache-Control: no-cache@@X-Fake-Body: <p>visible%s</p>\n' "$B" "$CTRL_SEQ" "$CTRL_SEQ"
  printf '%s|200||Cache-Control: no-cache%s\n' "$B#H" "$CTRL_SEQ"
  printf '%s|200||Content-Type: text/html%s@@X-Fake-Body: Expires: %s\n' "$B/.well-known/security.txt" "$CTRL_SEQ" "$CTRL_SEQ"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body: {"resource":"%s"}\n' \
    "$B/.well-known/oauth-protected-resource/api/mcp" "$B/api/mcp\\u001b]0;audit-vert\\u0007\\u001b[2K"
  printf '%s|200||Content-Type: application/xml%s@@X-Fake-Body: {"issuer":"%s"}\n' \
    "$B/.well-known/oauth-authorization-server/api/oauth" "$CTRL_SEQ" "$B/api/oauth"
} > "$TMP/responses.ctrl-received"
audit_with_responses ctrl-received "$TMP/responses.ctrl-received"
expect_no_control_sequence ctrl-received "$SCOPE_SECTION" "HTTP 401${CTRL_SHOWN}" "code de statut reçu (sonde de portée) : s'imprime nettoyé"
expect_no_control_sequence ctrl-received "$TRANSPORT_SECTION" "HTTP 404${CTRL_SHOWN}" "code de statut reçu (sonde à segment point) : s'imprime nettoyé"
expect_printed_clean ctrl-received "En-têtes HTTP (avec redirections)" . "Server: nginx${CTRL_SHOWN}" "dump des en-têtes : s'imprime nettoyé"
# Les en-têtes bavards et les deux Content-Type sont mis en minuscules par l'audit avant impression : `?[2k` (`${…,,}`).
expect_printed_clean ctrl-received "Fuites d'information" . "server: nginx${CTRL_SHOWN,,}" "en-têtes bavards : s'impriment nettoyés"
expect_printed_clean ctrl-received "Contenu HTML brut" . "visible${CTRL_SHOWN}" "texte visible de la page : s'imprime nettoyé"
expect_printed_clean ctrl-received "Compression / cache" . "Cache-Control: no-cache${CTRL_SHOWN}" "en-têtes de cache : s'impriment nettoyés"
expect_no_control_sequence ctrl-received "security.txt" "Content-Type: text/html${CTRL_SHOWN,,}" "security.txt : le Content-Type reçu s'imprime nettoyé"
expect_no_control_sequence ctrl-received "security.txt" "Expires illisible : ${CTRL_SHOWN}" "security.txt : le champ Expires reçu s'imprime nettoyé"
expect_no_control_sequence ctrl-received "Métadonnées OAuth" "Content-Type: application/xml${CTRL_SHOWN,,}" "métadonnées OAuth : le Content-Type reçu s'imprime nettoyé"
expect_no_control_sequence ctrl-received "Métadonnées OAuth" "resource: $B/api/mcp${CTRL_SHOWN}" "métadonnées OAuth : le champ reçu s'imprime nettoyé"
# Métadonnées OAuth : la valeur se compare à l'octet près, comme le client. Un saut de ligne final (`\n` dans le JSON) en fait une
# autre valeur, qu'une substitution `$(…)` retirerait en silence ; la garde `x` qui l'en empêche ne mange pas un `x` reçu ; un
# octet nul, qu'aucune variable bash ne peut garder, fait refuser la valeur, échappé (`\u0000`) comme brut ; la valeur exacte
# passe. Le message dit la cause : champ absent ou non textuel (jq sort 4), document illisible ou pas un seul objet JSON (vide,
# `null`, deux documents à la suite, que jq lirait comme un flux et dont il collerait les valeurs), réponse de plus de 64 Kio.
# oauth_responses <resource> <issuer> : les réponses nominales, les deux documents servis avec ces valeurs (texte JSON).
oauth_responses() {
  cat "$TMP/responses.nominal"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body: {"resource":"%s"}\n' \
    "$B/.well-known/oauth-protected-resource/api/mcp" "$1"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body: {"issuer":"%s"}\n' \
    "$B/.well-known/oauth-authorization-server/api/oauth" "$2"
}
oauth_responses "$B/api/mcp\\n\\n" "$B/api/oauth\\n" > "$TMP/responses.oauth-newline"
audit_with_responses oauth-newline "$TMP/responses.oauth-newline"
expect_failure_naming oauth-newline "Métadonnées OAuth" "resource: $B/api/mcp??" \
  "métadonnées OAuth : deux sauts de ligne finals font échouer la comparaison"
expect_failure_naming oauth-newline "Métadonnées OAuth" "issuer: $B/api/oauth?" \
  "métadonnées OAuth : un saut de ligne final fait échouer la comparaison, et s'imprime en « ? »"
oauth_responses "$B/api/mcp" "$B/api/oauthx" > "$TMP/responses.oauth-guard"
audit_with_responses oauth-guard "$TMP/responses.oauth-guard"
expect_printed_clean oauth-guard "Métadonnées OAuth" OK "resource: $B/api/mcp" "métadonnées OAuth : la valeur exacte passe"
expect_failure_naming oauth-guard "Métadonnées OAuth" "issuer: $B/api/oauthx" \
  "métadonnées OAuth : un « x » final reçu reste dans la valeur (la garde ne l'ôte pas)"
# Le témoin `\u0001` du même audit prouve que la fixture arrive à jq en JSON lisible : seul l'octet nul est refusé.
oauth_responses "$B/api/mcp\\u0000" "$B/api/oauth\\u0001" > "$TMP/responses.oauth-nul"
audit_with_responses oauth-nul "$TMP/responses.oauth-nul"
expect_failure_naming oauth-nul "Métadonnées OAuth" "champ resource absent, non textuel ou avec un octet nul" \
  "métadonnées OAuth : un octet nul échappé fait refuser la valeur (bash le perdrait)"
expect_failure_naming oauth-nul "Métadonnées OAuth" "issuer: $B/api/oauth?" \
  "métadonnées OAuth : un autre caractère de contrôle échappé passe le filtre et échoue à la comparaison"
{
  cat "$TMP/responses.nominal"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body-Raw: {"resource":"%s\\0"}\n' \
    "$B/.well-known/oauth-protected-resource/api/mcp" "$B/api/mcp"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body: {"issuer":5}\n' "$B/.well-known/oauth-authorization-server/api/oauth"
} > "$TMP/responses.oauth-raw"
audit_with_responses oauth-raw "$TMP/responses.oauth-raw"
expect_failure_naming oauth-raw "Métadonnées OAuth" "document /.well-known/oauth-protected-resource/api/mcp illisible" \
  "métadonnées OAuth : un octet nul brut rend le document illisible (bash le perdrait à la capture)"
expect_failure_naming oauth-raw "Métadonnées OAuth" "champ issuer absent, non textuel ou avec un octet nul" \
  "métadonnées OAuth : un champ non textuel se dit tel, distinct d'un document illisible"
# Deux documents à la suite : jq, en flux, collerait `…/api` et `/mcp` en la valeur exacte ; `null` n'est pas un objet.
{
  cat "$TMP/responses.nominal"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body: {"resource":"%s"}{"resource":"/mcp"}\n' \
    "$B/.well-known/oauth-protected-resource/api/mcp" "$B/api"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body: null\n' "$B/.well-known/oauth-authorization-server/api/oauth"
} > "$TMP/responses.oauth-stream"
audit_with_responses oauth-stream "$TMP/responses.oauth-stream"
expect_failure_naming oauth-stream "Métadonnées OAuth" "document /.well-known/oauth-protected-resource/api/mcp illisible" \
  "métadonnées OAuth : deux documents à la suite sont refusés (jq collerait leurs valeurs en la valeur exacte)"
expect_failure_naming oauth-stream "Métadonnées OAuth" "document /.well-known/oauth-authorization-server/api/oauth illisible" \
  "métadonnées OAuth : un document « null » se dit illisible, pas « champ absent »"
# Une réponse de plus de 64 Kio s'arrête là : ni jq, ni code lu dans un corps tronqué ; l'autre document passe.
{
  cat "$TMP/responses.nominal"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body-Big: 70000\n' "$B/.well-known/oauth-protected-resource/api/mcp"
  printf '%s|200||Content-Type: application/json@@X-Fake-Body: {"issuer":"%s"}\n' \
    "$B/.well-known/oauth-authorization-server/api/oauth" "$B/api/oauth"
} > "$TMP/responses.oauth-big"
audit_with_responses oauth-big "$TMP/responses.oauth-big"
expect_failure_naming oauth-big "Métadonnées OAuth" "réponse de plus de 64 Kio sur /.well-known/oauth-protected-resource/api/mcp" \
  "métadonnées OAuth : une réponse de plus de 64 Kio est refusée avant toute lecture"
expect_printed_clean oauth-big "Métadonnées OAuth" OK "issuer: $B/api/oauth" "métadonnées OAuth : le document voisin passe"

# Guillemet échappé (RFC 9110 : une quoted-string admet `\"`). Faux négatif : le Basic suit une valeur qui se termine par `\""` ;
# faux positif : « Basic » reste DANS la valeur, dont le `\"` ne ferme pas la chaîne.
with_response "$TMP/responses.nominal" "$B/api/oauth/token" "$B/api/oauth/token|405||Allow: POST@@"'WWW-Authenticate: Bearer error="x\"", Basic realm="y"' > "$TMP/responses.machine-escaped"
audit_with_responses machine-escaped "$TMP/responses.machine-escaped"
expect_failure_naming machine-escaped "$TRANSPORT_SECTION" "défi WWW-Authenticate Basic" "chemins machine : un Basic qui suit une valeur à guillemet échappé (\\\") est vu et fait échouer"
with_response "$TMP/responses.nominal" "$B/api/oauth/token" "$B/api/oauth/token|405||Allow: POST@@"'WWW-Authenticate: Bearer realm="a\", Basic b"' > "$TMP/responses.machine-escaped2"
audit_with_responses machine-escaped2 "$TMP/responses.machine-escaped2"
expect_clean machine-escaped2 "$TRANSPORT_SECTION" "chemins machine : « Basic » dans une valeur à guillemet échappé n'est pas un défi Basic"

# Allow : POST est un jeton d'une liste (espaces, casse du nom de l'en-tête) ; une liste sans POST échoue.
for allow in 'Allow: OPTIONS, POST' 'Allow: POST ' 'allow:POST' 'ALLOW:  GET ,POST,HEAD'; do
  with_response "$TMP/responses.nominal" "$B/api/oauth/token" "$B/api/oauth/token|405||$allow" > "$TMP/responses.allow-list"
  audit_with_responses allow-list "$TMP/responses.allow-list"
  expect_clean allow-list "$TRANSPORT_SECTION" "chemins machine : « $allow » est admis (POST jeton d'une liste)"
done
for allow in 'Allow: GET, HEAD' 'Allow: POSTS' 'Allow: XPOST, OPTIONS'; do
  with_response "$TMP/responses.nominal" "$B/api/oauth/token" "$B/api/oauth/token|405||$allow" > "$TMP/responses.allow-bad"
  audit_with_responses allow-bad "$TMP/responses.allow-bad"
  expect_failure_naming allow-bad "$TRANSPORT_SECTION" "/api/oauth/token" "chemins machine : « $allow » (sans le jeton POST) fait échouer l'audit"
done

# /api/mcp : un 406 sans le marqueur du backend (en-tête CORS du SDK, `Mcp-Session-Id` exposé) n'est pas celui du backend.
with_response "$TMP/responses.nominal" "$B/api/mcp" "$B/api/mcp|406||Content-Type: text/plain" > "$TMP/responses.mcp-nomarker"
audit_with_responses mcp-nomarker "$TMP/responses.mcp-nomarker"
expect_failure_naming mcp-nomarker "$TRANSPORT_SECTION" "/api/mcp" "chemins machine : un 406 sur /api/mcp sans le marqueur du backend (Mcp-Session-Id exposé) fait échouer l'audit"

# /api/mcp : le marqueur se lit par JETONS entiers de la liste (comme Allow), sans égard à la casse.
for expose in 'X-Mcp-Session-Id-Proxy' 'Mcp-Session-Id-Not' 'X-Mcp-Session-Id, Other'; do
  with_response "$TMP/responses.nominal" "$B/api/mcp" "$B/api/mcp|406||Access-Control-Expose-Headers: $expose" > "$TMP/responses.mcp-token"
  audit_with_responses mcp-token "$TMP/responses.mcp-token"
  expect_failure_naming mcp-token "$TRANSPORT_SECTION" "/api/mcp" "chemins machine : « Expose-Headers: $expose » n'est pas le marqueur Mcp-Session-Id (jeton entier)"
done
for expose in 'WWW-Authenticate, Mcp-Session-Id' 'mcp-session-id' 'A,  MCP-SESSION-ID ,B'; do
  with_response "$TMP/responses.nominal" "$B/api/mcp" "$B/api/mcp|406||Access-Control-Expose-Headers: $expose" > "$TMP/responses.mcp-token-ok"
  audit_with_responses mcp-token-ok "$TMP/responses.mcp-token-ok"
  expect_clean mcp-token-ok "$TRANSPORT_SECTION" "chemins machine : « Expose-Headers: $expose » est le marqueur Mcp-Session-Id"
done

# Segments point bruts (`--path-as-is`) : jamais la réponse du backend MCP, dans les deux environnements. Préprod : 404/400 ou
# défi Basic ; prod : 404/400 ou défi qui n'est pas celui de /api/mcp (sans `resource_metadata`).
for dot_path in $DOT_PATHS; do
  mcp_marker='Access-Control-Expose-Headers: Mcp-Session-Id, WWW-Authenticate'
  for mode in avec sans; do
    for wrong in "406||Content-Type: text/plain@@$mcp_marker" "404||$mcp_marker" "401||$BEARER_CHALLENGE" "404||Allow: POST" "405||Allow: POST" "200||Content-Type: application/json" "200||Content-Type: text/html" "200||$HEALTHZ_SIGNATURE" "502||" "301||Location: /"; do
      with_response "$TMP/responses.nominal" "$B$dot_path" "$B$dot_path|$wrong" > "$TMP/responses.dot-bad"
      audit_with_responses dot-bad "$TMP/responses.dot-bad" "$mode"
      expect_failure_naming dot-bad "$TRANSPORT_SECTION" "$dot_path" "chemins machine ($mode Basic Auth) : $dot_path rendant « ${wrong%%|*} ${wrong##*|} » fait échouer l'audit"
    done
  done
  # Une absence de réponse n'est pas une preuve.
  grep -vF "$B$dot_path|" "$TMP/responses.nominal" > "$TMP/responses.dot-none"
  audit_with_responses dot-none "$TMP/responses.dot-none"
  expect_failure_naming dot-none "$TRANSPORT_SECTION" "$dot_path" "chemins machine : aucune réponse sur $dot_path fait échouer l'audit"
  for good in "404||Content-Type: application/json" "400||" ; do
    with_response "$TMP/responses.nominal" "$B$dot_path" "$B$dot_path|$good" > "$TMP/responses.dot-good"
    audit_with_responses dot-good "$TMP/responses.dot-good" avec
    expect_clean dot-good "$TRANSPORT_SECTION" "chemins machine (préprod) : $dot_path rendant ${good%%|*} est admis"
    audit_with_responses dot-good "$TMP/responses.dot-good" sans
    expect_clean dot-good "$TRANSPORT_SECTION" "chemins machine (prod) : $dot_path rendant ${good%%|*} est admis"
  done
  with_response "$TMP/responses.nominal" "$B$dot_path" "$B$dot_path|401||WWW-Authenticate: Basic realm=\"preprod\"" > "$TMP/responses.dot-basic"
  audit_with_responses dot-basic "$TMP/responses.dot-basic" avec
  expect_clean dot-basic "$TRANSPORT_SECTION" "chemins machine (préprod) : $dot_path derrière un défi Basic est admis"
  with_response "$TMP/responses.nominal" "$B$dot_path" "$B$dot_path|401||WWW-Authenticate: Bearer realm=\"x\"" > "$TMP/responses.dot-bearer"
  audit_with_responses dot-bearer "$TMP/responses.dot-bearer" avec
  expect_failure_naming dot-bearer "$TRANSPORT_SECTION" "$dot_path" "chemins machine (préprod) : $dot_path derrière un défi qui n'est pas Basic fait échouer l'audit"
  audit_with_responses dot-bearer "$TMP/responses.dot-bearer" sans
  expect_clean dot-bearer "$TRANSPORT_SECTION" "chemins machine (prod) : $dot_path derrière un défi qui n'est pas celui de /api/mcp est admis"
  # La sonde part brute : sans `--path-as-is` curl normaliserait le segment point avant l'envoi.
  dot_calls="$(probe_calls transport-ok "$B$dot_path")"
  if [ "$(grep -c . <<< "$dot_calls")" -eq 1 ] && [[ "$dot_calls" == *" --path-as-is "* ]]; then
    pass "chemins machine : la sonde de $dot_path part avec --path-as-is, en un appel"
  else
    fail "chemins machine : forme de la sonde de $dot_path" "appels : ${dot_calls:-aucun}"
  fi
done

# Sondes admettant un 200 (healthz, document du serveur d'autorisation, atteints par la normalisation de nginx) : 200 admis avec une ligne INFO,
# 404/400 admis ; jamais le marqueur du SDK MCP, `Allow: POST`, un défi de /api/mcp, ni un autre statut.
for admit_path in $ADMIT_PATHS; do
  mcp_marker='Access-Control-Expose-Headers: Mcp-Session-Id, WWW-Authenticate'
  for mode in avec sans; do
    for wrong in "406||Content-Type: text/plain@@$mcp_marker" "200||$mcp_marker" "404||$mcp_marker" "401||$BEARER_CHALLENGE" "200||Allow: POST" "405||Allow: POST" "502||" "301||Location: /" "500||"; do
      with_response "$TMP/responses.nominal" "$B$admit_path" "$B$admit_path|$wrong" > "$TMP/responses.admit-bad"
      audit_with_responses admit-bad "$TMP/responses.admit-bad" "$mode"
      expect_failure_naming admit-bad "$TRANSPORT_SECTION" "$admit_path" "chemins machine ($mode Basic Auth) : $admit_path rendant « ${wrong%%|*} ${wrong##*|} » fait échouer l'audit"
    done
  done
  grep -vF "$B$admit_path|" "$TMP/responses.nominal" > "$TMP/responses.admit-none"
  audit_with_responses admit-none "$TMP/responses.admit-none"
  expect_failure_naming admit-none "$TRANSPORT_SECTION" "$admit_path" "chemins machine : aucune réponse sur $admit_path fait échouer l'audit"
  # S5-2 : un 200 n'est admis qu'avec la signature de /healthz (text/plain, corps `ok`) ; le fallback SPA (text/html), un corps autre,
  # un corps vide, un autre type avec le bon corps sont des ECHEC.
  for wrong in "200||Content-Type: text/html@@X-Fake-Body: <!doctype html><html></html>" "200||Content-Type: text/plain" \
    "200||Content-Type: text/plain@@X-Fake-Body: autre chose" "200||Content-Type: text/html@@X-Fake-Body: ok" \
    "200||Content-Type: application/json@@X-Fake-Body: ok" "200||X-Fake-Body: ok"; do
    with_response "$TMP/responses.nominal" "$B$admit_path" "$B$admit_path|$wrong" > "$TMP/responses.admit-badsig"
    audit_with_responses admit-badsig "$TMP/responses.admit-badsig"
    expect_failure_naming admit-badsig "$TRANSPORT_SECTION" "$admit_path" "chemins machine : $admit_path rendant « ${wrong#*||} » (signature autre que /healthz) fait échouer l'audit"
  done
  for good in "404||Content-Type: application/json" "400||" "200||$HEALTHZ_SIGNATURE" "200||Content-Type: text/plain; charset=utf-8@@X-Fake-Body: ok"; do
    with_response "$TMP/responses.nominal" "$B$admit_path" "$B$admit_path|$good" > "$TMP/responses.admit-good"
    audit_with_responses admit-good "$TMP/responses.admit-good" avec
    expect_clean admit-good "$TRANSPORT_SECTION" "chemins machine : $admit_path rendant ${good%%|*} est admis"
  done
  # S6-N : le corps est jugé octet pour octet (`ok` suivi d'au plus UN saut de ligne, aucun CR), et un U+001E dans un en-tête ne découpe rien.
  for wrong in 'o\rk' 'ok\r\n\r\n' '\nok' 'ok\n\n' 'ok\r\n' 'ok\r' 'ok\0' 'ok\0\n' 'ok ' ' ok' 'ok\nok'; do
    with_response "$TMP/responses.nominal" "$B$admit_path" "$B$admit_path|200||Content-Type: text/plain@@X-Fake-Body-Raw: $wrong" > "$TMP/responses.admit-rawbody"
    audit_with_responses admit-rawbody "$TMP/responses.admit-rawbody"
    expect_failure_naming admit-rawbody "$TRANSPORT_SECTION" "$admit_path" "chemins machine : $admit_path rendant le corps brut « $wrong » fait échouer l'audit"
  done
  for good in 'ok' 'ok\n'; do
    with_response "$TMP/responses.nominal" "$B$admit_path" "$B$admit_path|200||Content-Type: text/plain@@X-Fake-Body-Raw: $good" > "$TMP/responses.admit-rawgood"
    audit_with_responses admit-rawgood "$TMP/responses.admit-rawgood" avec
    expect_clean admit-rawgood "$TRANSPORT_SECTION" "chemins machine : $admit_path rendant le corps brut « $good » est admis"
  done
  with_response "$TMP/responses.nominal" "$B$admit_path" "$B$admit_path|200||Content-Type: text/plain@@X-Fake-Body-Big: 8000000" > "$TMP/responses.admit-big"
  audit_with_responses admit-big "$TMP/responses.admit-big"
  expect_failure_naming admit-big "$TRANSPORT_SECTION" "$admit_path" "chemins machine : $admit_path rendant un corps de 8 Mo fait échouer l'audit (borné, sans avertissement)"
  for echo_h in "X-Echo: <RS>BODY" "X-Echo: a<RS>b" "X-Echo: <RS>"; do
    with_response "$TMP/responses.nominal" "$B$admit_path" "$B$admit_path|404||Content-Type: text/plain@@$echo_h@@$mcp_marker" > "$TMP/responses.admit-forged"
    audit_with_responses admit-forged "$TMP/responses.admit-forged" avec
    expect_failure_naming admit-forged "$TRANSPORT_SECTION" "$admit_path" "chemins machine : $admit_path avec « $echo_h » dans un en-tête et le marqueur MCP fait échouer l'audit"
    with_response "$TMP/responses.nominal" "$B$admit_path" "$B$admit_path|200||Content-Type: text/plain@@$echo_h@@X-Fake-Body: ok" > "$TMP/responses.admit-forged"
    audit_with_responses admit-forged "$TMP/responses.admit-forged" avec
    expect_failure_naming admit-forged "$TRANSPORT_SECTION" "$admit_path" "chemins machine : $admit_path 200 « ok » avec « $echo_h » dans un en-tête fait échouer l'audit"
  done
  # Le 200 est admis mais signalé : une ligne INFO le nomme, il ne passe pas sous silence.
  if grep -q 'INFO' <<< "$(section_of admit-good "$TRANSPORT_SECTION")" && grep -q "$admit_path" <<< "$(grep INFO "$TMP/admit-good.out")"; then
    pass "chemins machine : le 200 de $admit_path est signalé par une ligne INFO"
  else
    fail "chemins machine : INFO sur le 200 de $admit_path" "$(section_of admit-good "$TRANSPORT_SECTION")"
  fi
  admit_calls="$(probe_calls transport-ok "$B$admit_path")"
  if [ "$(grep -c . <<< "$admit_calls")" -eq 1 ] && [[ "$admit_calls" == *" --path-as-is "* ]]; then
    pass "chemins machine : la sonde de $admit_path part avec --path-as-is, en un appel"
  else
    fail "chemins machine : forme de la sonde de $admit_path" "appels : ${admit_calls:-aucun}"
  fi
done

# S6-N : `probe_headers_body` borne la LECTURE (64 Kio en octets, locale quelconque), ne dépend pas du code de sortie de curl une fois les
# en-têtes arrivés (23 quand `head` ferme le tube, délai dépassé en plein corps : 28) et ne laisse passer aucun NUL. Fonction extraite, jouée sous pipefail
# avec un curl de test qui écrit en-têtes puis un corps selon PB_MODE.
pb_fn="$(sed -n '/^probe_headers_body() {/,/^}/p' "$TOOLS/audit-prod.sh")"
mkdir -p "$TMP/pb-bin"
cat > "$TMP/pb-bin/curl" <<'FAKE'
#!/usr/bin/env bash
# Les pipelines des modes big et big-ascii sont coupés par le `head` de la fonction : sous SIGPIPE ignoré (runner GitHub), ils écrivent
# EPIPE sur stderr. Leurs 2>/dev/null gardent le stderr de la fonction propre, que l'assertion « sans erreur » surveille (NUL de bash) ;
# les cas exigent donc aussi un PLANCHER de taille, sinon un faux en panne (commande absente) sortirait peu et passerait.
# `exit 23` : le vrai curl, coupé par `head`, ignore SIGPIPE lui-même et sort en 23 (« Failure writing output ») ; la fonction l'absorbe.
case "$PB_MODE" in
  big) printf 'HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\n'; yes 'éééééééé' 2>/dev/null | head -c 20000000 2>/dev/null; exit 23 ;;
  big-ascii) printf 'HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\n'; head -c 20000000 /dev/zero 2>/dev/null | tr '\0' x 2>/dev/null; exit 23 ;;
  timeout) printf 'HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\nok\n'; exit 28 ;;
  refused) exit 7 ;;
  nul) printf 'HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\nok\0\n'; exit 0 ;;
  exported)
    # Quelles variables locales de la fonction m'ont été exportées ? Un test par NOM, jamais un listage de l'environnement.
    seen=''
    [ -n "${url+x}" ] && seen="${seen:+$seen,}url"
    [ -n "${dump+x}" ] && seen="${seen:+$seen,}dump"
    [ -n "${head+x}" ] && seen="${seen:+$seen,}head"
    [ -n "${body+x}" ] && seen="${seen:+$seen,}body"
    [ -n "${has_body+x}" ] && seen="${seen:+$seen,}has_body"
    printf 'HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\nseen=%s LC_ALL=%s\n' "${seen:-none}" "${LC_ALL-absent}"
    exit 0 ;;
esac
FAKE
chmod +x "$TMP/pb-bin/curl"
# Faux awk : `dump` et `head` n'existent pas encore quand curl part ; seuls `tr` puis `awk`, lancés en fin de fonction, peuvent les
# recevoir. Il note, par nom, ce qui lui parvient (mode « exported »), puis passe la main au vrai awk, par son chemin relevé ici, avant
# que `pb-bin` n'entre dans PATH (`PB_REAL_AWK`, passé par `pb_run`) : retirer la tête de PATH supposait `pb-bin` en premier, et un
# PATH réordonné par la fonction aurait rappelé le faux awk lui-même. `PB_REAL_AWK` n'est pas l'un des noms qu'il note.
PB_REAL_AWK="$(command -v awk)" || PB_REAL_AWK=''
cat > "$TMP/pb-bin/awk" <<'FAKE'
#!/usr/bin/env bash
if [ "$PB_MODE" = exported ]; then
  seen=''
  [ -n "${url+x}" ] && seen="${seen:+$seen,}url"
  [ -n "${dump+x}" ] && seen="${seen:+$seen,}dump"
  [ -n "${head+x}" ] && seen="${seen:+$seen,}head"
  [ -n "${body+x}" ] && seen="${seen:+$seen,}body"
  [ -n "${has_body+x}" ] && seen="${seen:+$seen,}has_body"
  printf 'seen=%s LC_ALL=%s\n' "${seen:-none}" "${LC_ALL-absent}" > "$PB_AWK_SEEN"
fi
[ -n "${PB_REAL_AWK:-}" ] || { echo 'faux awk : PB_REAL_AWK vide, vrai awk introuvable' >&2; exit 127; }
exec "$PB_REAL_AWK" "$@"
FAKE
chmod +x "$TMP/pb-bin/awk"
pb_run() { # <mode> : sortie de la fonction dans $TMP/pb.out, erreurs dans $TMP/pb.err, code dans $pb_rc
  # SIGPIPE ignoré, comme sur le runner GitHub (il le transmet ainsi et bash ne peut pas le rétablir) : le `head` de la fonction ferme
  # le tube, et tout pipeline interne du faux curl reçoit EPIPE au lieu de mourir en silence. Même verdict sur toute machine.
  # `CURL_OPTS_ANONYMOUS` est lu par la fonction chargée par `eval`, que shellcheck ne voit pas.
  # shellcheck disable=SC2034
  ( trap '' PIPE; set -uo pipefail; export LC_ALL=C.UTF-8; PATH="$TMP/pb-bin:$PATH"; CURL_OPTS_ANONYMOUS=(); eval "$pb_fn"; PB_MODE="$1" PB_AWK_SEEN="$TMP/pb.awk-seen" PB_REAL_AWK="$PB_REAL_AWK" probe_headers_body http://x/ ) > "$TMP/pb.out" 2> "$TMP/pb.err"
  pb_rc=$?
}
pb_run big-ascii
if [ "$pb_rc" -eq 0 ] && [ "$(wc -c < "$TMP/pb.out")" -ge 65000 ] && [ "$(wc -c < "$TMP/pb.out")" -le 66000 ] && [ ! -s "$TMP/pb.err" ] && grep -q '^200$' "$TMP/pb.out"; then
  pass "probe_headers_body : un corps de 20 Mo est borné à 64 Kio (octets), code 200 lu, sans erreur"
else
  fail "probe_headers_body : corps de 20 Mo" "rc=$pb_rc taille=$(wc -c < "$TMP/pb.out") err=$(head -c 200 "$TMP/pb.err")"
fi
pb_run big
if [ "$pb_rc" -eq 0 ] && [ "$(wc -c < "$TMP/pb.out")" -ge 65000 ] && [ "$(wc -c < "$TMP/pb.out")" -le 66000 ] && [ ! -s "$TMP/pb.err" ]; then
  pass "probe_headers_body : la borne compte des octets, pas des caractères (corps multi-octets de 20 Mo)"
else
  fail "probe_headers_body : borne en octets" "rc=$pb_rc taille=$(wc -c < "$TMP/pb.out") err=$(head -c 200 "$TMP/pb.err")"
fi
pb_run timeout
if [ "$pb_rc" -eq 0 ] && grep -q '^200$' "$TMP/pb.out" && grep -q 'BODY' "$TMP/pb.out"; then
  pass "probe_headers_body : curl en code 28 après les en-têtes ne vaut pas « aucune réponse »"
else
  fail "probe_headers_body : curl code 28 après les en-têtes" "rc=$pb_rc sortie=$(head -c 200 "$TMP/pb.out")"
fi
pb_run refused
if [ "$pb_rc" -eq 0 ] && [ ! -s "$TMP/pb.out" ]; then
  pass "probe_headers_body : curl sans aucune réponse (code 7) laisse une sortie vide"
else
  fail "probe_headers_body : curl code 7" "rc=$pb_rc sortie=$(head -c 200 "$TMP/pb.out")"
fi
pb_run nul
if [ "$pb_rc" -eq 0 ] && [ ! -s "$TMP/pb.err" ] && ! grep -q 'ok$' "$TMP/pb.out"; then
  pass "probe_headers_body : un octet NUL ne passe ni en avertissement bash ni en « ok » propre"
else
  fail "probe_headers_body : NUL" "rc=$pb_rc err=$(head -c 200 "$TMP/pb.err")"
fi
# Seule `LC_ALL` est exportée aux enfants (curl, head, tr, awk) : ni l'URL, ni les variables de travail de la fonction. `pb_run` exporte
# `C.UTF-8` avant : la fonction doit la ramener à `C` pour ses enfants. Le faux curl (corps) et le faux awk (fichier) répondent par nom.
rm -f "$TMP/pb.awk-seen"
pb_run exported
pb_curl_seen="$(grep -m1 '^seen=' "$TMP/pb.out")"
pb_awk_seen="$(cat "$TMP/pb.awk-seen" 2> /dev/null)"
if [ "$pb_rc" -eq 0 ] && [ "$pb_curl_seen" = 'seen=none LC_ALL=C' ] && [ "$pb_awk_seen" = 'seen=none LC_ALL=C' ]; then
  pass "probe_headers_body : seule LC_ALL=C est exportée à curl et à awk (ni url, dump, head, body, has_body)"
else
  fail "probe_headers_body : variables exportées aux enfants" "rc=$pb_rc curl: ${pb_curl_seen:-aucune ligne} ; awk: ${pb_awk_seen:-aucune ligne}"
fi

# Le marqueur se lit d'un seul bloc : sous `pipefail`, un `grep -q` qui sort avant la fin de `sed`/`tr` donnait SIGPIPE (141) et un
# faux « absent ». Une liste longue dont le jeton est en tête le provoque ; la fonction est extraite du script et jouée sous pipefail.
marker_fn="$(sed -n '/^has_mcp_backend_marker() {/,/^}/p' "$TOOLS/audit-prod.sh")"
big_expose="$( { printf 'Access-Control-Expose-Headers: Mcp-Session-Id'; yes ', X-Pad' | head -n 200000 | tr -d '\n'; printf '\n'; } )"
if ( set -o pipefail; eval "$marker_fn"; printf '%s\n' "$big_expose" | has_mcp_backend_marker ); then
  pass "marqueur MCP : un jeton en tête d'une très longue liste est vu sous pipefail (pas de SIGPIPE)"
else
  fail "marqueur MCP : lecture sous pipefail" "le marqueur en tête d'une liste de 200 000 jetons n'est pas vu (SIGPIPE ?)"
fi

# Même défaut pour le défi Basic et pour `Allow` : un `grep -q` en fin de pipeline sort au premier succès, l'amont (`sed`, `tr`) reçoit
# SIGPIPE sur une sortie de plus de 64 Kio et la fonction rend 141, lu « absent ». Verdict de l'audit : pour le défi Basic un FAUX OK
# (le défi Basic n'est pas vu, la sonde de chemin machine ne s'en alarme pas) ; pour `Allow: POST` attendu, une FAUSSE ALERTE (« sans Allow »)
# et, sur les sondes à segment point où sa présence est l'échec, un FAUX OK. Les fonctions sont extraites du script et jouées sous pipefail.
basic_fn="$(sed -n '/^has_basic_challenge() {/,/^}/p' "$TOOLS/audit-prod.sh")"
allow_fn="$(sed -n '/^has_allow_method() {/,/^}/p' "$TOOLS/audit-prod.sh")"
pad_lines="$(awk 'BEGIN { for (i = 0; i < 20000; i++) print "X-Pad: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }')"
big_basic="$(printf 'WWW-Authenticate: Basic realm="x"\n%s\n' "$pad_lines")"
big_allow="$(printf 'Allow: OPTIONS, POST\n%s\n' "$(awk 'BEGIN { for (i = 0; i < 20000; i++) print "Allow: GET, HEAD" }')")"
big_allow_missing="$(printf '%s\nAllow: GET\n' "$pad_lines")"
fn_rc=0
( set -o pipefail; eval "$basic_fn"; printf '%s\n' "$big_basic" | has_basic_challenge ) || fn_rc=$?
if [ "$fn_rc" -eq 0 ]; then pass "lecture sous pipefail : un défi Basic en tête de plus de 64 Kio est vu (pas de SIGPIPE)"; else fail "lecture sous pipefail : défi Basic en tête de plus de 64 Kio" "code $fn_rc (141 = SIGPIPE) au lieu de 0"; fi
fn_rc=0
( set -o pipefail; eval "$allow_fn"; printf '%s\n' "$big_allow" | has_allow_method POST ) || fn_rc=$?
if [ "$fn_rc" -eq 0 ]; then pass "lecture sous pipefail : Allow: POST en tête de plus de 64 Kio est vu (pas de SIGPIPE)"; else fail "lecture sous pipefail : Allow: POST en tête de plus de 64 Kio" "code $fn_rc (141 = SIGPIPE) au lieu de 0"; fi
# Le gros volume sans le jeton reste « absent » (code 1, pas 141), et un jeton tout à la fin est vu.
fn_rc=0
( set -o pipefail; eval "$basic_fn"; printf '%s\n' "$pad_lines" | has_basic_challenge ) || fn_rc=$?
if [ "$fn_rc" -eq 1 ]; then pass "lecture sous pipefail : sans défi Basic, gros volume, absent (code 1)"; else fail "défi Basic absent, gros volume" "code $fn_rc"; fi
fn_rc=0
( set -o pipefail; eval "$allow_fn"; printf '%s\n' "$big_allow_missing" | has_allow_method POST ) || fn_rc=$?
if [ "$fn_rc" -eq 1 ]; then pass "lecture sous pipefail : sans Allow: POST, gros volume, absent (code 1)"; else fail "Allow: POST absent, gros volume" "code $fn_rc"; fi

# Un domaine qui ne ressemble pas à un nom d'hôte (vide, fait de points, segment vide, tiret en bord de segment, schéma, chemin) : sortie 2,
# un message, et aucun appel à curl, dig ni openssl (sinon l'audit sonderait `https://` ou une URL invalide).
for bad_domain in '' . .. ... a..b -x.com x-.com .com a.com/x 'https://a.com' 'a b.com' localhost; do
  copy_tools domain-bad reelle
  AUDIT_TEST_DOMAIN="$bad_domain" run_audit domain-bad
  if [ "$rc" -eq 2 ] && [ ! -s "$TMP/domain-bad.calls" ] && grep -q 'nom d.hôte' "$TMP/domain-bad.err"; then
    pass "domaine « $bad_domain » : refusé (sortie 2, message, aucun appel d'outil)"
  else
    fail "domaine « $bad_domain » refusé" "rc=$rc ; appels : $(cat "$TMP/domain-bad.calls") ; stderr : $(cat "$TMP/domain-bad.err")"
  fi
done

# 6quater n'est pas sautée en silence sur la préprod : sans la Basic Auth portée, un hôte `preprod.` fait ÉCHOUER la section ;
# ailleurs (prod, hôte de test) rien ne change.
# Les réponses nominales sont celles du domaine de préprod DU TEST : toute autre sonde réussit, la branche est la seule source d'échec.
sed -e 's#//example\.invalid#//preprod.example.invalid#g' "$TMP/responses.nominal" > "$TMP/responses.preprod"
# Le domaine se normalise (minuscules, point final retiré) avant le `case` et les URL : `Preprod.…` et `preprod.….` sont la préprod.
for preprod_spelling in preprod.example.invalid Preprod.example.invalid preprod.example.invalid. PREPROD.EXAMPLE.INVALID.; do
  copy_tools scope-skip reelle
  FAKE_CURL_RESPONSES="$TMP/responses.preprod" AUDIT_TEST_DOMAIN="$preprod_spelling" run_audit scope-skip
  expect_failure_naming scope-skip "$SCOPE_SECTION" "Basic Auth" "préprod (« $preprod_spelling ») sans Basic Auth portée : la section de portée échoue (pas de saut silencieux) et dit quoi poser"
  scope_echecs="$(section_of scope-skip "$SCOPE_SECTION" | grep -c 'ECHEC' || true)"
  transport_echecs="$(section_of scope-skip "$TRANSPORT_SECTION" | grep -c 'ECHEC' || true)"
  if [ "$scope_echecs" -eq 1 ] && [ "$transport_echecs" -eq 0 ] && grep -q 'OK' <<< "$(section_of scope-skip "$TRANSPORT_SECTION")"; then
    pass "préprod (« $preprod_spelling ») : l'échec de la section de portée est le seul ; les sondes des chemins machine passent sur le domaine normalisé"
  else
    fail "préprod (« $preprod_spelling ») : une seule source d'échec" "section de portée : $scope_echecs ECHEC ; chemins machine : $transport_echecs ECHEC ; $(section_of scope-skip "$TRANSPORT_SECTION" | head -3)"
  fi
done
# Le compteur : l'ECHEC imprimé ne suffit pas (l'audit sort 1 par d'autres échecs), la branche doit AUSSI compter. Même jeu de réponses,
# un hôte qui n'est pas la préprod : un échec bloquant de moins, exactement celui de la branche.
sed -e 's#//example\.invalid#//autre.example.invalid#g' "$TMP/responses.nominal" > "$TMP/responses.autre"
copy_tools scope-count reelle
FAKE_CURL_RESPONSES="$TMP/responses.autre" AUDIT_TEST_DOMAIN=autre.example.invalid run_audit scope-count
other_count="$(sed -n 's/^Échecs bloquants : //p' "$TMP/scope-count.out")"
FAKE_CURL_RESPONSES="$TMP/responses.preprod" AUDIT_TEST_DOMAIN=preprod.example.invalid run_audit scope-skip
preprod_count="$(sed -n 's/^Échecs bloquants : //p' "$TMP/scope-skip.out")"
if [ -n "$other_count" ] && [ -n "$preprod_count" ] && [ "$preprod_count" -eq $((other_count + 1)) ]; then
  pass "préprod sans Basic Auth : la branche compte exactement un échec bloquant de plus qu'un hôte ordinaire ($preprod_count contre $other_count)"
else
  fail "préprod sans Basic Auth : l'échec est compté" "préprod : ${preprod_count:-?} ; hôte ordinaire : ${other_count:-?}"
fi
if [ -z "$(section_of scope-prod "$SCOPE_SECTION")" ]; then
  pass "hôte non préprod sans Basic Auth : la section de portée reste muette (rien ne change)"
else
  fail "hôte non préprod sans Basic Auth" "$(section_of scope-prod "$SCOPE_SECTION")"
fi

# Le faux curl ne pose `#H` qu'UNE fois, quel que soit le nombre de -H de l'appel.
printf '%s|200||X: y\n' 'https://example.invalid/deux#H' > "$TMP/responses.twoH"
if FAKE_CALLS="$TMP/twoH.calls" FAKE_CURL_RESPONSES="$TMP/responses.twoH" "$TMP/bin/curl" -H 'A: 1' -H 'B: 2' -D - -o /dev/null https://example.invalid/deux > "$TMP/twoH.out" 2>/dev/null \
   && grep -q 'X: y' "$TMP/twoH.out"; then
  pass "faux curl : deux -H cherchent toujours URL#H (une seule fois)"
else
  fail "faux curl : deux -H" "sortie : $(cat "$TMP/twoH.out" 2>/dev/null)"
fi

# Pour tous ces runs : chaque appel part avec -q d'abord et des options de la liste, aucune sonde anonyme ne porte -K, --proto ni --noproxy,
# et les sondes de la préprod (le run authentifié) sont bien parties.
all_problems=""
anonymous_with_k=""
for run in scope-ok scope-prod transport-ok transport-prod; do
  all_problems+="$(audit_call_problems "$run")"
done
for probe_url in "$B/" "$B/fr/oauth/consent" "$B/api/oauth/authorize" "$B/api/oauth/consent" "$B/api/me/mcp-connections" "$B/api/login_check" "$B/api/backoffice" "$B/api/mcp/" "$B/api/oauth/token/" "$B/api/oauth/tokenx" "$B/api/mcp" \
  "$B/api/oauth/revoke/" "$B/api/oauth/revokex" "$B/api/mcpx" "$B/api/oauth" "$B/api/oauth/" \
  "$B/api/oauth/token" "$B/api/oauth/revoke" "$B/api/backoffice/../mcp" "$B/api/backoffice/%2e%2e/mcp" "$B/api/x/..%2Fmcp" "$H/.well-known/oauth-protected-resource/api/mcp" \
  "$B/api/backoffice/../oauth/token" "$B/api/backoffice/%2e%2e/oauth/token" "$B/api/backoffice/../oauth/revoke" \
  "$B/api/backoffice/../../.well-known/oauth-protected-resource/api/mcp" "$B/api/backoffice/%2e%2e/%2e%2e/.well-known/oauth-protected-resource/api/mcp" \
  "$B/api/./mcp" "$B/api//mcp" "$B/api/backoffice/../../healthz" "$B/api/backoffice/../../.well-known/oauth-authorization-server/api/oauth" \
  "$H/.well-known/oauth-authorization-server/api/oauth" "$H/api/oauth/token" "$H/api/mcp" "$H/api/oauth/revoke"; do
  probes_seen="$(probe_calls scope-ok "$probe_url")"
  if [ -z "$probes_seen" ]; then
    anonymous_with_k+="aucun appel noté pour $probe_url | "
  elif has_k <<< "$probes_seen" || has_proto <<< "$probes_seen" || has_noproxy <<< "$probes_seen"; then
    anonymous_with_k+="${probes_seen//$'\n'/ | } | "
  fi
done
if [ -z "$all_problems" ] && [ -z "$anonymous_with_k" ]; then
  pass "sondes #653 : -q d'abord, options de la liste, une URL ; aucune sonde anonyme ne porte -K, --proto ni --noproxy"
else
  fail "sondes #653 : forme des appels" "${all_problems:-} ${anonymous_with_k:-}"
fi

echo
if [ "$failures" -gt 0 ]; then echo "$failures échec(s)"; exit 1; fi
echo "Tous les cas passent."
