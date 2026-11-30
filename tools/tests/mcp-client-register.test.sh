#!/usr/bin/env bash
#
# mcp-client-register.test.sh
# ---------------------------------------------------------------------------
# Test hors ligne de tools/mcp-client-register.sh (issue #653, audit série 3 :
# F4, F5, interruption). Le script est copié dans une arborescence temporaire
# (TMP/tools/) à côté d'un FAUX tools/run-job.sh : sa racine, déduite de son
# emplacement, est celle du faux. Un faux `kubectl`, en tête du PATH, note
# chacun de ses appels dans TMP/case/calls ; son comportement vient de FAKE_*.
# Aucun appel réseau, aucun cluster.
#
# Ce qui est pincé :
#   - arguments refusés (statut 2) AVANT tout appel à kubectl : namespace hors
#     preprod/prod, dossier absent, dossier sans client-id / name /
#     redirect-uris ;
#   - garde « Job actif » : un Job actif arrête tout sans delete, sans create,
#     sans run-job ; NotFound (sortie vide) ou Job Complete / Failed laissent
#     passer ; toute autre erreur (Forbidden) arrête sans rien supprimer ;
#   - IMAGE vide : arrêt avant la création de la ConfigMap ;
#   - un `create` en échec : la ConfigMap n'est pas supprimée après coup (elle
#     n'est pas la nôtre) et run-job n'est pas lancé ;
#   - succès : la ConfigMap créée par le script est supprimée à la fin, et ne
#     contient que les trois fichiers attendus ;
#   - SIGINT pendant run-job : le Job est arrêté AVANT la suppression de la
#     ConfigMap, le répertoire temporaire est supprimé, statut 130.
#
# Usage :  tools/tests/mcp-client-register.test.sh
# ---------------------------------------------------------------------------
set -euo pipefail

TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$TOOLS/mcp-client-register.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT

failures=0
pass() { printf '  ok   %s\n' "$1"; }
fail() { printf '  FAIL %s\n       %s\n' "$1" "$2"; failures=$((failures + 1)); }

mkdir -p "$TMP/tools" "$TMP/bin" "$TMP/k8s/base"
cp "$SCRIPT" "$TMP/tools/mcp-client-register.sh" 2> /dev/null || true
: > "$TMP/k8s/base/mcp-client-register-job.yaml"

# Faux kubectl : journal des appels, comportement par FAKE_*.
cat > "$TMP/bin/kubectl" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_DIR/calls"
case " $* " in
  *" config current-context "*) printf '%s\n' "${FAKE_CONTEXT-fake-ctx}" ;;
  *" delete job "*)
    : > "$FAKE_DIR/delete-job-started"
    [ -z "${FAKE_DELETE_SLEEP:-}" ] || sleep "$FAKE_DELETE_SLEEP" ;;
  *" get job backend-mcp-client-register --ignore-not-found -o name "*)
    [ "${FAKE_GET_EXIT:-0}" -eq 0 ] || { echo "Error from server (Forbidden)" >&2; exit "$FAKE_GET_EXIT"; }
    printf '%s' "${FAKE_EXISTING:-}" ;;
  *" get job backend-mcp-client-register -o "*) printf '%s' "${FAKE_CONDITIONS:-}" ;;
  *" get deploy backend "*) printf '%s' "${FAKE_IMAGE-registry.example/backend:1}" ;;
  *" create configmap "*)
    : > "$FAKE_DIR/create-started"
    [ -z "${FAKE_CREATE_SLEEP:-}" ] || sleep "$FAKE_CREATE_SLEEP"
    [ "${FAKE_CREATE_EXIT:-0}" -eq 0 ] || exit "$FAKE_CREATE_EXIT"
    all="$*"
    dir="${all##*--from-file=}"
    ls "$dir" | tr '\n' ' ' > "$FAKE_DIR/cm-files"
    printf '%s' "$dir" > "$FAKE_DIR/cm-dir" ;;
  *" logs "*) echo "journal du Job" ;;
esac
exit 0
FAKE
# Faux run-job.sh : note l'appel, signale son démarrage, dort si demandé.
cat > "$TMP/tools/run-job.sh" <<'FAKE'
#!/usr/bin/env bash
printf 'RUNJOB %s\n' "$*" >> "$FAKE_DIR/calls"
: > "$FAKE_DIR/started"
[ -z "${FAKE_RUNJOB_SLEEP:-}" ] || sleep "$FAKE_RUNJOB_SLEEP"
exit "${FAKE_RUNJOB_EXIT:-0}"
FAKE
chmod +x "$TMP/bin/kubectl" "$TMP/tools/run-job.sh"

# Dossier de valeurs valide.
VALUES="$TMP/values"
mkdir -p "$VALUES"
printf '%s' 'client.example' > "$VALUES/client-id"
printf '%s' 'Client Example' > "$VALUES/name"
printf '%s\n' 'https://client.example/callback' > "$VALUES/redirect-uris"

FAKE_DIR="$TMP/case"
export FAKE_DIR
status=0

# reset_case : journal et marqueurs vides.
reset_case() {
  rm -rf "${FAKE_DIR:?}"
  mkdir -p "$FAKE_DIR"
  : > "$FAKE_DIR/calls"
}

# run_case <ns> <dossier> [VAR=valeur …] : statut dans $status, sortie dans $TMP/out.
# L'entrée standard porte la réponse à la confirmation du contexte (CONFIRM,
# « fake-ctx » par défaut, nom que le faux kubectl renvoie).
run_case() {
  local ns="$1" dir="$2"
  shift 2
  reset_case
  status=0
  env PATH="$TMP/bin:$PATH" "$@" \
    bash "$TMP/tools/mcp-client-register.sh" "$ns" "$dir" \
    < <(printf '%s\n' "${CONFIRM-fake-ctx}") > "$TMP/out" 2>&1 || status=$?
}

calls() { cat "$FAKE_DIR/calls"; }
count() { calls | grep -cE -- "$1" || true; }

# check <nom> <commande…> : réussit si la commande réussit.
check() {
  if "${@:2}"; then pass "$1"; else fail "$1" "statut $status ; appels : $(calls | tr '\n' '|') ; sortie : $(head -c 300 "$TMP/out")"; fi
}
refused_before_kubectl() { [ "$status" -eq 2 ] && [ ! -s "$FAKE_DIR/calls" ]; }
stopped_untouched() { [ "$status" -ne 0 ] && [ "$(count 'delete|create|RUNJOB')" -eq 0 ]; }

# --- Arguments : statut 2, aucun appel à kubectl ---------------------------
run_case staging "$VALUES"
check "namespace hors preprod/prod : statut 2, aucun appel" refused_before_kubectl

run_case preprod "$TMP/absent"
check "dossier absent : statut 2, aucun appel" refused_before_kubectl

for missing in client-id name redirect-uris; do
  incomplete="$TMP/incomplete-$missing"
  cp -r "$VALUES" "$incomplete"
  rm "${incomplete:?}/${missing:?}"
  run_case preprod "$incomplete"
  check "dossier sans $missing : statut 2, aucun appel" refused_before_kubectl
done

# --- Garde « Job actif » ----------------------------------------------------
run_case preprod "$VALUES" FAKE_EXISTING=job.batch/backend-mcp-client-register FAKE_CONDITIONS=
check "Job actif : statut != 0, ni delete, ni create, ni run-job" stopped_untouched

run_case preprod "$VALUES"
succeeded_and_cleaned() { [ "$status" -eq 0 ] && [ "$(count '^RUNJOB preprod ')" -eq 1 ] && [ "$(count 'delete configmap')" -ge 2 ]; }
check "NotFound : le Job est lancé et la ConfigMap supprimée" succeeded_and_cleaned
cm_deleted_after_runjob() {
  local run del
  run="$(calls | grep -n '^RUNJOB' | tail -1 | cut -d: -f1)"
  del="$(calls | grep -n 'delete configmap' | tail -1 | cut -d: -f1)"
  [ "$run" -lt "$del" ]
}
check "NotFound : la dernière suppression de ConfigMap suit run-job" cm_deleted_after_runjob
cm_has_three_files() { [ "$(cat "$FAKE_DIR/cm-files")" = 'client-id name redirect-uris ' ]; }
check "NotFound : la ConfigMap ne porte que les trois fichiers" cm_has_three_files
tmpdir_gone() { [ ! -e "$(cat "$FAKE_DIR/cm-dir")" ]; }
check "NotFound : le répertoire temporaire est supprimé" tmpdir_gone

run_case preprod "$VALUES" FAKE_EXISTING=job.batch/backend-mcp-client-register FAKE_CONDITIONS=Complete
check "Job Complete : suivi, ConfigMap supprimée" succeeded_and_cleaned

run_case prod "$VALUES" FAKE_EXISTING=job.batch/backend-mcp-client-register FAKE_CONDITIONS=Failed
runjob_prod() { [ "$status" -eq 0 ] && [ "$(count '^RUNJOB prod ')" -eq 1 ]; }
check "Job Failed en prod : suivi, run-job vise prod" runjob_prod

run_case preprod "$VALUES" FAKE_GET_EXIT=1
check "Forbidden (statut 1) : arrêt, aucun delete, ni create, ni run-job" stopped_untouched

# --- IMAGE, create, run-job --------------------------------------------------
run_case preprod "$VALUES" FAKE_IMAGE=
check "IMAGE vide : arrêt avant create, aucune suppression" stopped_untouched

run_case preprod "$VALUES" FAKE_CREATE_EXIT=1
create_failed() { [ "$status" -ne 0 ] && [ "$(count 'delete configmap')" -eq 2 ] && [ "$(count RUNJOB)" -eq 0 ]; }
check "create en échec : suppression préalable puis nettoyage (--ignore-not-found), pas de run-job" create_failed

run_case preprod "$VALUES" FAKE_RUNJOB_EXIT=3
runjob_failed() { [ "$status" -eq 3 ] && [ "$(count 'delete configmap')" -eq 2 ]; }
check "run-job en échec (3) : statut 3, ConfigMap supprimée" runjob_failed

# --- Fichiers ordinaires seulement (S4-6) -------------------------------------
bad="$TMP/bad-link"; cp -r "$VALUES" "$bad"; rm "$bad/name"; ln -s "$VALUES/name" "$bad/name"
run_case preprod "$bad"
check "lien symbolique à la place d'un fichier : statut 2, aucun appel" refused_before_kubectl

bad="$TMP/bad-dir"; cp -r "$VALUES" "$bad"; rm "$bad/name"; mkdir "$bad/name"; : > "$bad/name/x"
run_case preprod "$bad"
check "dossier à la place d'un fichier : statut 2, aucun appel" refused_before_kubectl

bad="$TMP/bad-big"; cp -r "$VALUES" "$bad"; head -c 4097 /dev/zero | tr '\0' 'a' > "$bad/name"
run_case preprod "$bad"
check "fichier de plus de 4 Kio : statut 2, aucun appel" refused_before_kubectl

mkdir -p "$TMP/work"; cp -r "$VALUES" "$TMP/work/-t"
( cd "$TMP/work" && run_case preprod "-t" && cp "$TMP/out" "$TMP/out.dash" && echo "$status" > "$TMP/status.dash" ) || true
dash_ok() { [ "$(cat "$TMP/status.dash")" -eq 0 ]; }
status=$(cat "$TMP/status.dash")
check "dossier nommé « -t » : accepté" dash_ok

# --- Confirmation du contexte (S4-7) -------------------------------------------
ctx_shown() { grep -qF 'fake-ctx' "$TMP/out" && grep -qF 'preprod' "$TMP/out"; }
run_case preprod "$VALUES"
check "le contexte et le namespace sont affichés" ctx_shown
no_write() { [ "$status" -eq 2 ] && [ "$(count 'delete|create|RUNJOB|get ')" -eq 0 ]; }
CONFIRM=autre-contexte run_case preprod "$VALUES"
check "contexte mal retapé : statut 2, aucune écriture ni lecture" no_write
CONFIRM='' run_case preprod "$VALUES"
check "réponse vide : statut 2, aucune écriture" no_write
reset_case; status=0
env PATH="$TMP/bin:$PATH" bash "$TMP/tools/mcp-client-register.sh" preprod "$VALUES" < /dev/null > "$TMP/out" 2>&1 || status=$?
check "entrée fermée : statut 2, aucune écriture" no_write
# Bloc collé (préprod puis prod) : la ligne suivante est lue comme réponse.
reset_case; status=0
printf '%s\n' "env PATH=x bash $TMP/tools/mcp-client-register.sh prod $VALUES" | env PATH="$TMP/bin:$PATH" \
  bash "$TMP/tools/mcp-client-register.sh" preprod "$VALUES" > "$TMP/out" 2>&1 || status=$?
check "bloc collé : la ligne suivante n'est pas le contexte, échec sûr" no_write

# --- ConfigMap : signal pendant le create (S4-5) -------------------------------
reset_case
status="$(FAKE_CREATE_SLEEP=30 PATH="$TMP/bin:$PATH" TMP_SCRIPT="$TMP/tools/mcp-client-register.sh" VALUES="$VALUES" MARK=create-started \
  python3 -I - <<'PY'
import os, signal, subprocess, time
p = subprocess.Popen(["bash", os.environ["TMP_SCRIPT"], "preprod", os.environ["VALUES"]],
                     stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
p.stdin.write(b"fake-ctx\n"); p.stdin.close()
marker = os.path.join(os.environ["FAKE_DIR"], os.environ["MARK"])
for _ in range(100):
    if os.path.exists(marker):
        break
    time.sleep(0.1)
os.killpg(p.pid, signal.SIGINT)
try:
    print(p.wait(timeout=20))
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    print("timeout")
PY
)"
cm_after_create="$(awk '/create configmap/{c=NR} /delete configmap/{d=NR} END{print (d>c)?"yes":"no"}' "$FAKE_DIR/calls")"
if [ "$status" = 130 ] && [ "$cm_after_create" = yes ]; then
  pass "signal pendant create : la ConfigMap est supprimée après coup"
else
  fail "signal pendant create : la ConfigMap est supprimée après coup" "statut $status ; appels : $(tr '\n' '|' < "$FAKE_DIR/calls")"
fi

# --- SIGINT pendant run-job ---------------------------------------------------
reset_case
status="$(FAKE_RUNJOB_SLEEP=30 FAKE_DELETE_SLEEP=2 PATH="$TMP/bin:$PATH" TMP_SCRIPT="$TMP/tools/mcp-client-register.sh" VALUES="$VALUES" \
  python3 -I - <<'PY'
import os, signal, subprocess, time
# Nouvelle session : le script et son faux run-job forment un groupe, comme
# sous le terminal ; killpg imite le Ctrl-C (un `&` simple ferait ignorer SIGINT).
p = subprocess.Popen(["bash", os.environ["TMP_SCRIPT"], "preprod", os.environ["VALUES"]],
                     stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=open(os.path.join(os.environ["FAKE_DIR"], "stderr"), "wb"),
                     start_new_session=True)
p.stdin.write(b"fake-ctx\n"); p.stdin.close()
marker = os.path.join(os.environ["FAKE_DIR"], "started")
for _ in range(100):
    if os.path.exists(marker):
        break
    time.sleep(0.1)
os.killpg(p.pid, signal.SIGINT)
# Second signal pendant l'arrêt du Job : ne doit pas relancer l'arrêt.
marker2 = os.path.join(os.environ["FAKE_DIR"], "delete-job-started")
for _ in range(100):
    if os.path.exists(marker2):
        break
    time.sleep(0.1)
os.killpg(p.pid, signal.SIGINT)
try:
    print(p.wait(timeout=20))
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    print("timeout")
PY
)"
job_stop="$(grep -nF 'delete job backend-mcp-client-register' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1 || true)"
cm_last="$(grep -nF 'delete configmap' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1 || true)"
if [ "$status" = 130 ]; then pass "SIGINT : statut 130"; else fail "SIGINT : statut 130" "statut $status"; fi
if [ -n "$job_stop" ] && [ -n "$cm_last" ] && [ "$job_stop" -lt "$cm_last" ]; then
  pass "SIGINT : le Job est arrêté avant la suppression de la ConfigMap"
else
  fail "SIGINT : le Job est arrêté avant la suppression de la ConfigMap" "appels : $(tr '\n' '|' < "$FAKE_DIR/calls")"
fi
if grep -qF 'delete job backend-mcp-client-register --ignore-not-found --cascade=foreground --wait=true --timeout=90s' "$FAKE_DIR/calls"; then
  pass "SIGINT : arrêt du Job au premier plan (cascade=foreground, timeout)"
else
  fail "SIGINT : arrêt du Job au premier plan (cascade=foreground, timeout)" "appels : $(tr '\n' '|' < "$FAKE_DIR/calls")"
fi
if [ "$(grep -cF 'delete job' "$FAKE_DIR/calls")" -eq 1 ]; then
  pass "SIGINT : un second signal ne ré-entre pas dans l'arrêt"
else
  fail "SIGINT : un second signal ne ré-entre pas dans l'arrêt" "appels : $(tr '\n' '|' < "$FAKE_DIR/calls")"
fi
if grep -qiF 'incertaine' "$FAKE_DIR/stderr" && grep -qF 'backoffice' "$FAKE_DIR/stderr"; then
  pass "SIGINT : issue déclarée incertaine, vérification au backoffice demandée"
else
  fail "SIGINT : issue déclarée incertaine" "stderr : $(head -c 300 "$FAKE_DIR/stderr")"
fi
if [ -s "$FAKE_DIR/cm-dir" ] && [ ! -e "$(cat "$FAKE_DIR/cm-dir")" ]; then
  pass "SIGINT : répertoire temporaire supprimé"
else
  fail "SIGINT : répertoire temporaire supprimé" "cm-dir absent ou encore présent"
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures échec(s)."
  exit 1
fi
echo "mcp-client-register.sh : tous les contrôles passent."
