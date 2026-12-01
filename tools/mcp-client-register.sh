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
#   1. contrôles locaux (statut 2) : chaque source est pré-contrôlée (ni lien,
#      fichier ordinaire), puis COPIÉE dans le répertoire privé par une copie
#      bornée à 4097 octets et temporisée (5 s, sans suivre de lien), puis
#      contrôlée sur la copie (ordinaire, non vide, d'au plus 4 Kio ; la source
#      n'est plus relue) ;
#      puis le contexte kubectl courant et le namespace sont affichés et
#      `<contexte>/<namespace>` doit être retapé sur l'entrée standard (la
#      préprod et la prod sont sur le même cluster ; sinon statut 2, rien n'est
#      écrit). Le binaire kubectl est résolu par le PATH seul (`type -P`,
#      chemin absolu exigé : une fonction `kubectl` exportée ne s'interpose
#      pas) ; le contexte confirmé est ensuite épinglé (`--context`) sur
#      chaque kubectl, run-job.sh compris ;
#   2. garde « Job actif » : seul NotFound vaut « pas de Job » ; toute autre
#      erreur (Forbidden, API injoignable) arrête sans rien supprimer ; un
#      Job Complete ou Failed ne lit plus rien ;
#   3. image du déploiement `backend` lue ; vide, arrêt AVANT toute écriture ;
#   4. suppression d'une ConfigMap restée d'un essai, puis création, sous un
#      gestionnaire de champs (`--field-manager`) propre à ce lancement, l'uid
#      créé lu sur la sortie du `create` ; le `cm=1` est posé AVANT le
#      `create` (un signal reçu pendant celui-ci ne laisse pas la ConfigMap).
#      Le nettoyage ne supprime la ConfigMap que si c'est la nôtre : même uid,
#      ou, uid inconnu (create interrompu ou en échec), notre gestionnaire
#      parmi les siens. Jamais de décision sur le texte d'une erreur : un
#      `create` en conflit laisse la ConfigMap de l'autre opérateur en place.
#      Un signal pendant le `create`, ConfigMap encore introuvable au
#      nettoyage : la commande de suppression est donnée à titre préventif
#      (la requête peut être traitée après coup) ;
#   5. tools/run-job.sh (300 s, sous les 360 s d'activeDeadlineSeconds), le
#      kubectl épinglé passé par le PATH ET par RUN_JOB_KUBECTL /
#      WAIT_ROLLOUT_KUBECTL, RUN_JOB_WAIT forcé au wait-rollout.sh du dépôt,
#      WAIT_ROLLOUT_SLEEP / WAIT_ROLLOUT_CLOCK (crochets qui exécutent leur
#      valeur) et BASH_ENV retirés de son environnement : exportées par le
#      shell de l'opérateur, ces variables ne détournent ni le kubectl épinglé
#      ni l'attente, et une fonction `kubectl` exportée est ignorée (un TMPDIR
#      relatif ou contenant « : » est refusé). Rien de plus n'est garanti :
#      une fonction exportée sous le nom d'une autre commande ou d'un builtin
#      (`type`, `env`, `dd`, `jq`…) s'interpose ici comme dans run-job.sh ; elle
#      relève du shell de l'opérateur, que le script n'assainit pas (pas
#      d'`env -i`, qui retirerait aussi ce dont kubectl a besoin) ;
#   6. à la sortie, quelle qu'elle soit : répertoire effacé, ConfigMap
#      supprimée si c'est nous qui l'avons créée. Après un échec de
#      run-job.sh (qui sort en 1 même quand il n'a pas pu arrêter le Job), le
#      Job est relu : actif ou illisible, la ConfigMap est LAISSÉE en place
#      (message et commande de suppression sur stderr). Sur un Ctrl-C (SIGINT
#      au groupe de premier plan), un SIGTERM au groupe
#      (`kill -TERM -- -<pgid>`) ou une coupure du terminal (SIGHUP) une fois
#      le lancement commencé, le Job est d'abord arrêté au premier plan
#      (`delete job --cascade=foreground --wait=true --timeout=90s`, comme
#      tools/run-job.sh ; le handler ignore les signaux suivants, et SIGPIPE :
#      un message qui échoue, terminal raccroché ou tube sans lecteur, ne
#      coupe pas l'arrêt ; il est alors perdu) :
#      supprimer la ConfigMap sous un pod qui tourne le laisserait en
#      FailedMount jusqu'à activeDeadlineSeconds et ferait refuser le rejeu
#      (« Job encore actif »). Si cet arrêt échoue, la ConfigMap est LAISSÉE en
#      place (message et commande de suppression sur stderr). Les kubectl du
#      gestionnaire et du nettoyage, comme la relecture finale des journaux,
#      ont --request-timeout (20 s ; 100 s pour l'arrêt du Job, qui attend
#      jusqu'à 90 s). Après un échec de
#      run-job.sh, un signal reçu pendant la relecture du Job l'arrête aussi
#      d'abord (son état n'est pas établi). Une fois run-job.sh revenu en
#      succès, ou la relecture décidée, un signal ne supprime plus le Job (ses
#      journaux restent lisibles). Le nettoyage ignore INT, TERM, HUP et PIPE ;
#      il va au bout sur INT et HUP : deux appels kubectl, 20 s par requête
#      (une découverte d'API hors cache en ajoute). Ses kubectl gardent INT et
#      HUP ignorés, pas TERM (Go le rétablit) : un TERM envoyé au groupe pendant
#      la libération coupe le kubectl en cours, et la ConfigMap reste, jamais
#      sans un mot (message et commande de suppression sur stderr). Le stderr
#      des kubectl d'arrêt et de libération est relu par le script, puis
#      relayé : un avertissement de kubectl dans un tube sans lecteur le
#      tuerait (SIGPIPE, que Go ne garde pas ignoré) ; relayé à la fin de
#      l'appel, donc jusqu'à 100 s après l'annonce de l'arrêt. Une sortie
#      pendant le lancement sans que le Job soit établi arrêté (signal non
#      piégé comme SIGQUIT, `set -e`) laisse la ConfigMap (message et commande
#      de suppression sur stderr).
#      Statut 130 (INT), 143 (TERM) ou 129 (HUP).
#
# Limite acceptée : la garde lit puis agit, sans verrou ; deux opérateurs
# simultanés se coordonnent à l'oral (k8s/README.md).
# Limite de bash : un trap n'agit qu'au retour de la commande au premier plan.
# Un SIGTERM envoyé au seul PID du script (`kill -TERM <pid>`) attend donc la
# fin de run-job.sh, puis arrête le Job comme les autres ; Ctrl-C,
# `kill -TERM -- -<pgid>` ou la coupure du terminal (SIGHUP au groupe de
# premier plan) atteignent aussi run-job.sh et agissent aussitôt.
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
# `readlink -f` : chemin physique et absolu du script lui-même, tout lien résolu.
# Lancé par un lien vers lui (~/bin/mcp-client-register.sh), dirname sur le chemin
# donné remonterait au dossier du lien ; par un tools/ en lien, un `..` logique
# remonterait au dossier du lien aussi : ni run-job.sh ni le manifeste n'y sont.
# Échec ou chemin vide : refus, jamais une racine devinée. `readlink -f` existe
# dans GNU coreutils, BusyBox et macOS 12.3 et suivants ; ailleurs (macOS plus
# ancien, BSD sans lui), la commande échoue et le script refuse de partir.
self="$(readlink -f -- "${BASH_SOURCE[0]}")" || refuse "chemin du script introuvable."
[ -n "$self" ] || refuse "chemin du script introuvable."
# `CDPATH=''` : défensif. Le chemin est absolu, un CDPATH exporté ne s'y applique
# pas ; vidé quand même, au cas où ce chemin redeviendrait relatif (`cd tools/..`
# consulterait CDPATH, et cd en écrirait le chemin sur stdout, donc dans ROOT). Le
# cas CDPATH du test garde le lancement relatif de bout en bout, pas cette ligne.
# Vide plutôt que nu (`CDPATH= cd`, même effet) : shellcheck y voit une
# affectation ratée (SC1007).
# `cd -P` puis `pwd -P` : chemin physique, `..` compris.
ROOT="$(CDPATH='' cd -P -- "$(dirname -- "$self")/.." && pwd -P)"
JOB=backend-mcp-client-register

# Copie D'ABORD, contrôles ENSUITE sur les copies (jamais la source relue) : un
# fichier remplacé pendant l'invite par un lien ou par un fichier énorme ne
# peut plus partir dans la ConfigMap.
umask 077
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT
# « $dir/bin » entre en tête du PATH de run-job.sh : un « : » dans son chemin
# (TMPDIR hostile ou maladroit) le couperait en deux entrées, dont aucune n'est
# le shim épinglé.
[[ "$dir" != *:* ]] || refuse "répertoire temporaire contenant « : » ($dir) : TMPDIR à corriger."
# Absolu, comme le kubectl résolu plus bas : relatif (TMPDIR relatif), l'entrée du
# PATH et RUN_JOB_KUBECTL dépendraient du répertoire courant de chaque processus.
case "$dir" in
  /*) ;;
  *) refuse "répertoire temporaire en chemin relatif ($dir) : TMPDIR à corriger." ;;
esac
mkdir "$dir/values"
for f in client-id name redirect-uris; do
  # Pré-contrôle : ni lien, ni tube, ni périphérique (une copie bloquerait ou
  # lirait sans fin).
  [ ! -L "$SRC/$f" ] || refuse "lien symbolique refusé : $SRC/$f (fichier ordinaire attendu)."
  [ -f "$SRC/$f" ] || refuse "fichier ordinaire absent : $SRC/$f."
  # Copie BORNÉE (4097 octets au plus : un de plus que la limite, pour la voir
  # dépassée) et TEMPORISÉE (5 s) : un fichier énorme, ou remplacé après le
  # pré-contrôle par un tube, n'est jamais lu en entier. `dd` plutôt que
  # `head -c` : iflag=nofollow refuse un lien posé entre le pré-contrôle et la
  # copie (head le suivrait) ; fullblock lit jusqu'à 4097 octets même par
  # morceaux. Les coreutils GNU (Debian) et uutils (runner ubuntu-26.04, où les
  # cas `nofollow` passent) acceptent ces options. --foreground : timeout reste
  # dans le groupe du terminal, donc un Ctrl-C atteint dd et arrête le script
  # aussitôt (sans lui, timeout s'isole dans son propre groupe : le signal attend
  # les 5 s, puis la copie passe pour impossible) ; dd n'a pas d'enfant, que
  # --foreground laisserait hors délai.
  # Le signal ne se lit PAS dans le code de sortie de timeout : GNU timeout se
  # renvoie le signal (bash meurt avec lui), mais celui d'uutils le relaie à dd,
  # attend, puis sort par un code numérique (128 + n) sans se le renvoyer ; bash
  # croit alors le signal traité et le script conclurait à une « copie
  # impossible » (statut 2). Les traps notent donc le signal reçu pendant la
  # copie ; il est renvoyé au script une fois les dispositions rétablies. Un
  # signal ignoré à l'entrée du script ne se piège pas (bash l'interdit) : ces
  # traps y sont sans effet, rien n'est noté, la copie suit son cours comme avant.
  # Un SIGTERM envoyé au seul script (pas au groupe) attend désormais la fin de la
  # copie, 5 s au plus et quelques millisecondes en pratique pour 4 Kio : accepté,
  # et `dd` n'écrit plus dans un dossier en cours d'effacement. `trap -` rétablit
  # la disposition par défaut, non un trap précédent : aucun trap INT/TERM/HUP
  # n'existe avant cette boucle, et en ajouter un plus haut demanderait de le
  # restaurer ici.
  got_signal=""
  trap 'got_signal=INT' INT
  trap 'got_signal=TERM' TERM
  trap 'got_signal=HUP' HUP
  copy_status=0
  timeout --foreground 5 dd if="$SRC/$f" of="$dir/values/$f" bs=4097 count=1 iflag=nofollow,fullblock status=none 2> /dev/null \
    || copy_status=$?
  trap - INT TERM HUP
  # Disposition par défaut rétablie : le script meurt du signal reçu (le trap
  # EXIT efface « $dir »), sans « copie impossible » ni appel à kubectl.
  if [ -n "$got_signal" ]; then
    kill -s "$got_signal" "$$"
  fi
  [ "$copy_status" -eq 0 ] || refuse "copie impossible : $SRC/$f."
  # Fichier ordinaire (ni lien symbolique, ni autre), non vide, d'au plus 4 Kio :
  # un lien pourrait pointer hors du dossier, un fichier énorme remplirait la
  # ConfigMap (1 Mio max côté API) ou le journal du Job.
  [ ! -L "$dir/values/$f" ] || refuse "lien symbolique refusé : $SRC/$f (fichier ordinaire attendu)."
  [ -f "$dir/values/$f" ] || refuse "fichier ordinaire absent : $SRC/$f."
  [ -s "$dir/values/$f" ] || refuse "fichier vide : $SRC/$f."
  [ "$(wc -c < "$dir/values/$f")" -le 4096 ] || refuse "fichier de plus de 4 Kio : $SRC/$f."
done

# Confirmation du cluster et du namespace visés. Le namespace est en liste
# fermée, mais le cluster est celui du contexte COURANT de kubectl (un minikube
# de formation, par exemple), et la préprod et la prod sont sur le MÊME cluster :
# le contexte seul ne les distingue pas. L'opérateur retape donc
# <contexte>/<namespace>. Dans un bloc collé, l'invite attend la frappe ; la
# séparation en deux étapes et cette saisie sont le garde-fou.
#
# Le binaire kubectl est résolu une fois, par le PATH seul (`type -P` ignore une
# fonction ou un alias, `export -f kubectl` compris), et doit être un chemin
# absolu : un chemin relatif changerait de sens dans le shim. Tous les appels
# du script, cette lecture du contexte comprise, passent par lui.
real_kubectl="$(type -P kubectl)" || refuse "kubectl introuvable dans le PATH."
case "$real_kubectl" in
  /*) ;;
  *) refuse "kubectl résolu en chemin relatif ($real_kubectl) : PATH à corriger." ;;
esac
context="$("$real_kubectl" config current-context 2> /dev/null)" || context=""
[ -n "$context" ] || refuse "contexte kubectl courant illisible : rien n'est écrit."
expected="$context/$NS"
{
  echo "Contexte kubectl : $context"
  echo "Namespace        : $NS"
  printf 'Retaper %s pour confirmer : ' "$expected"
} >&2
answer=""
IFS= read -r answer || answer=""
[ "$answer" = "$expected" ] || refuse "cluster non confirmé (attendu : $expected) : rien n'est écrit."

# Le contexte confirmé est épinglé : chaque kubectl, ceux de tools/run-job.sh et
# de tools/wait-rollout.sh compris, reçoit --context. Un `kubectl config
# use-context` lancé ailleurs pendant l'exécution ne change donc pas de cluster.
# Aucun kubeconfig aplati n'est écrit (il copierait des jetons sur disque) : un
# court script `kubectl` en tête du PATH du seul run-job.sh.
quote() { printf "'%s'" "${1//\'/\'\\\'\'}"; }
mkdir "$dir/bin"
printf '#!/bin/sh\nexec %s --context %s "$@"\n' "$(quote "$real_kubectl")" "$(quote "$context")" > "$dir/bin/kubectl"
chmod 700 "$dir/bin/kubectl"
kc() { "$real_kubectl" --context "$context" "$@"; }
# Nettoyage et arrêt : bornés, sinon une API injoignable fait pendre le script
# (et `trap '' INT TERM HUP` est hérité : un second Ctrl-C n'y peut rien).
kq() { kc --request-timeout=20s "$@"; }

cm=0       # 1 dès que ce script tente le `create` : le nettoyage vérifie alors à qui est la ConfigMap
cm_uid=""  # uid de la ConfigMap créée, lu sur la sortie du `create` quand il aboutit
interrupted=0  # 1 dès qu'un signal arrête le script (on_signal)
started=0  # 1 tant que l'état du Job n'est pas établi (jusqu'au retour de run-job.sh en succès, jusqu'à la décision après un échec, ou jusqu'à son arrêt réussi par on_signal) ; à 1, le nettoyage laisse la ConfigMap
# Gestionnaire de champs propre à ce lancement (managedFields de l'objet créé) :
# il désigne notre ConfigMap même quand un signal coupe le `create` avant que
# son uid ne nous parvienne. Jamais de décision sur le texte d'une erreur
# (kubectl 1.35 écrit un conflit « failed to create configmap: … already
# exists », sans le mot AlreadyExists).
owner="mcp-client-register-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
[[ "$owner" =~ ^mcp-client-register-[0-9a-f]{16}$ ]] || refuse "aléa illisible (/dev/urandom) : rien n'est écrit."
# Contexte quoté : la commande affichée se colle telle quelle dans un shell,
# même avec une espace ou une apostrophe dans le nom du contexte.
manual_delete="kubectl --context $(quote "$context") -n $NS delete configmap mcp-client-register"

# Supprime la ConfigMap si, et seulement si, c'est celle que ce script a créée :
# même uid que celle que le `create` a rendue, ou, si cet uid n'est pas connu
# (create interrompu ou en échec), notre gestionnaire de champs parmi les siens.
# Absente : rien à faire. Illisible ou à un autre : laissée, et dit.
# Limite : entre cette lecture et le delete (par nom), une autre ConfigMap
# pourrait prendre la place de la nôtre ; kubectl n'offre pas de précondition
# d'uid au delete. Appelée par le seul nettoyage : signaux ignorés, sans `set -e`.
# shellcheck disable=SC2317  # appelée par trap, shellcheck ne le voit pas
release_configmap() {
  local live uid managers err
  if ! live="$(kq -n "$NS" get configmap mcp-client-register --ignore-not-found --show-managed-fields \
    -o 'jsonpath={.metadata.uid} {.metadata.managedFields[*].manager}' 2> /dev/null)"; then
    echo "mcp-client-register.sh : lecture de la ConfigMap impossible ; laissée en place. Si c'est la nôtre, une fois le Job parti : $manual_delete" >&2
    return 0
  fi
  if [ -z "$live" ]; then
    # Un `create` coupé par un signal avant sa réponse a pu partir quand même :
    # traité après cette lecture, il poserait une ConfigMap que personne ne voit.
    # Hors signal, un `create` en échec n'a rien créé : rien à dire.
    if [ "$interrupted" -ne 0 ] && [ -z "$cm_uid" ]; then
      echo "mcp-client-register.sh : ConfigMap introuvable, mais le create a été interrompu ; si une ConfigMap mcp-client-register apparaît (requête traitée après coup) : $manual_delete" >&2
    fi
    return 0
  fi
  uid="${live%% *}"
  managers=" ${live#* } "
  if [ -n "$cm_uid" ]; then
    [ "$uid" = "$cm_uid" ] || {
      echo "mcp-client-register.sh : la ConfigMap n'est plus celle que ce script a créée (autre uid) : laissée en place." >&2
      return 0
    }
  elif [[ "$managers" != *" $owner "* ]]; then
    echo "mcp-client-register.sh : la ConfigMap n'a pas été créée par ce lancement : laissée en place." >&2
    return 0
  fi
  # stdout vers /dev/null : kubectl y écrit « deleted » une fois la suppression faite.
  # stderr relu, puis relayé par bash : il peut y écrire un avertissement (en-tête
  # Warning de l'API, limitation côté client). Dans un tube sans lecteur (`2>&1 |
  # tee`, tee tué par le Ctrl-C), Go meurt de SIGPIPE à la première écriture sur
  # le fd 1 ou 2, même ignoré : la suppression faite passerait pour un échec.
  # bash, lui, garde PIPE ignoré (cleanup) : son relais échoue seulement (EPIPE).
  # Un échec (API injoignable, kubectl tué par un TERM, que Go ne garde pas
  # ignoré) laisse peut-être la ConfigMap : jamais sans un mot.
  if ! err="$(kq -n "$NS" delete configmap mcp-client-register --ignore-not-found 2>&1 > /dev/null)"; then
    [ -z "$err" ] || printf '%s\n' "$err" >&2
    echo "mcp-client-register.sh : suppression de la ConfigMap non confirmée ; si elle existe encore : $manual_delete" >&2
  elif [ -n "$err" ]; then
    printf '%s\n' "$err" >&2
  fi
}

# shellcheck disable=SC2317  # appelées par trap, shellcheck ne le voit pas
cleanup() {
  local rc=$?
  # Un Ctrl-C (ou TERM, HUP) pendant la lecture ou la suppression de la
  # ConfigMap couperait le kubectl et sortirait par on_signal : ConfigMap laissée,
  # sans un mot. Le nettoyage va donc au bout, signaux ignorés. Ses kubectl
  # gardent INT et HUP ignorés (hérités) ; TERM, non : Go le rétablit, un TERM au
  # groupe tue le kubectl en cours, et release_configmap le dit avec la commande
  # (ConfigMap laissée, échec fermé). Durée : deux appels kq, --request-timeout=20s
  # par requête (une découverte d'API hors cache en ajoute). PIPE aussi : stderr
  # peut être un tube sans lecteur (`2>&1 | tee`, tee parti) ; un message, ou le
  # relais de ce que kubectl a écrit, y lèverait SIGPIPE et couperait la
  # libération. Ignoré, l'écriture échoue seulement (EPIPE) ; kubectl, qui en
  # mourrait même ignoré (Go), n'écrit que vers /dev/null et vers le script.
  trap '' INT TERM HUP PIPE
  # Au mieux, sans `set -e` (voir on_signal) : un message en échec (terminal
  # raccroché) ou un `rm` refusé ne doit pas faire sauter la libération.
  set +e
  rm -rf "${dir:?}"
  if [ "$cm" -ne 0 ]; then
    if [ "$started" -ne 0 ]; then
      # Sortie pendant le lancement sans que le Job soit établi arrêté : signal
      # que le script ne piège pas (SIGQUIT, SIGUSR1…), `set -e`. Un pod peut
      # vivre encore : supprimer la ConfigMap le laisserait en FailedMount, ou
      # lui ferait lire une ConfigMap disparue. Elle reste, avec la commande.
      cm=0
      echo "mcp-client-register.sh : sortie pendant le lancement, Job non arrêté ; ConfigMap laissée en place, l'issue est incertaine. Une fois le Job parti : $manual_delete" >&2
    else
      release_configmap
    fi
  fi
  exit "$rc"
}
# Arrête le Job avant que la ConfigMap ne disparaisse (voir l'en-tête).
# shellcheck disable=SC2317
on_signal() {
  # Un second signal ne doit pas ré-entrer pendant l'arrêt du Job. HUP compris :
  # une coupure du terminal en envoie souvent deux (noyau, puis shell de session),
  # et l'ignorer ici le fait ignorer aussi par le kubectl de l'arrêt (hérité).
  # PIPE : stderr peut être un tube dont le lecteur est parti (`2>&1 | tee`, tee
  # tué par le même Ctrl-C) ; le premier message lèverait SIGPIPE, qui lancerait
  # le nettoyage avant l'arrêt du Job. Ignoré, l'écriture échoue seulement (EPIPE)
  # — pour bash : kubectl (Go) meurt de SIGPIPE même ignoré, d'où le stdout de
  # l'arrêt vers /dev/null et son stderr relu par le script, puis relayé une fois
  # l'appel fini (jusqu'à 100 s après l'annonce ; un message de kubectl arrive
  # donc en retard, jamais perdu tant que stderr reste lisible). Go ne garde pas
  # non plus TERM ignoré : un second TERM au groupe tue l'arrêt en cours, qui
  # échoue (ConfigMap laissée, avec la commande).
  trap '' INT TERM HUP PIPE
  # Au mieux, sans `set -e` : après une coupure du terminal, toute écriture sur
  # stderr échoue (EIO), et le premier message ferait sortir avant l'arrêt du
  # Job. `set +e` plutôt que `|| true` sur chaque echo : il couvre aussi les
  # messages ajoutés plus tard et les autres échecs incidents. Il ne fuit pas :
  # ce gestionnaire et le nettoyage (release_configmap compris) finissent
  # toujours par `exit`, et leurs décisions reposent sur des `if` explicites,
  # jamais sur `set -e`.
  set +e
  interrupted=1
  if [ "$started" -ne 0 ]; then
    # Borne réelle : --timeout=90s côté suppression, --request-timeout=100s
    # côté requête ; environ 100 s, pas 90.
    echo "mcp-client-register.sh : arrêt du Job en cours (environ 100 s au plus)…" >&2
    # Comme tools/run-job.sh : cascade au premier plan, pour attendre les pods
    # (le conteneur, en PID 1, survit jusqu'à 30 s et peut encore enregistrer).
    # 100 s de borne de requête : le delete attend jusqu'à 90 s.
    # stdout vers /dev/null : son « deleted » tuerait kubectl dans un tube sans
    # lecteur, et l'arrêt passerait pour un échec. stderr relu, puis relayé par
    # bash (PIPE ignoré : EPIPE au pire) : un avertissement (en-tête Warning de
    # l'API, limitation côté client) l'aurait tué de même.
    local err
    if err="$(kc --request-timeout=100s -n "$NS" delete job "$JOB" --ignore-not-found \
      --cascade=foreground --wait=true --timeout=90s 2>&1 > /dev/null)"; then
      [ -z "$err" ] || printf '%s\n' "$err" >&2
      # Job parti, pods compris : le nettoyage peut libérer la ConfigMap.
      started=0
    else
      [ -z "$err" ] || printf '%s\n' "$err" >&2
      # Un pod peut vivre encore : supprimer la ConfigMap le laisserait en FailedMount.
      cm=0
      echo "mcp-client-register.sh : l'arrêt du Job a échoué ; ConfigMap laissée en place. Une fois le Job parti : $manual_delete" >&2
    fi
    echo "mcp-client-register.sh : interrompu ; l'issue est incertaine. Vérifier dans le backoffice si le client a été enregistré avant de relancer." >&2
  fi
  exit "$1"
}
trap cleanup EXIT
trap 'on_signal 130' INT
trap 'on_signal 143' TERM
# Coupure du terminal (SIGHUP) : non piégé, il lançait aussitôt le nettoyage, qui
# supprimait la ConfigMap sans arrêter le Job.
trap 'on_signal 129' HUP

# Garde « Job actif ».
existing="$(kc -n "$NS" get job "$JOB" --ignore-not-found -o name 2> "$dir/kubectl.err")" || {
  echo "Lecture du Job $JOB impossible (autre chose que NotFound) : arrêt." >&2
  cat "$dir/kubectl.err" >&2
  exit 1
}
if [ -n "$existing" ]; then
  conditions="$(kc -n "$NS" get job "$JOB" \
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
IMAGE="$(kc -n "$NS" get deploy backend -o jsonpath='{.spec.template.spec.containers[?(@.name=="php-fpm")].image}')" || exit 1
[ -n "$IMAGE" ] || {
  echo "Image du déploiement backend introuvable (jsonpath vide) dans $NS : arrêt." >&2
  exit 1
}

# Seuls les trois fichiers attendus (copiés et contrôlés plus haut) partent dans la ConfigMap.

# Une ConfigMap restée d'un essai précédent ferait échouer le `create` (conflit) :
# le Job enregistrerait l'ancien client.
kc -n "$NS" delete configmap mcp-client-register --ignore-not-found || exit 1
# Drapeau posé AVANT le `create` : un signal reçu après la création côté serveur
# mais avant le retour de kubectl ne laisse pas la ConfigMap sur le cluster.
# Le nettoyage ne supprime que la nôtre (release_configmap) : un `create` en
# conflit (un autre opérateur l'a créée entre-temps) ne touche jamais la sienne.
cm=1
if ! cm_uid="$(kc -n "$NS" create configmap mcp-client-register --field-manager="$owner" \
  -o 'jsonpath={.metadata.uid}' --from-file="$dir/values" 2> "$dir/kubectl.err")" || [ -z "$cm_uid" ]; then
  cm_uid=""
  cat "$dir/kubectl.err" >&2
  echo "ConfigMap non créée : le Job n'est pas lancé (une ConfigMap d'un autre opérateur reste en place)." >&2
  exit 1
fi
rm -rf "${dir:?}/values"  # les fichiers n'ont plus d'usage une fois la ConfigMap créée

# Aucun autre placeholder que l'image. 300 s : sous les 360 s d'activeDeadlineSeconds du Job.
# Au premier plan, jamais en arrière-plan (`&` + `wait`) : un bash non
# interactif y ignore SIGINT, run-job.sh continuerait pendant l'arrêt du Job.
# Un signal au seul PID attend donc son retour (en-tête, « Limite de bash »).
rc=0
started=1
# Le `kubectl` épinglé, pour run-job.sh et wait-rollout.sh, par TOUS leurs
# chemins : en tête du PATH (un `kubectl` nu) ET dans leurs variables
# (RUN_JOB_KUBECTL, WAIT_ROLLOUT_KUBECTL), qu'une valeur exportée par le shell de
# l'opérateur détournerait sinon vers un autre contexte. RUN_JOB_WAIT est forcé
# au wait-rollout.sh du dépôt (le défaut de run-job.sh, écrit ici pour qu'une
# valeur héritée ne le remplace pas). WAIT_ROLLOUT_SLEEP et WAIT_ROLLOUT_CLOCK,
# crochets de test de wait-rollout.sh qui EXÉCUTENT leur valeur, sont retirés,
# comme BASH_ENV, que tout bash non interactif source au démarrage (run-job.sh
# et wait-rollout.sh compris) : il y redéfinirait le kubectl. Les fonctions
# exportées sous un autre nom passent (voir l'en-tête, point 5).
env -u WAIT_ROLLOUT_SLEEP -u WAIT_ROLLOUT_CLOCK -u BASH_ENV \
  PATH="$dir/bin:$PATH" \
  RUN_JOB_KUBECTL="$dir/bin/kubectl" \
  WAIT_ROLLOUT_KUBECTL="$dir/bin/kubectl" \
  RUN_JOB_WAIT="$ROOT/tools/wait-rollout.sh" \
  "$ROOT/tools/run-job.sh" "$NS" "$ROOT/k8s/base/mcp-client-register-job.yaml" "$IMAGE" 300 || rc=$?
# run-job.sh sort en 1 aussi quand il n'a pas pu arrêter le Job (il peut encore
# lire la ConfigMap et aboutir) : un code de sortie à part casserait ses deux
# appelants qui testent `-eq 1` (sonde hba du pipeline, smoke-messenger-probe).
# Après tout échec, on relit donc le Job : absent, Complete ou Failed, la
# ConfigMap peut partir ; actif ou illisible, elle reste, avec la commande.
if [ "$rc" -ne 0 ]; then
  job_after=""
  if job_after="$(kq -n "$NS" get job "$JOB" --ignore-not-found \
    -o 'jsonpath={.metadata.name} {.status.conditions[?(@.status=="True")].type}' 2> /dev/null)"; then
    job_name="${job_after%% *}"
    job_conditions=" ${job_after#* } "
  else
    job_name="illisible"
    job_conditions=""
  fi
  if [ -n "$job_name" ] && [[ "$job_conditions" != *" Complete "* ]] && [[ "$job_conditions" != *" Failed "* ]]; then
    cm=0
    echo "mcp-client-register.sh : le Job est peut-être encore actif ; ConfigMap laissée en place. Une fois le Job parti : $manual_delete" >&2
  fi
fi
# `started` reste à 1 jusqu'à cette décision : un signal reçu pendant la relecture
# (jusqu'à 20 s) arrête d'abord le Job, dont l'état n'est pas établi, et ne
# laisse partir la ConfigMap que si cet arrêt aboutit (on_signal). Le Job est
# désormais terminé, arrêté ou laissé avec sa commande : un Ctrl-C pendant la
# lecture des journaux ne doit plus le supprimer, donc ces journaux.
started=0
# Les journaux du pod du Job (run-job.sh les imprime déjà ; pour les relire).
# Bornés comme tout appel d'après le lancement : une API devenue muette ne doit
# pas retenir, jusqu'au Ctrl-C, un enregistrement qui a réussi.
kq -n "$NS" logs "job/$JOB" || true
exit "$rc"
