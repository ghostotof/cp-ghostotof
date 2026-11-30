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
#   1. contrôles locaux (statut 2) : trois fichiers ordinaires (ni lien, ni
#      dossier), d'au plus 4 Kio ; puis le contexte kubectl courant et le
#      namespace sont affichés et le nom du contexte doit être retapé sur
#      l'entrée standard (sinon statut 2, rien n'est écrit) ;
#   2. garde « Job actif » : seul NotFound vaut « pas de Job » ; toute autre
#      erreur (Forbidden, API injoignable) arrête sans rien supprimer ; un
#      Job Complete ou Failed ne lit plus rien ;
#   3. image du déploiement `backend` lue ; vide, arrêt AVANT toute écriture ;
#   4. suppression d'une ConfigMap restée d'un essai, puis création ; le
#      `cm=1` est posé AVANT le `create` (un signal reçu pendant celui-ci ne
#      laisse pas la ConfigMap) et le nettoyage supprime avec
#      --ignore-not-found (la précédente ayant été supprimée juste avant, la
#      seule course restante est celle, acceptée, de deux opérateurs) ;
#   5. tools/run-job.sh (300 s, sous les 360 s d'activeDeadlineSeconds) ;
#   6. à la sortie, quelle qu'elle soit : répertoire effacé, ConfigMap
#      supprimée si c'est nous qui l'avons créée. Sur INT ou TERM une fois le
#      lancement commencé, le Job est d'abord arrêté au premier plan
#      (`delete job --cascade=foreground --wait=true --timeout=90s`, comme
#      tools/run-job.sh ; le handler ignore les signaux suivants) :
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
# Fichier ordinaire (ni lien symbolique, ni dossier, ni périphérique), non vide,
# d'au plus 4 Kio : un lien pourrait pointer hors du dossier, un fichier énorme
# remplirait la ConfigMap (1 Mio max côté API) ou le journal du Job.
for f in client-id name redirect-uris; do
  [ ! -L "$SRC/$f" ] || refuse "lien symbolique refusé : $SRC/$f (fichier ordinaire attendu)."
  [ -f "$SRC/$f" ] || refuse "fichier ordinaire absent : $SRC/$f."
  [ -s "$SRC/$f" ] || refuse "fichier vide : $SRC/$f."
  [ "$(wc -c < "$SRC/$f")" -le 4096 ] || refuse "fichier de plus de 4 Kio : $SRC/$f."
done

# Confirmation du cluster visé. Le namespace est en liste fermée, mais le
# cluster est celui du contexte COURANT de kubectl (un minikube de formation,
# par exemple) : l'opérateur doit retaper le nom du contexte. Un bloc collé
# (préprod puis prod) fait lire la ligne suivante comme réponse : échec sûr.
context="$(kubectl config current-context 2> /dev/null)" || context=""
[ -n "$context" ] || refuse "contexte kubectl courant illisible : rien n'est écrit."
{
  echo "Contexte kubectl : $context"
  echo "Namespace        : $NS"
  printf 'Retaper le nom du contexte pour confirmer : '
} >&2
answer=""
IFS= read -r answer || answer=""
[ "$answer" = "$context" ] || refuse "contexte non confirmé : rien n'est écrit."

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
  # Un second signal ne doit pas ré-entrer pendant l'arrêt du Job.
  trap '' INT TERM
  if [ "$started" -ne 0 ]; then
    # Comme tools/run-job.sh : cascade au premier plan, pour attendre les pods
    # (le conteneur, en PID 1, survit jusqu'à 30 s et peut encore enregistrer).
    kubectl -n "$NS" delete job "$JOB" --ignore-not-found \
      --cascade=foreground --wait=true --timeout=90s || true
    echo "mcp-client-register.sh : interrompu ; l'issue est incertaine. Vérifier dans le backoffice si le client a été enregistré avant de relancer." >&2
  fi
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
cp -- "$SRC/client-id" "$SRC/name" "$SRC/redirect-uris" "$dir/values/"

# Une ConfigMap restée d'un essai précédent ferait échouer le `create`
# (AlreadyExists) : le Job enregistrerait l'ancien client.
kubectl -n "$NS" delete configmap mcp-client-register --ignore-not-found || exit 1
# Drapeau posé AVANT le `create` : un signal reçu après la création côté serveur
# mais avant le retour de kubectl ne laisse pas la ConfigMap sur le cluster ;
# le nettoyage supprime avec --ignore-not-found.
cm=1
kubectl -n "$NS" create configmap mcp-client-register --from-file="$dir/values" || {
  echo "ConfigMap non créée : le Job n'est pas lancé." >&2
  exit 1
}
rm -rf "${dir:?}/values"  # les fichiers n'ont plus d'usage une fois la ConfigMap créée

# Aucun autre placeholder que l'image. 300 s : sous les 360 s d'activeDeadlineSeconds du Job.
rc=0
started=1
"$ROOT/tools/run-job.sh" "$NS" "$ROOT/k8s/base/mcp-client-register-job.yaml" "$IMAGE" 300 || rc=$?
# Les journaux du pod du Job (run-job.sh les imprime déjà ; pour les relire).
kubectl -n "$NS" logs "job/$JOB" || true
exit "$rc"
