#!/usr/bin/env bash
#
# check-release-gates.sh
# ---------------------------------------------------------------------------
# Vérifie que les jobs qui jugent une release en préprod et les checks requis
# des rulesets disent la même chose (issues #600, #789 et #792). Cinq règles :
#
#   1. une sonde qui accuse un workload que `rollback-preprod` ne ramène pas
#      (aujourd'hui : le pg_hba.conf de `postgres`, #596) tourne dans un job
#      qui n'est PAS un ancêtre de `rollback-preprod`, direct ou transitif.
#      `failure()` y est vrai dès qu'un ancêtre échoue : sonde dans
#      `smoke-test-preprod`, son échec ramenait backend, worker et frontend —
#      qui n'étaient pas en cause — et laissait `postgres` fautif. La sonde
#      doit aussi être lancée par un job, sans quoi la règle serait vide ;
#   2. chaque check requis de `main` et de `develop` (tools/github-settings.sh)
#      est un job du workflow : un job renommé laisserait sinon la PR en
#      attente d'un check qui ne viendra jamais ;
#   3. chaque job qui suit directement `deploy-preprod`, `rollback-preprod`
#      excepté, est un check requis de `main`. Un job rouge mais non requis
#      laisserait fusionner la PR de release, puis la garde 3 de `deploy-prod`
#      (un run `success` exigé) refuserait APRÈS l'avancée de `main` ;
#   4. chaque job de qualité dont dépend la release — ancêtre, direct ou
#      transitif (`needs`), de `release-version` ou de `deploy-prod` — est un
#      check requis de `develop` (DEVELOP_REQUIRED_CHECKS). Un job rouge mais
#      non requis laisserait fusionner vers `develop` un code que la release
#      refusera ensuite, puisqu'elle le `needs` : le contraire du « check requis
#      = la phase 1 » de la spec 0006 (D9 c). Les jobs de déploiement n'en sont
#      pas : ils sont écartés par une liste nommée, sans motif ni regex
#      (EXCLUDED_DEPLOY_JOBS) ; le parcours des ancêtres, lui, traverse ces
#      jobs, et un job de qualité derrière `build-images` reste jugé. Un nom de
#      la liste qui n'est plus un job du workflow est une erreur (1), pour
#      qu'une liste périmée ne reste pas muette ; une racine absente du
#      workflow est une erreur de lecture (2) ;
#   5. l'inverse : chaque check requis de `develop` qui est un job du workflow
#      est un ancêtre, direct ou transitif, de `release-version` ET de
#      `deploy-prod`. Sans elle, la release pouvait partir sans un job que
#      `develop` exige : avant #792, `deploy-prod` n'attendait ni
#      `lsp-check-backend`, ni `rabbitmq-conf`, ni `postgres-hba`, et
#      `release-version` n'attendait pas `lsp-check-backend` ; seule la garde 3
#      de `deploy-prod` (un run `success` de `release/<version>` exigé) le
#      rattrapait, et après l'avancée de `main`. Un check sans job est déjà
#      signalé par la règle 2 : la règle 5 l'ignore.
#
# Les règles 4 et 5 ensemble garantissent que les deux racines attendent
# exactement les mêmes jobs de qualité, ceux de DEVELOP_REQUIRED_CHECKS.
#
# Un fichier en CRLF n'est pas corrigé ici : un pipeline.yml en CRLF sort en 2
# (jobs rollback-preprod et deploy-preprod introuvables) et les règles 4 et 5
# en héritent, échec fermé ; un github-settings.sh en CRLF est lu sans écart.
#
# Le YAML est lu par son indentation, comme check-workflow-timeouts.sh : jobs à
# 2 espaces sous `jobs:`, clés de job à 4, `needs` en liste en ligne
# (`[a, b]`), en scalaire ou en liste en bloc. Une ligne de commentaire ne
# lance rien. Les checks requis sont lus sur les deux lignes
# `MAIN_REQUIRED_CHECKS=(…)` et `DEVELOP_REQUIRED_CHECKS=(…)` du script de
# réglages : absentes, en double ou vides, c'est une erreur de lecture (2),
# jamais un faux vert.
#
# Usage :  tools/check-release-gates.sh [<pipeline.yml> <github-settings.sh>]
#          (sans argument : les fichiers du dépôt)
# Sortie : 0 si cohérent, 1 en listant chaque écart, 2 sur erreur d'usage ou
#          de lecture ; un parcours des ancêtres interrompu sort avec le code
#          de son échec, conservé (le message le répète). Raison, comme le trap
#          EXIT de github-settings.sh : l'échec réel est l'information urgente,
#          un code générique le masquerait. Limite acceptée : une erreur `set -u`
#          dans le parcours sort en 1, le code des écarts (mesuré, bash 5.2) ; le
#          message « Parcours … interrompu » lève l'ambiguïté.
# ---------------------------------------------------------------------------
set -euo pipefail

ROLLBACK_JOB=rollback-preprod
DEPLOY_JOB=deploy-preprod
# Manifestes de sonde dont l'échec ne doit jamais ramener l'application : ils
# accusent un workload que ROLLBACK_JOB ne touche pas.
NO_ROLLBACK_PROBES=(k8s/base/postgres-hba-probe-job.yaml)
# Règles 4 et 5 : les deux jobs dont dépend la release, racines du parcours des ancêtres.
VERSION_JOB=release-version
PROD_JOB=deploy-prod
# Règle 4 : les jobs de déploiement de la release. Ce ne sont pas des jobs de
# qualité : ils tournent sur `release/**` ou `main` seulement (la phase 1, celle
# de `develop`, n'en lance aucun), et leurs résultats sont jugés par les checks
# requis de `main`, pas par ceux de `develop`. Liste NOMMÉE, jamais un motif ni
# une regex (`*-preprod`, `deploy-*`) : un nouveau job de qualité au nom proche
# serait écarté en silence. Tout autre ancêtre de la release est un job de
# qualité et doit être un check requis de `develop`.
EXCLUDED_DEPLOY_JOBS=(
  release-version build-images deploy-preprod smoke-test-preprod audit-preprod
  postgres-hba-preprod rollback-preprod deploy-prod finalize-release audit-prod
)

usage() { echo "Usage : $0 [<pipeline.yml> <github-settings.sh>]" >&2; exit 2; }
case "$#" in
  0)
    root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    set -- "$root/.github/workflows/pipeline.yml" "$root/tools/github-settings.sh"
    ;;
  2) ;;
  *) usage ;;
esac
pipeline="$1" settings="$2"
for file in "$pipeline" "$settings"; do
  if [ ! -f "$file" ]; then
    printf 'Fichier introuvable : %s\n' "$file" >&2
    exit 2
  fi
done

# ---- lecture du workflow ------------------------------------------------------
# Une ligne par fait : « JOB <nom> », « NEED <job> <besoin> », « RUN <job> <manifeste> ».
probes="$(IFS='|'; printf '%s' "${NO_ROLLBACK_PROBES[*]}")"
facts="$(awk -v probes="$probes" '
  BEGIN { n = split(probes, probe, "|") }
  function add_needs(list,   k, parts, item, i) {
    gsub(/[][]/, "", list)
    k = split(list, parts, ",")
    for (i = 1; i <= k; i++) {
      item = parts[i]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", item)
      if (item != "") printf "NEED %s %s\n", job, item
    }
  }
  /^jobs:[[:space:]]*(#.*)?$/ { in_jobs = 1; next }
  /^[^[:space:]#]/ { in_jobs = 0; next }
  !in_jobs { next }
  /^  [A-Za-z0-9_-]+:[[:space:]]*(#.*)?$/ {
    job = $1; sub(/:$/, "", job); in_needs = 0
    printf "JOB %s\n", job
    next
  }
  /^    needs:/ {
    value = $0; sub(/^    needs:[[:space:]]*/, "", value); sub(/[[:space:]]*#.*$/, "", value)
    if (value == "") { in_needs = 1 } else { in_needs = 0; add_needs(value) }
    next
  }
  in_needs && /^      - / { value = $0; sub(/^      - /, "", value); sub(/[[:space:]]*#.*$/, "", value); add_needs(value); next }
  /^    [A-Za-z0-9_-]+:/ { in_needs = 0 }
  /^[[:space:]]*#/ { next }
  job != "" {
    for (p = 1; p <= n; p++) if (index($0, probe[p])) printf "RUN %s %s\n", job, probe[p]
  }
' "$pipeline")"

declare -A is_job=() needs_of=()
while read -r kind a b; do
  case "$kind" in
    JOB)  is_job["$a"]=1 ;;
    NEED) needs_of["$a"]="${needs_of[$a]:-} $b" ;;
  esac
done <<<"$facts"

if [ -z "${is_job[$ROLLBACK_JOB]:-}" ] || [ -z "${is_job[$DEPLOY_JOB]:-}" ]; then
  printf 'Jobs %s et %s introuvables dans %s : lecture impossible.\n' "$ROLLBACK_JOB" "$DEPLOY_JOB" "$pipeline" >&2
  exit 2
fi
# Règle 4 : une racine absente (renommée, supprimée) ne jugerait plus rien ; on
# nomme celle qui manque.
missing_root=0
for root in "$VERSION_JOB" "$PROD_JOB"; do
  if [ -z "${is_job[$root]:-}" ]; then
    printf 'Job %s introuvable dans %s : lecture impossible.\n' "$root" "$pipeline" >&2
    missing_root=1
  fi
done
[ "$missing_root" -eq 0 ] || exit 2

# ---- lecture des checks requis --------------------------------------------------
# required_checks <variable> : les noms entre parenthèses de l'unique ligne
# `<variable>=(…)`.
required_checks() {
  local var="$1" lines
  lines="$(grep -E "^$var=\(" "$settings" || true)"
  if [ -z "$lines" ] || [ "$(printf '%s\n' "$lines" | wc -l)" -ne 1 ]; then
    printf '%s : une ligne %s=(…) attendue exactement.\n' "$settings" "$var" >&2
    return 2
  fi
  lines="${lines#*\(}"
  lines="${lines%%\)*}"
  if [ -z "${lines//[[:space:]]/}" ]; then
    printf '%s : %s est vide.\n' "$settings" "$var" >&2
    return 2
  fi
  printf '%s\n' "$lines"
}
main_checks="$(required_checks MAIN_REQUIRED_CHECKS)" || exit 2
develop_checks="$(required_checks DEVELOP_REQUIRED_CHECKS)" || exit 2

errors=()

# ancestors_of <job> : les ancêtres de <job> — ses `needs`, directs ou
# transitifs —, un par ligne, en parcours largeur. Le parcours traverse tous les
# jobs, exclus ou non ; un job déjà vu n'est ni répété ni reparcouru (un cycle ne
# boucle pas).
ancestors_of() {
  local -A seen=()
  local queue=("$1") current need
  while [ "${#queue[@]}" -gt 0 ]; do
    current="${queue[0]}"
    queue=("${queue[@]:1}")
    for need in ${needs_of[$current]:-}; do
      if [ -z "${seen[$need]:-}" ]; then
        seen["$need"]=1
        queue+=("$need")
        printf '%s\n' "$need"
      fi
    done
  done
}

# ---- règle 1 : les sondes hors des ancêtres du rollback ------------------------
# Capturé d'abord, sans substitution de processus (`< <(…)`), dont le code de
# sortie se perd : un échec du parcours sort ici avec son propre code, conservé
# (une erreur `set -u` sort en 1, voir l'en-tête). Le `||` éteint `set -e` dans la
# fonction : une commande ordinaire qui y échouerait passerait inaperçue, d'où
# une fonction sans commande faillible.
rollback_ancestors="$(ancestors_of "$ROLLBACK_JOB")" ||
  { status=$?; echo "Parcours des ancêtres de $ROLLBACK_JOB interrompu : lecture impossible (code $status, celui de l'échec)." >&2; exit "$status"; }
declare -A ancestor=()
while read -r job; do
  [ -n "$job" ] || continue
  ancestor["$job"]=1
done <<<"$rollback_ancestors"

for manifest in "${NO_ROLLBACK_PROBES[@]}"; do
  launchers="$(awk -v m="$manifest" '$1 == "RUN" && $3 == m { print $2 }' <<<"$facts" | sort -u)"
  if [ -z "$launchers" ]; then
    errors+=("$manifest n'est lancé par aucun job : la règle « sonde hors rollback » ne porterait sur rien")
    continue
  fi
  for job in $launchers; do
    if [ -n "${ancestor[$job]:-}" ]; then
      errors+=("job $job lance $manifest et précède $ROLLBACK_JOB : son échec ramènerait l'application, pas le workload en cause")
    fi
  done
done

# ---- règle 2 : chaque check requis est un job ---------------------------------
for check in $main_checks; do
  [ -n "${is_job[$check]:-}" ] || errors+=("check requis de main « $check » : aucun job de ce nom dans $pipeline")
done
for check in $develop_checks; do
  [ -n "${is_job[$check]:-}" ] || errors+=("check requis de develop « $check » : aucun job de ce nom dans $pipeline")
done

# ---- règle 3 : chaque job après deploy-preprod est requis sur main ------------
for job in "${!is_job[@]}"; do
  [ "$job" = "$ROLLBACK_JOB" ] && continue
  case " ${needs_of[$job]:-} " in
    *" $DEPLOY_JOB "*)
      case " $(printf '%s' "$main_checks" | tr -s '[:space:]' ' ') " in
        *" $job "*) ;;
        *) errors+=("job $job (après $DEPLOY_JOB) n'est pas un check requis de main : rouge, il laisserait pourtant fusionner la PR de release") ;;
      esac
      ;;
  esac
done

# ---- règle 4 : chaque job de qualité dont dépend la release est requis sur develop
excluded=" ${EXCLUDED_DEPLOY_JOBS[*]} "
for name in "${EXCLUDED_DEPLOY_JOBS[@]}"; do
  [ -n "${is_job[$name]:-}" ] || errors+=("nom exclu « $name » : aucun job de ce nom dans $pipeline (EXCLUDED_DEPLOY_JOBS est périmée)")
done

# Pour chaque ancêtre d'une racine, les racines qui en dépendent (« a, b »), pour
# n'écrire qu'une erreur par job.
# root_ancestor["<racine> <job>"] : le job est un ancêtre de cette racine (règle 5).
declare -A release_roots=() root_ancestor=()
for root in "$VERSION_JOB" "$PROD_JOB"; do
  # Même règle que pour le rollback : le code de l'échec est conservé.
  root_ancestors="$(ancestors_of "$root")" ||
    { status=$?; echo "Parcours des ancêtres de $root interrompu : lecture impossible (code $status, celui de l'échec)." >&2; exit "$status"; }
  while read -r job; do
    [ -n "$job" ] || continue
    release_roots["$job"]="${release_roots[$job]:+${release_roots[$job]}, }$root"
    root_ancestor["$root $job"]=1
  done <<<"$root_ancestors"
done

develop_set=" $(printf '%s' "$develop_checks" | tr -s '[:space:]' ' ') "
# Racines sans `needs` : tableau vide, que `set -u` refuse de développer avant
# bash 4.4.
if [ "${#release_roots[@]}" -gt 0 ]; then
  for job in "${!release_roots[@]}"; do
    case "$excluded" in
      *" $job "*) continue ;;
    esac
    case "$develop_set" in
      *" $job "*) ;;
      *) errors+=("job $job : la release en dépend (${release_roots[$job]}) mais il n'est pas un check requis de develop (DEVELOP_REQUIRED_CHECKS)") ;;
    esac
  done
fi

# ---- règle 5 : chaque check requis de develop est attendu par les deux racines ---
# Un check sans job est la règle 2 : on ne double pas l'erreur. Une seule erreur
# par check, qui nomme les racines qui ne l'attendent pas (ordre : release-version
# puis deploy-prod).
for check in $develop_checks; do
  [ -n "${is_job[$check]:-}" ] || continue
  missing_roots=""
  for root in "$VERSION_JOB" "$PROD_JOB"; do
    [ -n "${root_ancestor[$root $check]:-}" ] || missing_roots="${missing_roots:+$missing_roots, }$root"
  done
  if [ -n "$missing_roots" ]; then
    errors+=("check requis de develop « $check » : absent des ancêtres (needs, directs ou transitifs) de $missing_roots ; la release partirait sans l'attendre")
  fi
done

if [ "${#errors[@]}" -gt 0 ]; then
  printf '%s\n' "${errors[@]}" | sort
  exit 1
fi
printf 'Jobs de la préprod et checks requis cohérents.\n'
