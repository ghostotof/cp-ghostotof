#!/usr/bin/env bash
#
# mcp-client-register.sh
# ---------------------------------------------------------------------------
# Enregistre un client MCP pré-enregistré (issue #653, ADR 0006) en lançant le
# Job k8s/base/mcp-client-register-job.yaml par tools/run-job.sh. Jamais par
# `kubectl exec` (frontière de OperatorExecBoundaryTest).
#
# Pourquoi un script et non des commandes à coller : collées dans zsh (shell
# local de l'opérateur, `interactivecomments` désactivé par défaut), les
# apostrophes des commentaires, les backticks et des mots devenus commandes
# cassent la procédure ; pire, `cm=0 # …` n'affecterait rien et le `trap`
# supprimerait la ConfigMap d'un autre opérateur. Ici, `#!/usr/bin/env bash`.
#
# Les paramètres du client ne passent par AUCUN argument de kubectl ni de
# run-job.sh : trois fichiers du dossier (client-id, name, redirect-uris, une
# URI par ligne, 1 à 10), copiés dans un répertoire privé (umask 077, rien
# d'autre du dossier ne part), versés dans la ConfigMap temporaire
# `mcp-client-register` (--from-file), montée en lecture seule par le Job.
#
# Séquence :
#   1. contrôles locaux, avant tout appel au cluster (statut 2) ;
#   2. garde « Job actif » : seul NotFound vaut « pas de Job » ; toute autre
#      erreur (Forbidden, API injoignable) arrête sans rien supprimer ; un
#      Job Complete ou Failed ne lit plus rien ;
#   3. image du déploiement `backend` lue ; vide, arrêt AVANT toute écriture ;
#   4. suppression d'une ConfigMap restée d'un essai, puis création ; le
#      `cm=1` n'est posé qu'après un `create` réussi : un échec ne supprime
#      jamais la ConfigMap d'un autre ;
#   5. tools/run-job.sh (300 s, sous les 360 s d'activeDeadlineSeconds) ;
#   6. à la sortie, quelle qu'elle soit : répertoire effacé, ConfigMap
#      supprimée si c'est nous qui l'avons créée. Sur INT ou TERM une fois le
#      lancement commencé, le Job est d'abord arrêté (`delete job --wait`) :
#      supprimer la ConfigMap sous un pod qui tourne le laisserait en
#      FailedMount jusqu'à activeDeadlineSeconds et ferait refuser le rejeu
#      (« Job encore actif »). Statut 130 (INT) ou 143 (TERM).
#
# Limite acceptée : la garde lit puis agit, sans verrou ; deux opérateurs
# simultanés se coordonnent à l'oral (k8s/README.md).
# Limite de bash : un signal envoyé au seul script (pas au groupe du terminal)
# n'agit qu'à la fin de la commande en cours ; un Ctrl-C vise le groupe.
#
# Usage :  tools/mcp-client-register.sh <preprod|prod> <dossier>
# ---------------------------------------------------------------------------
set -euo pipefail

refuse() {
  echo "mcp-client-register.sh : $1" >&2
  exit 2
}

[ "$#" -eq 2 ] || refuse "usage : $0 <preprod|prod> <dossier contenant client-id, name, redirect-uris>"
NS="$1"
SRC="$2"
case "$NS" in
  preprod | prod) ;;
  *) refuse "namespace « $NS » refusé : preprod ou prod." ;;
esac
[ -d "$SRC" ] || refuse "dossier absent : $SRC."
for f in client-id name redirect-uris; do
  [ -s "$SRC/$f" ] || refuse "fichier absent ou vide : $SRC/$f."
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JOB=backend-mcp-client-register

umask 077
dir="$(mktemp -d)"
cm=0       # 1 une fois la ConfigMap créée par ce script : elle seule est à supprimer
started=0  # 1 dès que run-job.sh est lancé : le Job existe peut-être

# shellcheck disable=SC2317  # appelées par trap, shellcheck ne le voit pas
cleanup() {
  local rc=$?
  rm -rf "${dir:?}"
  [ "$cm" -eq 0 ] || kubectl -n "$NS" delete configmap mcp-client-register --ignore-not-found || true
  exit "$rc"
}
# Arrête le Job avant que la ConfigMap ne disparaisse (voir l'en-tête).
# shellcheck disable=SC2317
on_signal() {
  [ "$started" -eq 0 ] || kubectl -n "$NS" delete job "$JOB" --ignore-not-found --wait || true
  exit "$1"
}
trap cleanup EXIT
trap 'on_signal 130' INT
trap 'on_signal 143' TERM

# Garde « Job actif ».
existing="$(kubectl -n "$NS" get job "$JOB" --ignore-not-found -o name 2> "$dir/kubectl.err")" || {
  echo "Lecture du Job $JOB impossible (autre chose que NotFound) : arrêt." >&2
  cat "$dir/kubectl.err" >&2
  exit 1
}
if [ -n "$existing" ]; then
  conditions="$(kubectl -n "$NS" get job "$JOB" \
    -o 'jsonpath={.status.conditions[?(@.status=="True")].type}' 2> "$dir/kubectl.err")" || {
    echo "Lecture des conditions du Job $JOB impossible : arrêt (le relancer)." >&2
    cat "$dir/kubectl.err" >&2
    exit 1
  }
  case " $conditions " in
    *" Complete "* | *" Failed "*) ;;
    *)
      echo "Un Job $JOB est encore actif dans $NS : attendre sa fin avant de recommencer." >&2
      exit 1
      ;;
  esac
fi

# L'image qui tourne, pour que le Job exécute exactement le code déployé.
IMAGE="$(kubectl -n "$NS" get deploy backend -o jsonpath='{.spec.template.spec.containers[?(@.name=="php-fpm")].image}')" || exit 1
[ -n "$IMAGE" ] || {
  echo "Image du déploiement backend introuvable (jsonpath vide) dans $NS : arrêt." >&2
  exit 1
}

# Seuls les trois fichiers attendus partent dans la ConfigMap.
mkdir "$dir/values"
cp "$SRC/client-id" "$SRC/name" "$SRC/redirect-uris" "$dir/values/"

# Une ConfigMap restée d'un essai précédent ferait échouer le `create`
# (AlreadyExists) : le Job enregistrerait l'ancien client.
kubectl -n "$NS" delete configmap mcp-client-register --ignore-not-found || exit 1
kubectl -n "$NS" create configmap mcp-client-register --from-file="$dir/values" || {
  echo "ConfigMap non créée : le Job n'est pas lancé." >&2
  exit 1
}
cm=1
rm -rf "${dir:?}/values"  # les fichiers n'ont plus d'usage une fois la ConfigMap créée

# Aucun autre placeholder que l'image. 300 s : sous les 360 s d'activeDeadlineSeconds du Job.
rc=0
started=1
"$ROOT/tools/run-job.sh" "$NS" "$ROOT/k8s/base/mcp-client-register-job.yaml" "$IMAGE" 300 || rc=$?
# Les journaux du pod du Job (run-job.sh les imprime déjà ; pour les relire).
kubectl -n "$NS" logs "job/$JOB" || true
exit "$rc"
