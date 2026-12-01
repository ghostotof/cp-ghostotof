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
#   - un `create` en échec, quel que soit son message (celui de kubectl 1.35
#     pour un conflit compris) : la ConfigMap n'est pas supprimée après coup
#     (elle n'est pas la nôtre) et run-job n'est pas lancé ; le nettoyage ne
#     supprime que la ConfigMap de notre uid ou de notre gestionnaire de
#     champs (série 7, S6-A) — le faux kubectl simule l'état du serveur ;
#   - SIGINT pendant le `create`, ConfigMap encore introuvable : commande de
#     suppression donnée à titre préventif ; rien de tel pour un `create` en
#     échec non interrompu (S7-4) ;
#   - run-job en échec : ConfigMap laissée si le Job relu est actif ou
#     illisible (S6-B) ;
#   - RUN_JOB_KUBECTL, WAIT_ROLLOUT_KUBECTL, RUN_JOB_WAIT, WAIT_ROLLOUT_SLEEP,
#     WAIT_ROLLOUT_CLOCK et BASH_ENV (S7-5) exportés, TMPDIR à deux-points
#     (S6-C) ou relatif (S7-1), fonction `kubectl` exportée et kubectl en
#     chemin relatif (S6-D) : sans effet ou refusés ;
#   - fichier de 5 Mo : copie bornée, refus « plus de 4 Kio » (S6-I) ;
#   - SIGINT pendant une copie bloquée (faux dd) : arrêt en moins de 3 s, sans
#     « copie impossible » ni appel kubectl (S7-3, timeout --foreground) ;
#   - succès : la ConfigMap créée par le script est supprimée à la fin, et ne
#     contient que les trois fichiers attendus ;
#   - SIGINT pendant run-job : le Job est arrêté AVANT la suppression de la
#     ConfigMap, le répertoire temporaire est supprimé, statut 130 ;
#   - commande de suppression affichée : contexte quoté, rejouable telle quelle
#     avec une espace et une apostrophe (série 8) ;
#   - SIGINT pendant la relecture du Job après un run-job en échec (série 8) :
#     le Job est arrêté avant toute suppression de la ConfigMap, l'issue est
#     déclarée incertaine ; arrêt en échec, la ConfigMap reste, avec sa commande.
#
# Usage :  tools/tests/mcp-client-register.test.sh
# ---------------------------------------------------------------------------
set -euo pipefail

TOOLS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$TOOLS/mcp-client-register.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT
# Chemin physique de TMP : le script calcule sa racine par `cd -P` et `pwd -P`,
# un TMPDIR derrière un lien symbolique la donnerait sinon sous un autre nom.
troot="$(cd "$TMP" && pwd -P)"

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
# FAKE_GO : imiter le vrai kubectl (Go), mesuré sur kubectl 1.35. Un INT ou un
# HUP ignoré par le parent le reste ; un TERM ignoré, non (Go le rétablit : le
# kubectl meurt) ; une écriture sur fd 1 ou 2 dans un tube sans lecteur le tue
# par SIGPIPE, même ignoré. Un bash ne peut pas rétablir un signal ignoré à son
# entrée : l'attente et l'écriture passent donc par python3, qui le peut, et dont
# le statut (143, 141) devient celui du faux kubectl.
# pause <secondes> [<marqueur>] : le marqueur est posé une fois l'attente armée,
# TERM rétabli (sous FAKE_GO, par python3 lui-même). Un signal envoyé dès le
# marqueur « …-started », posé par bash avant python3, pouvait tomber avant ce
# rétablissement : ignoré (hérité), l'attente aboutissait, le cas échouait selon
# la charge (série 12, reproduit en retardant python3 d'une demi-seconde).
pause() {
  if [ -n "${FAKE_GO:-}" ]; then
    python3 -I -c 'import os, signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_DFL)
if sys.argv[2]:
    open(os.path.join(os.environ["FAKE_DIR"], sys.argv[2]), "w").close()
time.sleep(float(sys.argv[1]))' "$1" "${2:-}"
  else
    [ -z "${2:-}" ] || : > "$FAKE_DIR/$2"
    sleep "$1"
  fi
}
go_print() { # sortie de kubectl après un succès (« … deleted »), sous FAKE_GO seulement
  [ -z "${FAKE_GO:-}" ] || python3 -I -c 'import signal, sys; signal.signal(signal.SIGPIPE, signal.SIG_DFL); sys.stdout.write(sys.argv[1] + "\n"); sys.stdout.flush()' "$1"
}
# FAKE_GO_WARN : un avertissement sur stderr avec la réponse (en-tête Warning de
# l'API, ligne klog de limitation côté client), lui aussi mortel dans un tube
# sans lecteur.
go_warn() {
  [ -z "${FAKE_GO_WARN:-}" ] || python3 -I -c 'import signal, sys; signal.signal(signal.SIGPIPE, signal.SIG_DFL); sys.stderr.write(sys.argv[1] + "\n"); sys.stderr.flush()' "$1"
}
# Tout appel autre que la lecture du contexte doit porter le contexte confirmé :
# sinon un `use-context` lancé ailleurs le ferait partir sur un autre cluster.
case " $* " in
  *" config current-context "*) ;;
  " --context ${FAKE_CONTEXT-fake-ctx} "*) ;;
  *) printf '%s\n' "$*" >> "$FAKE_DIR/noctx" ;;
esac
case " $* " in
  *" config current-context "*)
    # Le contexte courant change après le premier appel (autre terminal).
    if [ -e "$FAKE_DIR/ctx-read" ]; then printf '%s\n' autre-cluster; else
      : > "$FAKE_DIR/ctx-read"; printf '%s\n' "${FAKE_CONTEXT-fake-ctx}"
    fi
    # Source remplacée pendant l'invite : lien, puis fichier énorme.
    if [ -n "${FAKE_MUTATE_DIR:-}" ]; then
      rm -f "$FAKE_MUTATE_DIR/name" "$FAKE_MUTATE_DIR/client-id"
      head -c 900000 /dev/zero | tr '\0' a > "$FAKE_MUTATE_DIR/name"
      ln -s /etc/hostname "$FAKE_MUTATE_DIR/client-id"
    fi ;;
  *" delete job "*)
    : > "$FAKE_DIR/delete-job-started"
    [ -z "${FAKE_DELETE_SLEEP:-}" ] || pause "$FAKE_DELETE_SLEEP" delete-job-armed || exit $?
    [ "${FAKE_DELETE_JOB_EXIT:-0}" -eq 0 ] || { echo "Error from server (Forbidden): jobs.batch refusé" >&2; exit "$FAKE_DELETE_JOB_EXIT"; }
    go_warn 'Warning: client-side throttling' || exit $?
    go_print 'job.batch "backend-mcp-client-register" deleted' || exit $?
    exit 0 ;;
  *" get job backend-mcp-client-register --ignore-not-found -o name "*)
    [ "${FAKE_GET_EXIT:-0}" -eq 0 ] || { echo "Error from server (Forbidden)" >&2; exit "$FAKE_GET_EXIT"; }
    printf '%s' "${FAKE_EXISTING:-}" ;;
  *" get job backend-mcp-client-register -o "*) printf '%s' "${FAKE_CONDITIONS:-}" ;;
  *" get job backend-mcp-client-register --ignore-not-found -o jsonpath="*)
    # Relecture du Job après l'échec de run-job : « nom conditions », vide si NotFound.
    : > "$FAKE_DIR/job-after-started"
    [ -z "${FAKE_JOB_AFTER_SLEEP:-}" ] || sleep "$FAKE_JOB_AFTER_SLEEP"
    printf '%s' "${FAKE_JOB_AFTER:-}"
    [ "${FAKE_JOB_AFTER_EXIT:-0}" -eq 0 ] || { echo "Unable to connect to the server" >&2; exit "$FAKE_JOB_AFTER_EXIT"; } ;;
  *" get deploy backend "*) printf '%s' "${FAKE_IMAGE-registry.example/backend:1}" ;;
  *" create configmap "*)
    : > "$FAKE_DIR/create-started"
    all="$*"
    # Gestionnaire de champs passé au create (--field-manager=…), s'il y en a un.
    manager=""
    case "$all" in *"--field-manager="*) manager="${all##*--field-manager=}"; manager="${manager%% *}" ;; esac
    # Côté serveur, la ConfigMap existe dès que le create est accepté, avant le
    # retour de kubectl : uid et gestionnaires, tels que `get` les lira.
    # FAKE_CREATE_LATE : la requête n'est pas encore traitée quand le nettoyage
    # relit (elle le sera après coup, hors de vue du script).
    [ "${FAKE_CREATE_EXIT:-0}" -ne 0 ] || [ -n "${FAKE_CREATE_LATE:-}" ] || printf '%s %s' "${FAKE_CM_UID:-uid-nous}" "$manager" > "$FAKE_DIR/cm-live"
    [ -z "${FAKE_CREATE_SLEEP:-}" ] || sleep "$FAKE_CREATE_SLEEP"
    [ "${FAKE_CREATE_EXIT:-0}" -eq 0 ] || { printf '%s\n' "${FAKE_CREATE_ERR:-}" >&2; exit "$FAKE_CREATE_EXIT"; }
    # -o jsonpath={.metadata.uid} : l'uid de l'objet créé, sur stdout.
    case "$all" in *"jsonpath={.metadata.uid}"*) printf '%s' "${FAKE_CM_UID:-uid-nous}" ;; esac
    dir="${all##*--from-file=}"
    dir="${dir%% *}"
    ls "$dir" | tr '\n' ' ' > "$FAKE_DIR/cm-files"
    printf '%s' "$dir" > "$FAKE_DIR/cm-dir"
    # Ce qui part vraiment dans la ConfigMap : taille de name, client-id lien ou non.
    wc -c < "$dir/name" | tr -d ' ' > "$FAKE_DIR/cm-name-size"
    if [ -L "$dir/client-id" ]; then echo link; else echo file; fi > "$FAKE_DIR/cm-clientid-kind" ;;
  *" get configmap mcp-client-register "*)
    # Lecture du nettoyage (release_configmap) : marqueur, puis attente
    # éventuelle (FAKE_CM_GET_SLEEP), pour qu'un signal la trouve en cours.
    : > "$FAKE_DIR/cm-get-started"
    [ -z "${FAKE_CM_GET_SLEEP:-}" ] || pause "$FAKE_CM_GET_SLEEP" cm-get-armed || exit $?
    # FAKE_CM_LIVE : la ConfigMap vue par `get` (« uid gestionnaire… »), par
    # exemple celle d'un autre opérateur ; sinon celle que le create a posée.
    if [ -n "${FAKE_CM_LIVE+x}" ]; then printf '%s' "$FAKE_CM_LIVE"
    elif [ -e "$FAKE_DIR/cm-live" ]; then cat "$FAKE_DIR/cm-live"; fi
    [ "${FAKE_CM_GET_EXIT:-0}" -eq 0 ] || { echo "Unable to connect to the server" >&2; exit "$FAKE_CM_GET_EXIT"; } ;;
  *" delete configmap "*)
    # Suppression du nettoyage (release_configmap, la seule à porter
    # --request-timeout=20s ; celle d'avant le create n'en a pas) : marqueur,
    # puis attente éventuelle AVANT l'effet. Un signal qui tue ce kubectl
    # pendant l'attente laisse la ConfigMap, comme une requête jamais partie.
    case " $* " in
      *" --request-timeout=20s "*)
        : > "$FAKE_DIR/cm-delete-started"
        [ -z "${FAKE_CM_DELETE_SLEEP:-}" ] || pause "$FAKE_CM_DELETE_SLEEP" cm-delete-armed || exit $? ;;
    esac
    rm -f "$FAKE_DIR/cm-live"
    go_warn 'Warning: client-side throttling' || exit $?
    go_print 'configmap "mcp-client-register" deleted' || exit $? ;;
  *" logs "*)
    : > "$FAKE_DIR/logs-started"
    [ -z "${FAKE_LOGS_SLEEP:-}" ] || sleep "$FAKE_LOGS_SLEEP"
    echo "journal du Job" ;;
esac
exit 0
FAKE
# Faux run-job.sh : note l'appel, signale son démarrage, dort si demandé.
cat > "$TMP/tools/run-job.sh" <<'FAKE'
#!/usr/bin/env bash
printf 'RUNJOB %s\n' "$*" >> "$FAKE_DIR/calls"
: > "$FAKE_DIR/started"
# Comme run-job.sh et wait-rollout.sh : le kubectl de leur variable, sinon un
# `kubectl` nu résolu par le PATH. L'environnement reçu est noté (S6-C).
"${RUN_JOB_KUBECTL:-kubectl}" get runjob-probe
"${WAIT_ROLLOUT_KUBECTL:-kubectl}" get wait-probe
printf 'RUNJOB-ENV wait=%s sleep=%s clock=%s\n' "${RUN_JOB_WAIT-<absent>}" \
  "${WAIT_ROLLOUT_SLEEP-<absent>}" "${WAIT_ROLLOUT_CLOCK-<absent>}" >> "$FAKE_DIR/calls"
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
  last_run=plain
}

# run_case <ns> <dossier> [VAR=valeur …] : statut dans $status, sortie dans $TMP/out.
# L'entrée standard porte la réponse à la confirmation (CONFIRM, par défaut
# « fake-ctx/<namespace> » : contexte du faux kubectl, puis namespace).
run_case() {
  local ns="$1" dir="$2"
  shift 2
  reset_case
  status=0
  env PATH="$TMP/bin:$PATH" "$@" \
    bash "$TMP/tools/mcp-client-register.sh" "$ns" "$dir" \
    < <(printf '%s\n' "${CONFIRM-fake-ctx/$ns}") > "$TMP/out" 2>&1 || status=$?
}

calls() { cat "$FAKE_DIR/calls"; }
count() { calls | grep -cE -- "$1" || true; }

# check <nom> <commande…> : réussit si la commande réussit.
# Le détail d'un échec suit le dernier cas lancé : pour un cas signal_run,
# $TMP/out est un reste d'un cas précédent, le stderr réel est dans
# $FAKE_DIR/stderr et la durée entre le signal et la sortie dans $FAKE_DIR/elapsed.
last_run=plain
failure_detail() {
  if [ "$last_run" = signal ]; then
    printf 'stderr : %s ; durée après le signal : %s s' \
      "$(head -c 300 "$FAKE_DIR/stderr" 2> /dev/null)" "$(cat "$FAKE_DIR/elapsed" 2> /dev/null || echo '?')"
  else
    printf 'sortie : %s' "$(head -c 300 "$TMP/out")"
  fi
}
check() {
  if "${@:2}"; then pass "$1"; else fail "$1" "statut $status ; appels : $(calls | tr '\n' '|') ; $(failure_detail)"; fi
}
refused_before_kubectl() { [ "$status" -eq 2 ] && [ ! -s "$FAKE_DIR/calls" ]; }
every_call_has_context() { [ ! -s "$FAKE_DIR/noctx" ]; }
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
# La relecture finale des journaux est bornée comme tout appel d'après le
# lancement : une API muette ne doit pas retenir un enregistrement réussi.
logs_bounded() {
  [ "$(count ' logs job/')" -eq 1 ] && calls | grep -F ' logs job/' | grep -qF -- '--request-timeout=20s'
}
check "journaux du Job relus avec --request-timeout=20s" logs_bounded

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

# Série 7, S6-A : jamais de décision sur le texte d'erreur. Le nettoyage ne
# supprime que la ConfigMap que ce script a créée (son uid, ou, si le create a
# été interrompu, son gestionnaire de champs unique).
run_case preprod "$VALUES" FAKE_CREATE_EXIT=1 FAKE_CREATE_ERR='error: connection reset'
create_failed() { [ "$status" -eq 1 ] && [ "$(count 'delete configmap')" -eq 1 ] && [ "$(count RUNJOB)" -eq 0 ]; }
check "create en échec (rien de créé) : seule la suppression préalable, pas de run-job" create_failed
no_late_cm_warning() { ! grep -qF 'apparaît' "$TMP/out"; }
check "create en échec non interrompu : pas d'avertissement « si une ConfigMap apparaît »" no_late_cm_warning

# Conflit, avec le message que kubectl 1.35 écrit vraiment (sans « AlreadyExists ») :
# la ConfigMap est celle d'un autre opérateur, jamais supprimée par nous.
run_case preprod "$VALUES" FAKE_CREATE_EXIT=1 FAKE_CM_LIVE='uid-autre kubectl-create' \
  FAKE_CREATE_ERR='error: failed to create configmap: configmaps "mcp-client-register" already exists'
create_exists() { [ "$status" -eq 1 ] && [ "$(count 'delete configmap')" -eq 1 ] && [ "$(count RUNJOB)" -eq 0 ]; }
check "create en conflit (message réel de kubectl) : un seul delete (préalable), la ConfigMap de l'autre est gardée" create_exists

# Notre ConfigMap remplacée par celle d'un autre pendant le Job : uid différent, gardée.
run_case preprod "$VALUES" FAKE_CM_LIVE='uid-autre kubectl-create'
cm_not_ours_kept() {
  [ "$status" -eq 0 ] && [ "$(count 'delete configmap')" -eq 1 ] && grep -qF 'laissée en place' "$TMP/out"
}
check "ConfigMap remplacée (autre uid) : le nettoyage ne la supprime pas, et le dit" cm_not_ours_kept

# Lecture de la ConfigMap impossible au nettoyage : rien n'est supprimé, commande manuelle donnée.
run_case preprod "$VALUES" FAKE_CM_GET_EXIT=1
cm_unreadable_kept() {
  [ "$status" -eq 0 ] && [ "$(count 'delete configmap')" -eq 1 ] \
    && grep -qF "kubectl --context 'fake-ctx' -n preprod delete configmap mcp-client-register" "$TMP/out"
}
check "ConfigMap illisible au nettoyage : gardée, commande manuelle épinglée" cm_unreadable_kept

# Le create porte un gestionnaire de champs propre à ce lancement, et lit l'uid créé.
run_case preprod "$VALUES"
create_marked() {
  calls | grep -F 'create configmap' | grep -qE -- '--field-manager=mcp-client-register-[0-9a-f]{16}( |$)' \
    && calls | grep -F 'create configmap' | grep -qF -- 'jsonpath={.metadata.uid}'
}
check "create : gestionnaire de champs unique et uid lu" create_marked

run_case preprod "$VALUES" FAKE_RUNJOB_EXIT=3
runjob_failed() { [ "$status" -eq 3 ] && [ "$(count 'delete configmap')" -eq 2 ]; }
check "run-job en échec (3) : statut 3, ConfigMap supprimée" runjob_failed

# Série 7, S6-B : run-job.sh sort en 1 aussi quand il n'a pas pu arrêter le Job ;
# la ConfigMap n'est supprimée que si le Job relu est absent, Complete ou Failed.
job_alive_cm_kept() {
  [ "$status" -eq 1 ] && [ "$(count 'delete configmap')" -eq 1 ] \
    && grep -qF "kubectl --context 'fake-ctx' -n preprod delete configmap mcp-client-register" "$TMP/out"
}
run_case preprod "$VALUES" FAKE_RUNJOB_EXIT=1 FAKE_JOB_AFTER='backend-mcp-client-register '
check "run-job en échec, Job encore actif : ConfigMap laissée, commande manuelle épinglée" job_alive_cm_kept
check "run-job en échec : la relecture du Job porte le contexte" every_call_has_context
run_case preprod "$VALUES" FAKE_RUNJOB_EXIT=1 FAKE_JOB_AFTER_EXIT=1
check "run-job en échec, Job illisible : ConfigMap laissée, commande manuelle épinglée" job_alive_cm_kept
run_case preprod "$VALUES" FAKE_RUNJOB_EXIT=1 FAKE_JOB_AFTER='backend-mcp-client-register Failed'
job_failed_cm_gone() { [ "$status" -eq 1 ] && [ "$(count 'delete configmap')" -eq 2 ]; }
check "run-job en échec, Job Failed : ConfigMap supprimée" job_failed_cm_gone

# --- Contexte épinglé (série 6, F1-1) ------------------------------------------
run_case preprod "$VALUES"
check "succès : chaque kubectl (y compris celui de run-job) porte le contexte confirmé" every_call_has_context
runjob_ctx() { calls | grep -qF -- '--context fake-ctx get runjob-probe'; }
check "run-job : son kubectl nu est épinglé sur le contexte confirmé" runjob_ctx
run_case preprod "$VALUES" FAKE_CREATE_EXIT=1 FAKE_CREATE_ERR=x
check "échec de create : nettoyage épinglé sur le contexte confirmé" every_call_has_context
ctx_read_once() { [ "$(count 'config current-context')" -eq 1 ]; }
check "le contexte courant n'est lu qu'une fois" ctx_read_once

# Série 7, S6-C : une variable exportée par le shell de l'opérateur ne détourne
# ni le kubectl épinglé ni l'attente de run-job.sh / wait-rollout.sh.
mkdir -p "$TMP/hostile"
printf '#!/bin/sh\n: > "$FAKE_DIR/hostile"\n' > "$TMP/hostile/kubectl"
cp "$TMP/hostile/kubectl" "$TMP/hostile/wait"
chmod +x "$TMP/hostile/kubectl" "$TMP/hostile/wait"
not_hijacked() {
  [ "$status" -eq 0 ] && [ ! -e "$FAKE_DIR/hostile" ] && every_call_has_context \
    && calls | grep -qF -- '--context fake-ctx get runjob-probe' \
    && calls | grep -qF -- '--context fake-ctx get wait-probe' \
    && calls | grep -qxF "RUNJOB-ENV wait=$troot/tools/wait-rollout.sh sleep=<absent> clock=<absent>"
}
for hostile in RUN_JOB_KUBECTL="$TMP/hostile/kubectl" WAIT_ROLLOUT_KUBECTL="$TMP/hostile/kubectl" \
  RUN_JOB_WAIT="$TMP/hostile/wait" WAIT_ROLLOUT_SLEEP="$TMP/hostile/wait" WAIT_ROLLOUT_CLOCK="$TMP/hostile/wait"; do
  run_case preprod "$VALUES" "$hostile"
  check "${hostile%%=*} exportée : ignorée, kubectl épinglé et vrai wait-rollout.sh" not_hijacked
done

# Série 8 (S7-5) : BASH_ENV est sourcé par tout bash non interactif, donc par
# run-job.sh (et wait-rollout.sh) : un fichier hérité qui y redéfinirait le
# kubectl, par variable ou par fonction, n'y est pas sourcé.
cat > "$TMP/hostile/bash-env" <<'BENV'
case "$0" in
  */run-job.sh)
    : > "$FAKE_DIR/bash-env-runjob"
    RUN_JOB_KUBECTL="$TMP_HOSTILE/kubectl"
    kubectl() { : > "$FAKE_DIR/hostile"; }
    ;;
esac
BENV
run_case preprod "$VALUES" BASH_ENV="$TMP/hostile/bash-env" TMP_HOSTILE="$TMP/hostile"
bash_env_dropped() { [ ! -e "$FAKE_DIR/bash-env-runjob" ] && not_hijacked; }
check "BASH_ENV exportée : non sourcée par run-job.sh, kubectl épinglé" bash_env_dropped

# Un répertoire temporaire contenant « : » couperait le PATH du shim : refus.
mkdir -p "$TMP/a:b"
run_case preprod "$VALUES" TMPDIR="$TMP/a:b"
check "TMPDIR à deux-points : statut 2, aucun appel" refused_before_kubectl

# Série 8 (S7-1) : un TMPDIR relatif donne un répertoire temporaire relatif, dont le
# shim, en tête du PATH et dans RUN_JOB_KUBECTL, changerait de sens : refus.
mkdir -p "$TMP/relwork/reltmp"
( cd "$TMP/relwork" && run_case preprod "$VALUES" TMPDIR=reltmp; echo "$status" > "$TMP/status.reltmp" ) || true
status=$(cat "$TMP/status.reltmp")
check "TMPDIR relatif : statut 2, aucun appel" refused_before_kubectl

# Série 7, S6-D : une fonction `kubectl` exportée (export -f) ne s'interpose ni
# sur la lecture du contexte, ni sur les appels du script, ni dans le shim.
reset_case
status=0
env PATH="$TMP/bin:$PATH" SCRIPT="$TMP/tools/mcp-client-register.sh" VALUES="$VALUES" bash -c '
  kubectl() { : > "$FAKE_DIR/function-called"; command kubectl "$@"; }
  export -f kubectl
  exec timeout 20 bash "$SCRIPT" preprod "$VALUES"' \
  < <(printf '%s\n' 'fake-ctx/preprod') > "$TMP/out" 2>&1 || status=$?
function_ignored() { [ "$status" -eq 0 ] && [ ! -e "$FAKE_DIR/function-called" ] && every_call_has_context; }
check "fonction kubectl exportée : jamais appelée, binaire absolu épinglé" function_ignored

# kubectl trouvé par une entrée relative du PATH : refusé avant tout appel.
( cd "$TMP" && run_case preprod "$VALUES" PATH="bin:$PATH" && echo "$status" > "$TMP/status.rel" ) || true
status=$(cat "$TMP/status.rel")
check "kubectl résolu en chemin relatif : statut 2, aucun appel" refused_before_kubectl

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

# Série 7, S6-I : un très gros fichier n'est jamais copié en entier (copie
# bornée à 4097 octets) ; la limite de taille de fichier du sous-shell (8 Kio)
# ferait échouer toute copie plus longue, en « copie impossible ».
bad="$TMP/bad-huge"; cp -r "$VALUES" "$bad"; head -c 5242880 /dev/zero | tr '\0' 'a' > "$bad/name"
( ulimit -f 8; run_case preprod "$bad"; echo "$status" > "$TMP/status.huge" ) || true
status=$(cat "$TMP/status.huge")
huge_refused() { refused_before_kubectl && grep -qF 'plus de 4 Kio' "$TMP/out"; }
check "fichier de 5 Mo : refusé « plus de 4 Kio » sans copie entière, aucun appel" huge_refused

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
# Bloc collé (préprod puis prod) : la ligne suivante n'est pas la réponse attendue.
reset_case; status=0
printf '%s\n' "env PATH=x bash $TMP/tools/mcp-client-register.sh prod $VALUES" | env PATH="$TMP/bin:$PATH" \
  bash "$TMP/tools/mcp-client-register.sh" preprod "$VALUES" > "$TMP/out" 2>&1 || status=$?
check "bloc collé : la ligne suivante n'est pas contexte/namespace, échec sûr" no_write
# Préprod et prod sont sur le même cluster : le contexte seul ne les distingue pas.
CONFIRM=fake-ctx run_case preprod "$VALUES"
check "contexte seul (sans /namespace) : statut 2, aucune écriture" no_write
CONFIRM=fake-ctx/prod run_case preprod "$VALUES"
check "réponse du namespace prod pour un lancement preprod : statut 2, aucune écriture" no_write
CONFIRM=fake-ctx/preprod run_case prod "$VALUES"
check "réponse du namespace preprod pour un lancement prod : statut 2, aucune écriture" no_write
run_case prod "$VALUES"
confirmed_prod() { [ "$status" -eq 0 ] && [ "$(count '^RUNJOB prod ')" -eq 1 ]; }
check "contexte/prod retapé pour prod : accepté" confirmed_prod
prompt_shows_answer() { grep -qF 'fake-ctx/prod' "$TMP/out"; }
check "l'invite montre la réponse attendue contexte/namespace" prompt_shows_answer

# --- Copie avant l'invite, contrôles sur les copies (série 6, F1-5) ----------------
toctou="$TMP/toctou"; cp -r "$VALUES" "$toctou"
orig_size="$(wc -c < "$toctou/name" | tr -d ' ')"
run_case preprod "$toctou" FAKE_MUTATE_DIR="$toctou"
copy_unaffected() {
  [ "$status" -eq 0 ] && [ "$(cat "$FAKE_DIR/cm-name-size")" = "$orig_size" ] \
    && [ "$(cat "$FAKE_DIR/cm-clientid-kind")" = file ]
}
check "source remplacée (lien, 900 Ko) pendant l'invite : la ConfigMap reçoit les copies d'origine" copy_unaffected

# --- ConfigMap : signal pendant le create (S4-5) -------------------------------
reset_case
status="$(FAKE_CREATE_SLEEP=30 PATH="$TMP/bin:$PATH" TMP_SCRIPT="$TMP/tools/mcp-client-register.sh" VALUES="$VALUES" MARK=create-started \
  python3 -I - <<'PY'
import os, signal, subprocess, time
p = subprocess.Popen(["bash", os.environ["TMP_SCRIPT"], "preprod", os.environ["VALUES"]],
                     stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
p.stdin.write(b"fake-ctx/preprod\n"); p.stdin.close()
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
p.stdin.write(b"fake-ctx/preprod\n"); p.stdin.close()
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
check "SIGINT : chaque kubectl, gestionnaire de signal compris, porte le contexte" every_call_has_context
if grep -qF 'arrêt du Job en cours (environ 100 s au plus)' "$FAKE_DIR/stderr"; then
  pass "SIGINT : l'arrêt du Job est annoncé avant l'attente"
else
  fail "SIGINT : l'arrêt du Job est annoncé avant l'attente" "stderr : $(head -c 300 "$FAKE_DIR/stderr")"
fi
# Bornes de temps : sans elles, une API injoignable fait pendre le script (le
# second Ctrl-C est ignoré). Le delete du Job attend jusqu'à 90 s : sa borne
# est 100 s ; les autres sont à 20 s.
if grep -F 'delete job' "$FAKE_DIR/calls" | grep -qF -- '--request-timeout=100s' \
  && grep -F 'delete configmap' "$FAKE_DIR/calls" | tail -1 | grep -qF -- '--request-timeout=20s'; then
  pass "SIGINT : --request-timeout sur l'arrêt du Job (100 s) et sur le nettoyage (20 s)"
else
  fail "SIGINT : --request-timeout sur l'arrêt du Job et sur le nettoyage" "appels : $(tr '\n' '|' < "$FAKE_DIR/calls")"
fi

# signal_run [-s <signal>] [-t|-p] <marqueur> [VAR=valeur …] : lance le script sur
# $VALUES, envoie un signal au groupe quand <marqueur> apparaît dans $FAKE_DIR ;
# statut dans $status, stderr dans $FAKE_DIR/stderr, secondes entre le signal et
# la sortie dans $FAKE_DIR/elapsed. Un PATH passé en argument l'emporte (env : le
# dernier gagne).
#   -s <signal> : son nom sans « SIG » ; INT par défaut (un Ctrl-C), HUP pour une
#                 coupure du terminal, USR1 pour un signal que le script ne piège pas.
#   -t : stderr sur un pseudo-terminal, raccroché (maître fermé) juste avant le
#        signal : toute écriture y échoue alors en EIO, comme après une vraie
#        coupure du terminal. Pas plus tôt : l'invite de confirmation, sur stderr,
#        arrêterait le script (`2>/dev/full` dès le lancement le fait). Rien
#        n'est alors lisible dans $FAKE_DIR/stderr.
#   -p : stderr sur un tube, dont le lecteur part juste avant le signal (un
#        `… 2>&1 | tee journal`, tee tué par le même Ctrl-C) : toute écriture y
#        lève SIGPIPE. Même réserve que -t.
#   -r <marqueur> : renvoie le même signal au groupe quand ce second marqueur
#        apparaît (un second Ctrl-C, un second TERM).
signal_run() {
  local sig=INT tty="" pipe="" pipe_out="" mark2=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -s) sig="$2"; shift 2 ;;
      -t) tty=1; shift ;;
      -p) pipe=1; shift ;;
      -o) pipe_out=1; shift ;; # avec -p : stdout dans le même tube (`2>&1 | tee`)
      -r) mark2="$2"; shift 2 ;;
      *) break ;;
    esac
  done
  local marker="$1"
  shift
  reset_case
  last_run=signal
  status="$(env PATH="$TMP/bin:$PATH" "$@" TMP_SCRIPT="$TMP/tools/mcp-client-register.sh" VALUES="$VALUES" MARK="$marker" SIG="$sig" HANGUP_TTY="$tty" BROKEN_PIPE="$pipe" PIPE_STDOUT="$pipe_out" MARK2="$mark2" \
    python3 -I - <<'PY2'
import os, pty, signal, subprocess, time
err_path = os.path.join(os.environ["FAKE_DIR"], "stderr")
master = None
if os.environ["HANGUP_TTY"]:
    master, err = pty.openpty()
    open(err_path, "wb").close()
elif os.environ["BROKEN_PIPE"]:
    # Popen rétablit SIGPIPE par défaut chez l'enfant (restore_signals).
    master, err = os.pipe()
    open(err_path, "wb").close()
else:
    err = open(err_path, "wb")
out = err if os.environ["PIPE_STDOUT"] else subprocess.DEVNULL
p = subprocess.Popen(["bash", os.environ["TMP_SCRIPT"], "preprod", os.environ["VALUES"]],
                     stdin=subprocess.PIPE, stdout=out,
                     stderr=err, start_new_session=True)
if master is not None:
    os.close(err)
p.stdin.write(b"fake-ctx/preprod\n"); p.stdin.close()
marker = os.path.join(os.environ["FAKE_DIR"], os.environ["MARK"])
for _ in range(100):
    if os.path.exists(marker):
        break
    time.sleep(0.1)
if master is not None:
    # Terminal raccroché, ou lecteur du tube parti : les écritures du script sur
    # stderr échouent désormais (EIO, ou SIGPIPE).
    os.close(master)
os.killpg(p.pid, getattr(signal, "SIG" + os.environ["SIG"]))
sent = time.monotonic()
if os.environ["MARK2"]:
    marker2 = os.path.join(os.environ["FAKE_DIR"], os.environ["MARK2"])
    for _ in range(100):
        if os.path.exists(marker2):
            break
        time.sleep(0.1)
    os.killpg(p.pid, getattr(signal, "SIG" + os.environ["SIG"]))
try:
    rc = p.wait(timeout=20)
    with open(os.path.join(os.environ["FAKE_DIR"], "elapsed"), "w") as e:
        e.write("%.2f\n" % (time.monotonic() - sent))
    print(rc)
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    print("timeout")
PY2
)"
}

# --- L'arrêt du Job échoue (au-delà de 90 s, API refusant) : ConfigMap laissée ---
signal_run started FAKE_RUNJOB_SLEEP=30 FAKE_DELETE_JOB_EXIT=1
cm_after_job_delete() {
  local j
  j="$(grep -nF 'delete job' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  [ -n "$j" ] && awk -v j="$j" 'NR>j && /delete configmap/ {f=1} END{exit f}' "$FAKE_DIR/calls"
}
check "delete du Job en échec : aucune suppression de ConfigMap après lui" cm_after_job_delete
left_in_place() {
  grep -qF 'ConfigMap laissée en place' "$FAKE_DIR/stderr" \
    && grep -qF "kubectl --context 'fake-ctx' -n preprod delete configmap mcp-client-register" "$FAKE_DIR/stderr"
}
check "delete du Job en échec : message ConfigMap laissée en place, commande manuelle épinglée" left_in_place
check "delete du Job en échec : statut 130" test "$status" = 130
check "delete du Job en échec : l'erreur de kubectl est relayée sur stderr" \
  grep -qF "Error from server (Forbidden): jobs.batch refusé" "$FAKE_DIR/stderr"

# --- Ctrl-C pendant `kubectl logs`, Job déjà terminé : rien n'est supprimé ------
signal_run logs-started FAKE_LOGS_SLEEP=30
logs_phase() {
  [ "$status" = 130 ] && [ "$(count 'delete job')" -eq 0 ] && ! grep -qiF 'incertaine' "$FAKE_DIR/stderr"
}
check "Ctrl-C pendant logs : le Job terminé n'est pas supprimé, issue non déclarée incertaine" logs_phase

# --- Série 8 : Ctrl-C pendant la relecture du Job, après un run-job.sh en échec ---
# L'état du Job n'est pas encore établi : la ConfigMap ne disparaît pas sous un Job
# peut-être actif. Le Job est d'abord arrêté, l'issue déclarée incertaine.
signal_run job-after-started FAKE_RUNJOB_EXIT=1 FAKE_JOB_AFTER_SLEEP=30
# Aucune suppression de ConfigMap après run-job.sh qui précède l'arrêt du Job.
no_cm_delete_before_job_stop() {
  local run job
  run="$(grep -n '^RUNJOB' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  job="$(grep -nF 'delete job' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  [ -n "$run" ] && [ -n "$job" ] \
    && awk -v r="$run" -v j="$job" 'NR>r && NR<j && /delete configmap/ {f=1} END{exit f}' "$FAKE_DIR/calls"
}
reread_interrupted() {
  [ "$status" = 130 ] && no_cm_delete_before_job_stop && grep -qiF 'incertaine' "$FAKE_DIR/stderr"
}
check "Ctrl-C pendant la relecture du Job : Job arrêté avant toute suppression de ConfigMap, issue incertaine" reread_interrupted
signal_run job-after-started FAKE_RUNJOB_EXIT=1 FAKE_JOB_AFTER_SLEEP=30 FAKE_DELETE_JOB_EXIT=1
reread_interrupted_stop_failed() {
  local run
  run="$(grep -n '^RUNJOB' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  [ "$status" = 130 ] && [ "$(count 'delete job')" -eq 1 ] \
    && awk -v r="$run" 'NR>r && /delete configmap/ {f=1} END{exit f}' "$FAKE_DIR/calls" \
    && grep -qiF 'incertaine' "$FAKE_DIR/stderr" \
    && grep -qF 'delete configmap mcp-client-register' "$FAKE_DIR/stderr"
}
check "Ctrl-C pendant la relecture du Job, arrêt en échec : ConfigMap laissée, commande et issue incertaine" reread_interrupted_stop_failed

# --- Série 8 (S7-3) : Ctrl-C pendant la copie bornée d'un fichier de valeurs ---
# Un `dd` bloqué (fichier lent, tube posé après le pré-contrôle) : le signal du
# terminal l'atteint et le script s'arrête aussitôt, sans attendre les 5 s de
# timeout ni conclure à une « copie impossible » (statut 2).
mkdir -p "$TMP/slowdd"
printf '#!/bin/sh\n: > "$FAKE_DIR/dd-started"\nexec sleep 30\n' > "$TMP/slowdd/dd"
chmod +x "$TMP/slowdd/dd"
signal_run dd-started PATH="$TMP/slowdd:$TMP/bin:$PATH"
copy_interrupted() {
  [ "$status" != 2 ] && [ "$status" != 0 ] && [ "$status" != timeout ] \
    && ! grep -qF 'copie impossible' "$FAKE_DIR/stderr" \
    && awk '{exit !($1 < 3)}' "$FAKE_DIR/elapsed" \
    && [ ! -s "$FAKE_DIR/calls" ]
}
check "Ctrl-C pendant la copie (dd bloqué) : arrêt immédiat, ni « copie impossible » ni appel kubectl" copy_interrupted

# Même cas avec un `timeout` à la uutils (coreutils par défaut du runner
# ubuntu-26.04) : sur SIGINT/SIGTERM/SIGHUP reçu, il le relaie à l'enfant, attend,
# puis sort par un code NUMÉRIQUE (128 + n) sans se renvoyer le signal, là où GNU
# timeout se tue du même signal. Le shell voit alors son enfant sortir
# normalement. En python3 -I (gestionnaires de signal, subprocess) plutôt qu'en
# sh : un `&` non interactif y mettrait SIGINT en ignoré chez l'enfant.
mkdir -p "$TMP/uutils"
cat > "$TMP/uutils/timeout.py" <<'PYTIMEOUT'
import signal, subprocess, sys
args = sys.argv[1:]
while args and args[0].startswith("-"):  # --foreground
    args.pop(0)
args.pop(0)  # la durée
child = subprocess.Popen(args)
received = []
def relay(num, _frame):
    received.append(num)
    child.send_signal(num)
for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
    signal.signal(sig, relay)
status = child.wait()
# Sortie numérique, jamais un signal renvoyé à soi-même.
sys.exit(128 + received[0] if received else status)
PYTIMEOUT
printf '#!/bin/sh\nexec python3 -I "%s/timeout.py" "$@"\n' "$TMP/uutils" > "$TMP/uutils/timeout"
chmod +x "$TMP/uutils/timeout"
signal_run dd-started PATH="$TMP/uutils:$TMP/slowdd:$TMP/bin:$PATH"
check "Ctrl-C pendant la copie, timeout à la uutils : arrêt immédiat, ni « copie impossible » ni appel kubectl" copy_interrupted

# TERM (kill) et HUP (terminal raccroché) pendant la copie, même faux `timeout`.
# Le signal visant tout le groupe, bash le reçoit aussi : sans trap TERM ou HUP il
# meurt de lui-même (mesuré : ces cas restent verts sans l'un ou l'autre trap, à
# la différence de SIGINT, que bash diffère jusqu'à la fin de son enfant). Ils
# gardent le mécanisme note + renvoi : rouges si le `kill -s "$got_signal"` est retiré.
signal_run -s TERM dd-started PATH="$TMP/uutils:$TMP/slowdd:$TMP/bin:$PATH"
check "TERM pendant la copie, timeout à la uutils : arrêt immédiat, ni « copie impossible » ni appel kubectl" copy_interrupted
signal_run -s HUP dd-started PATH="$TMP/uutils:$TMP/slowdd:$TMP/bin:$PATH"
check "HUP pendant la copie, timeout à la uutils : arrêt immédiat, ni « copie impossible » ni appel kubectl" copy_interrupted

# Le temporaire du script est effacé dans ce chemin aussi (trap EXIT) : TMPDIR
# dédié, vide une fois le script mort du signal.
mkdir -p "$TMP/uutils-tmp"
signal_run dd-started TMPDIR="$TMP/uutils-tmp" PATH="$TMP/uutils:$TMP/slowdd:$TMP/bin:$PATH"
copy_interrupted_cleaned() { copy_interrupted && [ -z "$(ls -A "$TMP/uutils-tmp")" ]; }
check "Ctrl-C pendant la copie, timeout à la uutils : répertoire temporaire effacé" copy_interrupted_cleaned

# SIGINT ignoré à l'entrée (script lancé en arrière-plan par un shell non
# interactif) : aucun signal n'est envoyé ici. Le trap qui note le signal est sans
# effet (bash ne piège pas un signal ignoré à l'entrée) et la copie suit son cours.
trap '' INT
run_case preprod "$VALUES"
trap - INT
copy_with_int_ignored() {
  [ "$status" -eq 0 ] && ! grep -qF 'copie impossible' "$TMP/out" && [ "$(count 'RUNJOB')" -ge 1 ]
}
check "SIGINT ignoré à l'entrée : la copie se poursuit, le Job est lancé" copy_with_int_ignored

# --- Série 8 (S7-4) : Ctrl-C pendant le `create`, ConfigMap encore introuvable ---
# La requête peut être traitée après coup : la commande de suppression est
# donnée à titre préventif.
signal_run create-started FAKE_CREATE_SLEEP=30 FAKE_CREATE_LATE=1
create_cut_warned() {
  [ "$status" = 130 ] && grep -qF 'apparaît' "$FAKE_DIR/stderr" \
    && grep -qF 'delete configmap mcp-client-register' "$FAKE_DIR/stderr" \
    && [ "$(count 'delete configmap')" -eq 1 ]
}
check "Ctrl-C pendant le create, ConfigMap introuvable : commande préventive, rien supprimé" create_cut_warned

# --- Série 8 (nit) : la commande de suppression affichée se recopie telle quelle ---
# Un contexte contenant une espace et une apostrophe : la commande, collée dans
# un shell, passe exactement ce contexte à kubectl (un seul argument).
FAKE_CONTEXT="ctx d'essai" CONFIRM="ctx d'essai/preprod" run_case preprod "$VALUES" FAKE_CONTEXT="ctx d'essai" FAKE_CM_GET_EXIT=1
mkdir -p "$TMP/argv"
printf '#!/bin/sh\nfor a; do printf "%%s\\n" "$a"; done\n' > "$TMP/argv/kubectl"
chmod +x "$TMP/argv/kubectl"
manual_cmd_replays() {
  local cmd
  cmd="$(grep -F 'une fois le Job parti : ' "$TMP/out" | tail -1)"
  cmd="${cmd##*une fois le Job parti : }"
  [ -n "$cmd" ] || return 1
  PATH="$TMP/argv:$PATH" bash -c "$cmd" > "$TMP/argv.out" 2> /dev/null || return 1
  [ "$(sed -n '2p' "$TMP/argv.out")" = "ctx d'essai" ] && [ "$(sed -n '1p' "$TMP/argv.out")" = --context ] \
    && [ "$(sed -n '3p' "$TMP/argv.out")" = -n ]
}
check "commande de suppression affichée : le contexte (espace, apostrophe) est quoté" manual_cmd_replays

# --- Série 9 (S8-2) : SIGHUP (coupure du terminal) pendant run-job ------------
# Non piégé, il lançait aussitôt le nettoyage : la ConfigMap disparaissait sous un
# Job jamais arrêté. Le Job est désormais arrêté d'abord, comme sur un Ctrl-C.
signal_run -s HUP started FAKE_RUNJOB_SLEEP=30
# Le Job arrêté, puis la ConfigMap effectivement supprimée (le faux serveur ne la
# porte plus).
job_stopped_then_cm_released() {
  local job cm
  job="$(grep -nF 'delete job backend-mcp-client-register' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  cm="$(grep -nF 'delete configmap' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  [ -n "$job" ] && [ -n "$cm" ] && [ "$job" -lt "$cm" ] && [ ! -e "$FAKE_DIR/cm-live" ]
}
check "SIGHUP pendant run-job : Job arrêté, puis ConfigMap supprimée" job_stopped_then_cm_released
check "SIGHUP pendant run-job : statut 129" test "$status" = 129
check "SIGHUP pendant run-job : issue déclarée incertaine" grep -qiF incertaine "$FAKE_DIR/stderr"
signal_run -s HUP started FAKE_RUNJOB_SLEEP=30 FAKE_DELETE_JOB_EXIT=1
cm_left_after_failed_stop() { cm_after_job_delete && [ -e "$FAKE_DIR/cm-live" ] && left_in_place; }
check "SIGHUP pendant run-job, arrêt du Job en échec : ConfigMap laissée, commande manuelle" cm_left_after_failed_stop
check "SIGHUP pendant run-job, arrêt du Job en échec : statut 129" test "$status" = 129

# --- Série 9 (S8-2) : sortie pendant run-job sans arrêt du Job ------------------
# Un signal fatal que le script ne piège pas (USR1 ; de même une sortie sous
# `set -e`) lance le nettoyage sans que le Job soit arrêté : son état n'est pas
# établi, la ConfigMap reste, avec la commande de suppression.
signal_run -s USR1 started FAKE_RUNJOB_SLEEP=30
cm_kept_while_job_unknown() {
  local run
  run="$(grep -n '^RUNJOB' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  [ -n "$run" ] && awk -v r="$run" 'NR>r && /delete configmap/ {f=1} END{exit f}' "$FAKE_DIR/calls" \
    && [ -e "$FAKE_DIR/cm-live" ] && left_in_place
}
check "signal non piégé pendant run-job : ConfigMap laissée, commande manuelle" cm_kept_while_job_unknown

# --- Série 9 (S8-1) : Ctrl-C pendant le nettoyage --------------------------------
# Run réussi ; le Ctrl-C tombe pendant la lecture, puis pendant la suppression,
# de la ConfigMap par le nettoyage. Il ne doit pas la laisser en place sans un mot :
# le nettoyage ignore INT, TERM et HUP, et va au bout. Marqueurs « …-armed » : le
# signal tombe pendant l'attente du kubectl, TERM rétabli (voir pause).
cm_released_anyway() {
  local get del
  get="$(grep -nF 'get configmap' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  del="$(grep -nF 'delete configmap' "$FAKE_DIR/calls" | tail -1 | cut -d: -f1)"
  [ -n "$get" ] && [ -n "$del" ] && [ "$get" -lt "$del" ] && [ ! -e "$FAKE_DIR/cm-live" ]
}
signal_run cm-get-armed FAKE_GO=1 FAKE_CM_GET_SLEEP=2
check "Ctrl-C pendant la lecture de la ConfigMap au nettoyage : elle est quand même supprimée" cm_released_anyway
check "Ctrl-C pendant la lecture de la ConfigMap au nettoyage : statut du lancement (0)" test "$status" = 0
signal_run cm-delete-armed FAKE_GO=1 FAKE_CM_DELETE_SLEEP=2
check "Ctrl-C pendant la suppression de la ConfigMap au nettoyage : elle a quand même lieu" cm_released_anyway
# Série 10 : HUP suit le chemin du Ctrl-C (kubectl le garde ignoré). TERM, non :
# Go le rétablit, le kubectl en cours meurt ; la ConfigMap reste, jamais sans un
# mot (la commande qui la supprime sur stderr).
signal_run -s HUP cm-get-armed FAKE_GO=1 FAKE_CM_GET_SLEEP=2
check "SIGHUP pendant la lecture de la ConfigMap au nettoyage : elle est quand même supprimée" cm_released_anyway
signal_run -s HUP cm-delete-armed FAKE_GO=1 FAKE_CM_DELETE_SLEEP=2
check "SIGHUP pendant la suppression de la ConfigMap au nettoyage : elle a quand même lieu" cm_released_anyway
cm_kept_with_word() { # <motif du message attendu>
  [ -e "$FAKE_DIR/cm-live" ] && grep -qF -- "$1" "$FAKE_DIR/stderr" \
    && grep -qF -- "-n preprod delete configmap mcp-client-register" "$FAKE_DIR/stderr"
}
signal_run -s TERM cm-get-armed FAKE_GO=1 FAKE_CM_GET_SLEEP=2
check "SIGTERM pendant la lecture de la ConfigMap au nettoyage : laissée, avec la commande" \
  cm_kept_with_word "lecture de la ConfigMap impossible"
check "SIGTERM pendant la lecture de la ConfigMap au nettoyage : statut du lancement (0)" test "$status" = 0
signal_run -s TERM cm-delete-armed FAKE_GO=1 FAKE_CM_DELETE_SLEEP=2
check "SIGTERM pendant la suppression de la ConfigMap au nettoyage : laissée, avec la commande" \
  cm_kept_with_word "suppression de la ConfigMap non confirmée"
check "SIGTERM pendant la suppression de la ConfigMap au nettoyage : statut du lancement (0)" test "$status" = 0
# Série 11 : un second TERM au groupe pendant l'arrêt du Job tue son kubectl (Go
# rétablit TERM) : l'arrêt échoue, la ConfigMap reste, avec la commande.
signal_run -s TERM -r delete-job-armed started FAKE_GO=1 FAKE_RUNJOB_SLEEP=30 FAKE_DELETE_SLEEP=5
check "second SIGTERM pendant l'arrêt du Job : ConfigMap laissée, commande manuelle" \
  cm_kept_with_word "ConfigMap laissée en place"
check "second SIGTERM pendant l'arrêt du Job : aucune suppression de ConfigMap après lui" cm_after_job_delete
check "second SIGTERM pendant l'arrêt du Job : statut 143" test "$status" = 143

# --- Série 9 (S8-7) : CDPATH exporté --------------------------------------------
# Lancé par un chemin relatif (tools/…), `cd tools/..` consulterait CDPATH : un
# répertoire leurre contenant tools/ deviendrait la racine (et cd en écrirait le
# chemin sur stdout, donc dans ROOT). run-job.sh et le manifeste restent ceux de
# la racine du script. Depuis la série 11, `readlink -f` rend le chemin absolu :
# CDPATH ne s'y applique plus, et ce cas ne fixe pas la ligne `CDPATH=''`
# (défensive). Il reste la garde de bout en bout du lancement relatif sous un
# CDPATH exporté : retirer à la fois `readlink -f` et `CDPATH=''` le fait échouer
# (mesuré) ; `readlink -f` seul, c'est le cas du lien vers le script qui échoue.
mkdir -p "$TMP/leurre/tools"
reset_case
status=0
(cd "$TMP" && env PATH="$TMP/bin:$PATH" CDPATH="$TMP/leurre" bash tools/mcp-client-register.sh preprod "$VALUES" \
  < <(printf '%s\n' fake-ctx/preprod) > "$TMP/out" 2>&1) || status=$?
root_is_script_repo() {
  [ "$status" -eq 0 ] \
    && grep -qxF "RUNJOB preprod $troot/k8s/base/mcp-client-register-job.yaml registry.example/backend:1 300" "$FAKE_DIR/calls" \
    && grep -qxF "RUNJOB-ENV wait=$troot/tools/wait-rollout.sh sleep=<absent> clock=<absent>" "$FAKE_DIR/calls"
}
check "CDPATH exporté : run-job.sh, wait-rollout.sh et le manifeste restent ceux du dépôt" root_is_script_repo
# Série 10 : lancé par un tools/ en lien symbolique, `tools/..` logique remontait
# au dossier du lien, sans k8s/ ; `cd -P` remonte à la racine du script.
mkdir -p "$TMP/lien"
ln -s "$TMP/tools" "$TMP/lien/tools"
reset_case
status=0
env PATH="$TMP/bin:$PATH" bash "$TMP/lien/tools/mcp-client-register.sh" preprod "$VALUES" \
  < <(printf '%s\n' fake-ctx/preprod) > "$TMP/out" 2>&1 || status=$?
check "tools/ en lien symbolique : run-job.sh, wait-rollout.sh et le manifeste restent ceux du dépôt" root_is_script_repo
# Série 11 : lancé par un lien vers le script lui-même (~/bin/…), dirname donnait
# le dossier du lien, et `..` son parent, sans tools/ ni k8s/.
mkdir -p "$TMP/ailleurs/bin"
ln -s "$TMP/tools/mcp-client-register.sh" "$TMP/ailleurs/bin/mcp-client-register.sh"
reset_case
status=0
env PATH="$TMP/bin:$PATH" bash "$TMP/ailleurs/bin/mcp-client-register.sh" preprod "$VALUES" \
  < <(printf '%s\n' fake-ctx/preprod) > "$TMP/out" 2>&1 || status=$?
check "script lancé par un lien vers lui-même : run-job.sh, wait-rollout.sh et le manifeste restent ceux du dépôt" root_is_script_repo

# --- Série 9 : stderr en échec (terminal raccroché) + SIGHUP pendant run-job ---
# Après une coupure du terminal, chaque message des gestionnaires échoue (EIO) :
# sous `set -e`, le premier faisait sortir on_signal avant l'arrêt du Job. Ni cet
# arrêt ni la libération de la ConfigMap ne doivent sauter.
signal_run -s HUP -t started FAKE_RUNJOB_SLEEP=30
check "SIGHUP, terminal raccroché : Job arrêté, puis ConfigMap supprimée" job_stopped_then_cm_released
check "SIGHUP, terminal raccroché : statut 129" test "$status" = 129

# --- Série 9 : stderr en tube sans lecteur + Ctrl-C pendant run-job -------------
# `… 2>&1 | tee journal` : le Ctrl-C tue aussi tee, et le premier message
# d'on_signal levait SIGPIPE, qui lançait le nettoyage avant l'arrêt du Job.
signal_run -p started FAKE_RUNJOB_SLEEP=30
check "Ctrl-C, stderr en tube sans lecteur : Job arrêté, puis ConfigMap supprimée" job_stopped_then_cm_released
check "Ctrl-C, stderr en tube sans lecteur : statut 130" test "$status" = 130
# Série 10 : `2>&1 | tee` met aussi stdout dans le tube. kubectl y écrit son
# « deleted », et Go meurt alors de SIGPIPE, même ignoré : l'arrêt réussi
# passait pour un échec, ConfigMap laissée.
signal_run -p -o started FAKE_GO=1 FAKE_RUNJOB_SLEEP=30
check "Ctrl-C, stdout et stderr en tube sans lecteur : Job arrêté, puis ConfigMap supprimée" job_stopped_then_cm_released
check "Ctrl-C, stdout et stderr en tube sans lecteur : statut 130" test "$status" = 130
# Série 11 : stdout hors du tube ne suffit pas, un avertissement de kubectl sur
# stderr (en-tête Warning, limitation côté client) le tuait de même.
signal_run -p -o started FAKE_GO=1 FAKE_GO_WARN=1 FAKE_RUNJOB_SLEEP=30
check "Ctrl-C, tube sans lecteur, avertissement de kubectl : Job arrêté, puis ConfigMap supprimée" job_stopped_then_cm_released
check "Ctrl-C, tube sans lecteur, avertissement de kubectl : statut 130" test "$status" = 130

if [ "$failures" -ne 0 ]; then
  echo "$failures échec(s)."
  exit 1
fi
echo "mcp-client-register.sh : tous les contrôles passent."
