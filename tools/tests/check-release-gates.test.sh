#!/usr/bin/env bash
#
# check-release-gates.test.sh
# ---------------------------------------------------------------------------
# Test hors ligne de tools/check-release-gates.sh (issues #600, #789, #792) : des paires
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
  # EXPECT_SCRIPT : un autre script que le vrai (une copie altérée, cas « parcours interrompu »).
  "${EXPECT_SCRIPT:-$SCRIPT}" "$@" >"$TMP/out" 2>&1 || code=$?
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
# rule5 <check> <racines> : le message exact de la règle 5 (#792).
rule5() {
  printf 'check requis de develop « %s » : absent des ancêtres (needs, directs ou transitifs) de %s ; la release partirait sans l'"'"'attendre' "$1" "$2"
}

# 4.1 ancêtre direct de release-version
sed '/^  release-version:/,/^  build-images:/s|needs: \[tools-tests\]|needs: [tools-tests, qualite-extra]|' \
  "$TMP/q.yml" >"$TMP/q-version.yml"
must_differ "$TMP/q-version.yml" "$TMP/q.yml"
expect "job de qualité ancêtre de release-version, non requis : échec" 1 \
  "job qualite-extra : la release en dépend (release-version) $RULE4_TAIL" \
  "$TMP/q-version.yml" "$TMP/ok.sh"

# Le même job de qualité, ancêtre des DEUX racines (gabarit de 4.1 bis, 4.2 bis, 5.x).
sed '/^  deploy-prod:/,/^  finalize-release:/s|needs: \[tools-tests\]|needs: [tools-tests, qualite-extra]|' \
  "$TMP/q-version.yml" >"$TMP/q-both.yml"
must_differ "$TMP/q-both.yml" "$TMP/q-version.yml"

# 4.1 bis le même ancêtre, requis sur develop : rien à signaler pour la règle 4.
# Le gabarit est q-both.yml, non q-version.yml : depuis la règle 5 (#792), un check
# requis de develop que deploy-prod n'attend pas est lui-même une erreur (cas 5.1) ;
# le cas de passage de la règle 4 doit donc brancher le job sur les deux racines.
settings "$TMP/q-ok.sh" "smoke-test-preprod audit-preprod postgres-hba-preprod" "tools-tests qualite-extra"
expect "job de qualité ancêtre des deux racines, requis sur develop : succès" 0 "" \
  "$TMP/q-both.yml" "$TMP/q-ok.sh"

# 4.1 ter racines sans `needs` : aucun ancêtre, donc `release_roots` vide, que
# `set -u` refusait de développer avant bash 4.4 (sur un bash plus récent, ce cas
# ne peut pas être rouge sans la garde). Depuis la règle 5 (#792), le résultat
# n'est plus un succès : `tools-tests`, requis sur develop (ok.sh), n'est plus
# l'ancêtre d'aucune racine, d'où le code 1. Le texte exact de la règle 5 sert de
# preuve que le tableau vide n'a pas fait planter le script : un plantage ne
# l'imprimerait pas.
sed -e '/^  release-version:/,/^  build-images:/{/needs: \[tools-tests\]/d}' \
  -e '/^  deploy-prod:/,/^  finalize-release:/{/needs: \[tools-tests\]/d}' \
  "$TMP/ok.yml" >"$TMP/no-roots-needs.yml"
must_differ "$TMP/no-roots-needs.yml" "$TMP/ok.yml"
if [ "$(grep -c 'needs: \[tools-tests\]' "$TMP/no-roots-needs.yml")" -ne 0 ]; then
  fail "gabarit modifié : $TMP/no-roots-needs.yml" "un needs de racine reste"
fi
expect "racines sans needs : règle 5 pour tools-tests, sans plantage" 1 \
  "$(rule5 tools-tests 'release-version, deploy-prod')" "$TMP/no-roots-needs.yml" "$TMP/ok.sh"

# 4.2 ancêtre de deploy-prod seulement
sed '/^  deploy-prod:/,/^  finalize-release:/s|needs: \[tools-tests\]|needs: [tools-tests, qualite-extra]|' \
  "$TMP/q.yml" >"$TMP/q-prod.yml"
must_differ "$TMP/q-prod.yml" "$TMP/q.yml"
expect "job de qualité ancêtre de deploy-prod seulement, non requis : échec" 1 \
  "job qualite-extra : la release en dépend (deploy-prod) $RULE4_TAIL" \
  "$TMP/q-prod.yml" "$TMP/ok.sh"

# 4.2 bis ancêtre des deux racines : une seule erreur, qui nomme les deux
# (q-both.yml est défini plus haut, avant 4.1 bis)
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

# --- Règle 5 : chaque check requis de develop est attendu par les deux racines --
# (#792) Inverse de la règle 4 : un job requis sur develop que la release n'attend
# pas partirait sans lui. q-ok.sh : develop = tools-tests qualite-extra.

# no_rule4 <label> : la dernière sortie ne porte aucune erreur de la règle 4. En
# 5.1 et 5.2, le job est requis sur develop : la règle 4 doit se taire, quelle que
# soit la racine qui l'attend (ce que vérifiait l'ancien 4.1 bis sur q-version.yml).
no_rule4() {
  if grep -qF -- "$RULE4_TAIL" "$TMP/out"; then
    fail "$1" "$(cat "$TMP/out")"
  else
    pass "$1"
  fi
}

# 5.1 requis sur develop, ancêtre de release-version seulement : manque deploy-prod
expect "check requis ancêtre de release-version seulement : échec" 1 \
  "$(rule5 qualite-extra deploy-prod)" "$TMP/q-version.yml" "$TMP/q-ok.sh"
no_rule4 "5.1 : requis sur develop, la règle 4 se tait"

# 5.2 ancêtre de deploy-prod seulement : manque release-version
expect "check requis ancêtre de deploy-prod seulement : échec" 1 \
  "$(rule5 qualite-extra release-version)" "$TMP/q-prod.yml" "$TMP/q-ok.sh"
no_rule4 "5.2 : requis sur develop, la règle 4 se tait"

# 5.3 job requis branché nulle part : les deux racines manquent, une seule erreur
expect "check requis ancêtre d'aucune racine : échec, racines nommées" 1 \
  "$(rule5 qualite-extra 'release-version, deploy-prod')" "$TMP/q.yml" "$TMP/q-ok.sh"
if [ "$(grep -c 'check requis de develop « qualite-extra »' "$TMP/out")" -ne 1 ]; then
  fail "règle 5 : une erreur par check, pas une par racine" "$(cat "$TMP/out")"
else
  pass "règle 5 : une erreur par check, pas une par racine"
fi

# 5.4 ancêtre transitif des deux racines, par un job de qualité commun
sed '/^  tools-tests:/,/^  release-version:/s|^    runs-on: ubuntu-latest$|&\n    needs: [qualite-extra]|' \
  "$TMP/q.yml" >"$TMP/q-transitive.yml"
must_differ "$TMP/q-transitive.yml" "$TMP/q.yml"
expect "check requis ancêtre transitif des deux racines : succès" 0 "" \
  "$TMP/q-transitive.yml" "$TMP/q-ok.sh"

# 5.5 un check requis sans job : la règle 2 le signale, la règle 5 l'ignore
expect "check requis sans job : règle 2 seule" 1 \
  "check requis de develop « lint » : aucun job de ce nom" \
  "$TMP/ok.yml" "$TMP/renamed-dev.sh"
if grep -q "absent des ancêtres" "$TMP/out"; then
  fail "règle 5 : un check sans job n'est pas doublé" "$(cat "$TMP/out")"
else
  pass "règle 5 : un check sans job n'est pas doublé"
fi

# --- Un parcours des ancêtres qui échoue garde le code de son échec (#792) -----
# Une copie du script dont `ancestors_of` échoue pour une racine donnée, avec un
# code que ni 1 (les écarts) ni 2 (usage, lecture) ne peut confondre : le script
# doit sortir avec CE code, jamais un code générique, et le message le nomme.
# Le `set -u` fatal d'un vrai parcours sort en 1 (mesuré, bash 5.2) : limite
# acceptée, dite dans l'en-tête du script.
sed '/^ancestors_of() {$/a\  [ "$1" != deploy-prod ] || return 7' "$SCRIPT" >"$TMP/fail-prod.sh"
must_differ "$TMP/fail-prod.sh" "$SCRIPT"
chmod +x "$TMP/fail-prod.sh"
EXPECT_SCRIPT="$TMP/fail-prod.sh" expect "parcours de deploy-prod interrompu : code 7 conservé" 7 \
  "Parcours des ancêtres de deploy-prod interrompu : lecture impossible (code 7, celui de l'échec)." \
  "$TMP/ok.yml" "$TMP/ok.sh"

sed '/^ancestors_of() {$/a\  [ "$1" != rollback-preprod ] || return 9' "$SCRIPT" >"$TMP/fail-rollback.sh"
must_differ "$TMP/fail-rollback.sh" "$SCRIPT"
chmod +x "$TMP/fail-rollback.sh"
EXPECT_SCRIPT="$TMP/fail-rollback.sh" expect "parcours de rollback-preprod interrompu : code 9 conservé" 9 \
  "Parcours des ancêtres de rollback-preprod interrompu : lecture impossible (code 9, celui de l'échec)." \
  "$TMP/ok.yml" "$TMP/ok.sh"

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

# 5.6 critère de fin de #792 : le pipeline.yml RÉEL, dont on retire lsp-check-backend
# des seuls `needs` de deploy-prod (état d'avant #792), contre le script de réglages
# RÉEL, qui l'exige sur develop. La release partirait sans ce check.
sed '/^  deploy-prod:/,/^    if:/s/ lsp-check-backend,//' \
  "$ROOT/.github/workflows/pipeline.yml" >"$TMP/real-prod-sans-lsp.yml"
must_differ "$TMP/real-prod-sans-lsp.yml" "$ROOT/.github/workflows/pipeline.yml"
expect "pipeline réel, deploy-prod sans lsp-check-backend : échec, règle 5" 1 \
  "$(rule5 lsp-check-backend deploy-prod)" \
  "$TMP/real-prod-sans-lsp.yml" "$ROOT/tools/github-settings.sh"

if [ "$failures" -gt 0 ]; then
  printf '\n%d échec(s)\n' "$failures"
  exit 1
fi
printf '\nTous les cas passent.\n'
