#!/usr/bin/env bash
#
# check-release-gates.test.sh
# ---------------------------------------------------------------------------
# Test hors ligne de tools/check-release-gates.sh (issue #600) : des paires
# pipeline.yml / github-settings.sh construites en dur dans un répertoire
# jetable, puis les fichiers réels du dépôt, qui doivent passer.
#
# Usage :  tools/tests/check-release-gates.test.sh
# ---------------------------------------------------------------------------
set -euo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/check-release-gates.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

failures=0
pass()  { printf '  ok   %s\n' "$1"; }
fail()  { printf '  FAIL %s\n       %s\n' "$1" "$2"; failures=$((failures + 1)); }

# expect <label> <code attendu> <motif attendu dans la sortie, ou ''> [<pipeline> <settings>]
expect() {
  local label="$1" want_code="$2" want_text="$3"
  shift 3
  local code=0
  "$SCRIPT" "$@" >"$TMP/out" 2>&1 || code=$?
  if [ "$code" -ne "$want_code" ]; then
    fail "$label" "code $code au lieu de $want_code : $(cat "$TMP/out")"
  elif [ -n "$want_text" ] && ! grep -qF -- "$want_text" "$TMP/out"; then
    fail "$label" "« $want_text » absent de : $(cat "$TMP/out")"
  else
    pass "$label"
  fi
}

# settings <fichier> <checks de main> [<checks de develop>]
settings() {
  printf '#!/usr/bin/env bash\nMAIN_REQUIRED_CHECKS=(%s)\nDEVELOP_REQUIRED_CHECKS=(%s)\n' \
    "$2" "${3:-tools-tests}" >"$1"
}

echo "check-release-gates.sh"

# --- Cas nominal : la sonde dans son propre job, hors des needs du rollback --
cat >"$TMP/ok.yml" <<'YAML'
name: Pipeline
on:
  push:
jobs:
  tools-tests:
    runs-on: ubuntu-latest
    steps:
      - run: tools/tests/run.sh
  release-version:
    needs: [tools-tests]
    steps:
      - run: echo version
  build-images:
    needs: [release-version]
    steps:
      - run: echo build
  deploy-preprod:
    needs: [release-version, build-images]
    steps:
      - run: echo deploy
  smoke-test-preprod:
    needs: [deploy-preprod]
    steps:
      # La sonde postgres-hba-probe-job.yaml n'est plus ici (#600).
      - run: echo smoke
  audit-preprod:
    needs: deploy-preprod
    steps:
      - run: echo audit
  postgres-hba-preprod:
    needs:
      - deploy-preprod
    steps:
      - name: Sonde
        run: |
          tools/run-job.sh preprod k8s/base/postgres-hba-probe-job.yaml sans-objet 120
  rollback-preprod:
    needs: [deploy-preprod, smoke-test-preprod, audit-preprod]
    if: failure()
    steps:
      - run: echo undo
  deploy-prod:
    needs: [tools-tests]
    steps:
      - run: echo prod
  finalize-release:
    needs: [deploy-prod]
    steps:
      - run: echo finalize
  audit-prod:
    needs: [deploy-prod]
    steps:
      - run: echo audit prod
YAML
settings "$TMP/ok.sh" "smoke-test-preprod audit-preprod postgres-hba-preprod"
expect "sonde dans son job, tout requis : succès" 0 "" "$TMP/ok.yml" "$TMP/ok.sh"

# --- La sonde dans un job dont l'échec déclenche le rollback (état d'avant #600)
sed -e '/^  postgres-hba-preprod:/,/^  rollback-preprod:/{/^  rollback-preprod:/!d}' \
    -e 's|^      - run: echo smoke$|      - run: tools/run-job.sh preprod k8s/base/postgres-hba-probe-job.yaml sans-objet 120|' \
    "$TMP/ok.yml" >"$TMP/in-smoke.yml"
settings "$TMP/in-smoke.sh" "smoke-test-preprod audit-preprod"
expect "sonde dans smoke-test-preprod : échec" 1 \
  "job smoke-test-preprod lance k8s/base/postgres-hba-probe-job.yaml et précède rollback-preprod" \
  "$TMP/in-smoke.yml" "$TMP/in-smoke.sh"

# --- Le job de la sonde ajouté directement aux needs du rollback --------------
sed 's|needs: \[deploy-preprod, smoke-test-preprod, audit-preprod\]|needs: [deploy-preprod, smoke-test-preprod, audit-preprod, postgres-hba-preprod]|' \
  "$TMP/ok.yml" >"$TMP/direct.yml"
expect "job de la sonde dans les needs du rollback : échec" 1 \
  "job postgres-hba-preprod lance k8s/base/postgres-hba-probe-job.yaml et précède rollback-preprod" \
  "$TMP/direct.yml" "$TMP/ok.sh"

# --- … ou seulement par transitivité (un job requis qui attend la sonde) ------
sed 's|^    needs: \[deploy-preprod\]$|    needs: [deploy-preprod, postgres-hba-preprod]|' \
  "$TMP/ok.yml" >"$TMP/transitive.yml"
expect "sonde ancêtre indirect du rollback : échec" 1 \
  "job postgres-hba-preprod lance k8s/base/postgres-hba-probe-job.yaml et précède rollback-preprod" \
  "$TMP/transitive.yml" "$TMP/ok.sh"

# --- La sonde lancée par aucun job (un commentaire ne compte pas) -------------
sed 's|tools/run-job.sh preprod k8s/base/postgres-hba-probe-job.yaml sans-objet 120|echo plus de sonde|' \
  "$TMP/ok.yml" >"$TMP/none.yml"
expect "sonde lancée par aucun job : échec" 1 \
  "k8s/base/postgres-hba-probe-job.yaml n'est lancé par aucun job" \
  "$TMP/none.yml" "$TMP/ok.sh"

# --- Un check requis qui n'est pas un job (renommage) --------------------------
settings "$TMP/renamed-main.sh" "smoke-test-preprod audit-preprod pg-hba-preprod postgres-hba-preprod"
expect "check requis de main sans job : échec" 1 \
  "check requis de main « pg-hba-preprod » : aucun job de ce nom" \
  "$TMP/ok.yml" "$TMP/renamed-main.sh"
settings "$TMP/renamed-dev.sh" "smoke-test-preprod audit-preprod postgres-hba-preprod" "tools-tests lint"
expect "check requis de develop sans job : échec" 1 \
  "check requis de develop « lint » : aucun job de ce nom" \
  "$TMP/ok.yml" "$TMP/renamed-dev.sh"

# --- Un job bloquant de la phase préprod qui n'est pas requis -----------------
settings "$TMP/missing.sh" "smoke-test-preprod audit-preprod"
expect "job après deploy-preprod non requis : échec" 1 \
  "job postgres-hba-preprod (après deploy-preprod) n'est pas un check requis de main" \
  "$TMP/ok.yml" "$TMP/missing.sh"
if grep -q "job rollback-preprod" "$TMP/out"; then
  fail "rollback-preprod n'a pas à être requis" "$(cat "$TMP/out")"
else
  pass "rollback-preprod n'a pas à être requis"
fi

# --- Erreurs de lecture : code 2, jamais un faux vert --------------------------
printf '#!/usr/bin/env bash\nDEVELOP_REQUIRED_CHECKS=(tools-tests)\n' >"$TMP/no-main.sh"
expect "MAIN_REQUIRED_CHECKS absent : code 2" 2 "MAIN_REQUIRED_CHECKS" "$TMP/ok.yml" "$TMP/no-main.sh"
settings "$TMP/empty-main.sh" ""
expect "MAIN_REQUIRED_CHECKS vide : code 2" 2 "MAIN_REQUIRED_CHECKS" "$TMP/ok.yml" "$TMP/empty-main.sh"
sed '/^  rollback-preprod:/,/^  deploy-prod:/{/^  deploy-prod:/!d}' "$TMP/ok.yml" >"$TMP/no-rollback.yml"
expect "job rollback-preprod absent : code 2" 2 "rollback-preprod" "$TMP/no-rollback.yml" "$TMP/ok.sh"
expect "fichier introuvable : code 2" 2 "Fichier introuvable" "$TMP/absent.yml" "$TMP/ok.sh"
expect "un seul argument : code 2" 2 "Usage" "$TMP/ok.yml"

# --- Règle 4 : un job de qualité dont dépend la release est requis sur develop --
# (#789) Un job de qualité de plus, sans needs, ajouté en fin de gabarit (les jobs
# en sont le dernier bloc) ; chaque cas le branche ensuite là où il le faut.
{ cat "$TMP/ok.yml"; printf '  qualite-extra:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo qualite\n'; } >"$TMP/q.yml"
# must_differ <fichier> <référence> : une substitution sed qui ne change rien
# ferait passer à tort les cas qui attendent un succès.
must_differ() {
  if cmp -s "$1" "$2"; then fail "gabarit modifié : $1" "la substitution sed n'a rien changé"; fi
}
RULE4_TAIL="mais il n'est pas un check requis de develop (DEVELOP_REQUIRED_CHECKS)"

# 4.1 ancêtre direct de release-version
sed '/^  release-version:/,/^  build-images:/s|needs: \[tools-tests\]|needs: [tools-tests, qualite-extra]|' \
  "$TMP/q.yml" >"$TMP/q-version.yml"
must_differ "$TMP/q-version.yml" "$TMP/q.yml"
expect "job de qualité ancêtre de release-version, non requis : échec" 1 \
  "job qualite-extra : la release en dépend (release-version) $RULE4_TAIL" \
  "$TMP/q-version.yml" "$TMP/ok.sh"

# 4.1 bis le même ancêtre, requis sur develop : rien à signaler
settings "$TMP/q-ok.sh" "smoke-test-preprod audit-preprod postgres-hba-preprod" "tools-tests qualite-extra"
expect "job de qualité ancêtre de release-version, requis sur develop : succès" 0 "" \
  "$TMP/q-version.yml" "$TMP/q-ok.sh"

# 4.1 ter racines sans `needs` : aucun ancêtre, rien à juger (et un tableau
# vide que `set -u` refusait de développer avant bash 4.4 ; sur un bash plus
# récent, ce cas ne peut pas être rouge sans la garde)
sed -e '/^  release-version:/,/^  build-images:/{/needs: \[tools-tests\]/d}' \
  -e '/^  deploy-prod:/,/^  finalize-release:/{/needs: \[tools-tests\]/d}' \
  "$TMP/ok.yml" >"$TMP/no-roots-needs.yml"
must_differ "$TMP/no-roots-needs.yml" "$TMP/ok.yml"
if [ "$(grep -c 'needs: \[tools-tests\]' "$TMP/no-roots-needs.yml")" -ne 0 ]; then
  fail "gabarit modifié : $TMP/no-roots-needs.yml" "un needs de racine reste"
fi
expect "racines sans needs : succès" 0 "" "$TMP/no-roots-needs.yml" "$TMP/ok.sh"

# 4.2 ancêtre de deploy-prod seulement
sed '/^  deploy-prod:/,/^  finalize-release:/s|needs: \[tools-tests\]|needs: [tools-tests, qualite-extra]|' \
  "$TMP/q.yml" >"$TMP/q-prod.yml"
must_differ "$TMP/q-prod.yml" "$TMP/q.yml"
expect "job de qualité ancêtre de deploy-prod seulement, non requis : échec" 1 \
  "job qualite-extra : la release en dépend (deploy-prod) $RULE4_TAIL" \
  "$TMP/q-prod.yml" "$TMP/ok.sh"

# 4.2 bis ancêtre des deux racines : une seule erreur, qui nomme les deux
sed '/^  deploy-prod:/,/^  finalize-release:/s|needs: \[tools-tests\]|needs: [tools-tests, qualite-extra]|' \
  "$TMP/q-version.yml" >"$TMP/q-both.yml"
must_differ "$TMP/q-both.yml" "$TMP/q-version.yml"
expect "job de qualité ancêtre des deux racines : échec, racines nommées" 1 \
  "job qualite-extra : la release en dépend (release-version, deploy-prod) $RULE4_TAIL" \
  "$TMP/q-both.yml" "$TMP/ok.sh"
if [ "$(grep -c 'job qualite-extra' "$TMP/out")" -ne 1 ]; then
  fail "une erreur par job, pas une par racine" "$(cat "$TMP/out")"
else
  pass "une erreur par job, pas une par racine"
fi

# 4.3 ancêtre transitif à travers un job exclu : qualité -> build-images -> deploy-prod
sed -e '/^  build-images:/,/^  deploy-preprod:/s|needs: \[release-version\]|needs: [release-version, qualite-extra]|' \
    -e '/^  deploy-prod:/,/^  finalize-release:/s|needs: \[tools-tests\]|needs: [tools-tests, build-images]|' \
  "$TMP/q.yml" >"$TMP/q-through.yml"
must_differ "$TMP/q-through.yml" "$TMP/q.yml"
expect "job de qualité derrière un job exclu (build-images) : jugé, échec" 1 \
  "job qualite-extra : la release en dépend (deploy-prod) $RULE4_TAIL" \
  "$TMP/q-through.yml" "$TMP/ok.sh"

# 4.4 un job exclu devenu ancêtre n'est pas signalé (deploy-prod attend build-images)
sed '/^  deploy-prod:/,/^  finalize-release:/s|needs: \[tools-tests\]|needs: [tools-tests, build-images]|' \
  "$TMP/ok.yml" >"$TMP/excluded-ancestor.yml"
must_differ "$TMP/excluded-ancestor.yml" "$TMP/ok.yml"
expect "job exclu devenu ancêtre : pas une erreur" 0 "" "$TMP/excluded-ancestor.yml" "$TMP/ok.sh"

# 4.5 un nom exclu qui n'est plus un job : la liste périmée ne reste pas muette
sed '/^  finalize-release:/,/^  audit-prod:/{/^  audit-prod:/!d}' "$TMP/ok.yml" >"$TMP/stale-excluded.yml"
must_differ "$TMP/stale-excluded.yml" "$TMP/ok.yml"
expect "nom exclu qui n'est plus un job : échec" 1 \
  "nom exclu « finalize-release » : aucun job de ce nom" \
  "$TMP/stale-excluded.yml" "$TMP/ok.sh"

# 4.6 racines absentes : lecture impossible, code 2, jamais un faux vert
sed '/^  release-version:/,/^  build-images:/{/^  build-images:/!d}' "$TMP/ok.yml" >"$TMP/no-version.yml"
must_differ "$TMP/no-version.yml" "$TMP/ok.yml"
expect "job release-version absent : code 2" 2 "Job release-version introuvable" \
  "$TMP/no-version.yml" "$TMP/ok.sh"
sed '/^  deploy-prod:/,/^  finalize-release:/{/^  finalize-release:/!d}' "$TMP/ok.yml" >"$TMP/no-prod.yml"
must_differ "$TMP/no-prod.yml" "$TMP/ok.yml"
expect "job deploy-prod absent : code 2" 2 "Job deploy-prod introuvable" \
  "$TMP/no-prod.yml" "$TMP/ok.sh"

# --- Les fichiers réels du dépôt ----------------------------------------------
ROOT="$(cd "$(dirname "$SCRIPT")/.." && pwd)"
expect "pipeline et rulesets du dépôt cohérents" 0 ""

# 4.7 critère de fin de #789 : le script de réglages RÉEL, copié, sans tools-audit-test
# dans DEVELOP_REQUIRED_CHECKS, contre le pipeline.yml RÉEL.
sed '/^DEVELOP_REQUIRED_CHECKS=(/s/ tools-audit-test//' "$ROOT/tools/github-settings.sh" >"$TMP/real-no-audit.sh"
must_differ "$TMP/real-no-audit.sh" "$ROOT/tools/github-settings.sh"
expect "réglages réels sans tools-audit-test dans develop : échec, job nommé" 1 \
  "job tools-audit-test : la release en dépend" \
  "$ROOT/.github/workflows/pipeline.yml" "$TMP/real-no-audit.sh"

if [ "$failures" -gt 0 ]; then
  printf '\n%d échec(s)\n' "$failures"
  exit 1
fi
printf '\nTous les cas passent.\n'
