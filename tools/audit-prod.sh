#!/usr/bin/env bash
#
# audit-prod.sh
# ---------------------------------------------------------------------------
# Audit "boîte noire" rapide d'un site en prod, à lancer depuis ta machine
# (ou en CI). Ne fait QUE des requêtes en lecture (GET / HEAD) : aucun test
# intrusif, aucune injection, aucun bruteforce. À n'utiliser que sur TES
# domaines.
#
# Usage :  ./tools/audit-prod.sh cp-ghostotof.com
# Env :    la variable de la Basic Auth de préprod, optionnelle : voir tools/lib/smoke-http.sh (son nom, les
#          valeurs refusées, la sortie 2). Jamais via `-u` : les arguments d'un processus se lisent dans `ps` ;
#          le couple passe par un fichier de configuration curl en 600.
# ---------------------------------------------------------------------------

set -uo pipefail   # -u : variable non définie = erreur / -o pipefail : remonte l'erreur d'un pipe
                   # (pas de -e : on veut continuer même si un test échoue)

FAILURES=0   # compteur global, à déclarer en haut du script
# Vrai (1) quand l'audit porte la Basic Auth (préprod) : posé plus bas, après smoke_use_auth_config. Ce que dit l'indice du 401
# d'une sonde (section 3) lit ce drapeau, jamais SMOKE_AUTH_CONFIG, qu'une valeur héritée de l'environnement peut poser sans
# que l'audit porte quoi que ce soit (CR14-3).
audit_carries_basic_auth=0
DOMAIN="${1-cp-ghostotof.com}"   # `-` et non `:-` : un argument vide est refusé plus bas, pas remplacé par le défaut
# Le nom d'hôte DNS est insensible à la casse et le point final désigne le même hôte : normalisé (minuscules, points finaux
# retirés) AVANT le `case` de la portée de la préprod et avant toute URL, `Preprod.…` ou `preprod.….` ne contournent pas la branche
# `preprod.*`. (`${x,,}` : bash 4, déjà requis par `[[ -v … ]]` plus bas.)
DOMAIN="${DOMAIN,,}"
while [[ "$DOMAIN" == *. ]]; do DOMAIN="${DOMAIN%.}"; done
# Après normalisation, `.`, `..` ou un argument vide donneraient `BASE=https://` : l'audit sonderait une URL invalide. Un nom d'hôte est fait
# de segments (lettres, chiffres, `-` sauf en bord) séparés par des points, avec au moins un point et aucun segment vide.
if [[ ! "$DOMAIN" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]; then
  printf 'Domaine « %s » refusé : ce n'"'"'est pas un nom d'"'"'hôte (segments de lettres, chiffres et -, séparés par des points, au moins un point).\n' "$DOMAIN" >&2
  exit 2
fi
BASE="https://${DOMAIN}"

# Chaque appel de curl commence par `-q` (R169, Q6) : curl ne lit alors aucun `.curlrc` (sous `CURL_HOME`, `XDG_CONFIG_HOME` ou
# `HOME`), qui pourrait porter `location-trusted` et faire suivre l'identifiant par une redirection. Il ne vaut qu'en premier
# argument (curl 8.5.0, mesuré) ; tools/tests/audit-prod.test.sh le lit sur chaque appel et sur le source, sondes anonymes comprises.
#
# Timeout court sur chaque requête : un domaine qui ne répond pas ne doit pas
# faire tourner le job en boucle jusqu'au timeout du runner CI.
CURL_OPTS=(--connect-timeout 5 --max-time 15)

# Les mêmes options, sans jamais la Basic Auth ci-dessous : pour les seuls appels
# qui doivent partir SANS elle, même en préprod. Les lecteurs : les sondes de
# redirection (section 3, qui en dit la raison), les métadonnées OAuth (section 6ter,
# qu'un client MCP lit sans savoir répondre à une Basic Auth) et les sondes de la portée de la Basic Auth et des chemins
# machine (sections 6quater et 6quinquies : elles prouvent justement ce que la Basic Auth ne couvre pas ; un identifiant
# partirait en clair sur leurs URL `http://`).
CURL_OPTS_ANONYMOUS=("${CURL_OPTS[@]}")

# Préprod exige une Basic Auth (point de sécurité 2026-09-12) : sans elle,
# chaque requête de cet audit recevrait 401 au lieu du vrai contenu, et les
# sections 6/7 ci-dessous interpréteraient ce 401 comme des chemins
# sensibles exposés — des dizaines de faux échecs bloquants. La variable de la Basic Auth
# (« utilisateur:mot_de_passe », décrite dans tools/lib/smoke-http.sh) est optionnelle :
# absente contre la vraie prod (non protégée), fournie par le job audit-preprod du pipeline
# via le secret GitHub PREPROD_BASIC_AUTH.
#
# Jamais via `-u` : les arguments d'un processus sont lisibles dans `ps` par
# tout utilisateur de la machine pendant la requête (revue de sécurité du
# 2026-09-13, #78 pt 6). Le couple passe par un fichier de configuration curl
# (`-K`), créé en 600 dans un dossier privé que `smoke_cleanup` retire à la sortie ;
# seul son chemin apparaît dans les arguments. Les guillemets et antislashs sont
# échappés au format attendu par curl, donc n'importe quel mot de passe convient.
# Le fichier et son échappement sont dans tools/lib/smoke-http.sh, partagée avec les
# scripts de fumée.
#
# Trois cas, jugés sur le nom, jamais sur la valeur : `[[ -v … ]]` ne la développe pas,
# et développée ici, hors de tout `set +x`, un `bash -x` l'imprimerait (C8-1).
#   - non définie : l'audit de la vraie prod (non protégée). Il ne source pas la
#     bibliothèque et n'envoie aucune Basic Auth ;
#   - définie et vide : le secret de préprod manquant. `smoke_use_auth_config` sort 2
#     avant toute requête, faute de quoi chaque 401 de la préprod se lirait comme des
#     chemins exposés ;
#   - définie et pleine : le fichier `-K` est écrit une fois, ici, avant tout appel.
#     Un retour à la ligne (ou un CR) dans la valeur, l'absence de « : », un utilisateur
#     ou un mot de passe vide ou fait de blancs sont refusés par `smoke_use_auth_config` avant tout dossier
#     (sortie 2, celle d'un défaut d'environnement, comme une bibliothèque absente).
# Le `-K` va dans `CURL_OPTS` : l'audit n'appelle jamais `smoke_fetch`, ne réécrit pas
# le fichier, donc aucun `-K` n'y est périmé. `--proto =https` et `--proto-redir =https` l'accompagnent : un appel
# authentifié n'envoie sa première requête qu'à une URL en https (une URL sans schéma, que curl devine en
# `http://`, est refusée par curl lui-même) et ne suit une redirection (`-L`) que vers https, jamais vers http://
# ni un autre schéma, où l'identifiant partirait en clair ; sans `-K`, les trois options n'ont pas lieu d'être
# (les sondes de la section 3 visent des URL en `http://` exprès). `--noproxy '*'` les suit : un proxy d'environnement exporté
# après `smoke_use_auth_config` (la bibliothèque n'en retire qu'une fois) ne reçoit pas l'identifiant (R183, C15-4).
# Le `trap` précède la création du dossier : un arrêt entre `mktemp -d` et l'affectation que lit le `trap` peut laisser un dossier
# privé **vide**, jamais la valeur, qui n'est écrite qu'une fois le chemin connu du
# `trap` (#748, C7-8).
if [[ -v AUDIT_BASIC_AUTH ]]; then
  # Sortie 2 si la bibliothèque manque ou ne se lit pas (sans -e, un source en échec continuerait) ; stderr de bash visible.
  # Le dossier se calcule sans `dirname` (la variable est encore exportée ici, un fils la recevrait) : `cd` et `pwd` sont des
  # commandes internes de bash. `CDPATH=''` et `--` : ni un CDPATH hérité ni un dossier qui commence par `-` ne changent le
  # dossier trouvé ; un script à la racine (`_audit_dir` vide) vaut `/` (C14-11).
  _audit_dir="${BASH_SOURCE[0]}"
  case "$_audit_dir" in */*) _audit_dir="${_audit_dir%/*}" ;; *) _audit_dir=. ;; esac
  [ -n "$_audit_dir" ] || _audit_dir=/
  # shellcheck source=tools/lib/smoke-http.sh
  source "$(CDPATH='' cd -- "$_audit_dir" && pwd)/lib/smoke-http.sh" || {
    echo "bibliothèque introuvable ou invalide : tools/lib/smoke-http.sh" >&2
    exit 2
  }
  trap 'smoke_cleanup' EXIT
  smoke_use_auth_config AUDIT_BASIC_AUTH || exit 2
  CURL_OPTS+=(-K "$SMOKE_AUTH_CONFIG" --proto "=https" --proto-redir "=https" --noproxy '*')
  audit_carries_basic_auth=1
fi
DIG_TIMEOUT=(+time=3 +tries=1)

# Petit helper d'affichage pour séparer visuellement les sections
section() { printf '\n\033[1;36m=== %s ===\033[0m\n' "$1"; }
# printable <valeur> : la valeur à imprimer, chaque octet hors de l'ASCII imprimable remplacé par `?`. Une valeur reçue du
# réseau (cible d'une redirection, défi WWW-Authenticate, Content-Type) peut porter une séquence d'échappement qui réécrirait
# le terminal de l'opérateur, jusqu'à masquer un ECHEC ; le `?` montre qu'un octet a été retiré, sans l'exécuter. Les C1 encodés
# en UTF-8 (U+0080 à U+009F) tombent avec le reste, et avec eux tout caractère hors de l'ASCII : une lettre accentuée s'imprime en
# autant de `?` que d'octets (« é » donne `??`), la lisibilité cède à la sûreté. Seul l'affichage est nettoyé : les comparaisons
# jugent la valeur brute.
printable() { printf '%s' "$1" | LC_ALL=C tr -c '\040-\176' '?'; }
# printable_lines : printable pour un texte de plusieurs lignes lu sur l'entrée standard (un dump d'en-têtes, le texte d'une page) :
# les sauts de ligne gardés, les retours chariot retirés (la fin de ligne HTTP, ou un retour en début de ligne qui ferait réécrire ce
# qui précède), tout autre octet hors de l'ASCII imprimable remplacé par `?`.
printable_lines() { LC_ALL=C tr -d '\r' | LC_ALL=C tr -c '\040-\176\n' '?'; }

# ---------------------------------------------------------------------------
# 1. DNS : où pointe réellement le domaine ?
#    Utile pour vérifier que l'apex et le www pointent bien où tu crois
#    (LoadBalancer Scaleway, ingress k8s, etc.)
# ---------------------------------------------------------------------------
section "DNS"
dig "${DIG_TIMEOUT[@]}" +short "$DOMAIN" A
dig "${DIG_TIMEOUT[@]}" +short "$DOMAIN" AAAA          # IPv6 : absent = pas grave, mais bon à savoir
dig "${DIG_TIMEOUT[@]}" +short "www.${DOMAIN}" CNAME A
dig "${DIG_TIMEOUT[@]}" +short "$DOMAIN" CAA           # CAA : restreint quelles AC peuvent émettre un cert
dig "${DIG_TIMEOUT[@]}" +short "$DOMAIN" TXT | head -5 # SPF / vérifications diverses

# ---------------------------------------------------------------------------
# 2. En-têtes HTTP : le cœur de l'audit.
#    -s silencieux, -S affiche les erreurs, -D - dump les headers sur stdout,
#    -o /dev/null jette le body, -L suit les redirections.
# ---------------------------------------------------------------------------
section "En-têtes HTTP (avec redirections)"
HEADERS_RAW="$(curl -q -sS "${CURL_OPTS[@]}" -D - -o /dev/null -L "$BASE")"
printable_lines <<< "$HEADERS_RAW"

# ---------------------------------------------------------------------------
# 3. Redirections : HTTP -> HTTPS et www -> apex (ou l'inverse).
#    Un site qui répond en 200 sur http:// sans redirect = point à corriger.
# ---------------------------------------------------------------------------
section "Redirections"
# Ces sondes partent sans Basic Auth (CURL_OPTS_ANONYMOUS) : curl envoie
# `Authorization: Basic` dès la première requête, quel que soit le schéma, donc
# l'identifiant de la préprod partirait en clair sur http://. Une redirection
# se juge sans authentification (#750). Conséquence : contre la préprod (l'audit porte la
# Basic Auth), l'hôte répond 401 à la sonde, ce que la ligne dit au lieu de passer pour une
# redirection cassée ; contre la vraie prod, un 401 s'imprime seul, sans l'indice.
for url in "http://${DOMAIN}" "http://www.${DOMAIN}" "https://www.${DOMAIN}"; do
  # Un seul appel par sonde : le code de la 1re réponse (%{http_code}) et la cible de son
  # Location (%{redirect_url}) viennent de la même réponse, jamais de deux requêtes
  # qui pourraient différer. La réponse est assignée, puis lue en deux champs.
  probe="$(curl -q -sS "${CURL_OPTS_ANONYMOUS[@]}" -o /dev/null -w '%{http_code} %{redirect_url}' "$url")"
  read -r code target <<< "$probe"
  hint=""
  # `audit_carries_basic_auth` vaut 1 seulement si l'audit porte la Basic Auth (préprod) : l'indice du 401 en dépend.
  if [ "$code" = "401" ] && [ "$audit_carries_basic_auth" -eq 1 ]; then
    hint=" (l'hôte demande la Basic Auth : la sonde part sans elle, #750)"
  fi
  printf '%-32s -> %s %s%s\n' "$url" "$code" "$(printable "${target:-}")" "$hint"
done

# ---------------------------------------------------------------------------
# 4. En-têtes de sécurité : on liste ce qui est PRÉSENT, puis ce qui MANQUE.
#
#    Sur PLUSIEURS réponses, pas seulement la page d'accueil. C'est le constat
#    A16 (audit du 2026-09-16) : en nginx, un bloc `location` qui déclare son
#    propre add_header n'hérite plus d'AUCUN add_header du bloc server. Les
#    locations qui posent un Cache-Control (/assets/, /config.js) ou un
#    Content-Type (/healthz) sortaient donc sans CSP ni HSTS, pendant que `/`
#    les portait — un audit mené sur la seule page d'accueil ne pouvait pas le
#    voir, et c'est exactement ce que cette section corrige.
# ---------------------------------------------------------------------------

# Sortie 2 si la bibliothèque manque ou ne se lit pas (sans -e, un source en échec continuerait) ; stderr de bash visible.
# shellcheck source=tools/lib/security-headers.sh
source "$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/security-headers.sh" || {
  echo "bibliothèque introuvable ou invalide : tools/lib/security-headers.sh" >&2
  exit 2
}
# Sortie 2 si la bibliothèque manque ou ne se lit pas (sans -e, un source en échec continuerait) ; stderr de bash visible.
# Section 5 ci-dessous : sans la sortie, la fonction manquerait, FAILURES ne
# compterait rien, et l'audit lancé hors du dépôt (sans tools/lib/) passerait au
# vert sans avoir rien vérifié.
# shellcheck source=tools/lib/tls-certificate.sh
source "$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/tls-certificate.sh" || {
  echo "bibliothèque introuvable ou invalide : tools/lib/tls-certificate.sh" >&2
  exit 2
}

# En-têtes d'une URL, suivis d'une pseudo-ligne portant le code HTTP final.
# Le préfixe `x-audit-` ne peut entrer en collision avec aucun en-tête
# vérifié : les tests ci-dessous ancrent leurs grep sur `^<nom>:`.
fetch_headers() {
  curl -q -sS "${CURL_OPTS[@]}" -D - -o /dev/null -L -w 'x-audit-http-code: %{http_code}\n' "$1"
}

section "En-têtes de sécurité"
HEADERS="$(tr 'A-Z' 'a-z' <<< "$HEADERS_RAW")"
check_security_headers "/  (document SPA)" "$HEADERS_RAW"

# config.js : régénéré au démarrage du conteneur (docker/node/docker-entrypoint.sh),
# servi no-store. C'est ce Cache-Control qui coupait l'héritage des en-têtes.
check_security_headers "/config.js" "$(fetch_headers "${BASE}/config.js")"

# Sonde de vivacité : servie par un `return 200` qui pose son propre
# Content-Type — même cause, même effet.
check_security_headers "/healthz" "$(fetch_headers "${BASE}/healthz")"

# Un asset RÉEL, découvert dans la page d'accueil. Jamais un nom en dur : Vite
# place un hash de contenu dans chaque nom de fichier, un chemin figé ici
# cesserait de correspondre à quoi que ce soit dès le déploiement suivant et
# vérifierait alors les en-têtes d'un 404 en croyant vérifier ceux d'un asset.
ASSET_PATH="$(grep -oE '/assets/[A-Za-z0-9._/-]+\.(js|css)' <<< "$(curl -q -sS "${CURL_OPTS[@]}" -L "$BASE")" | head -1)"
if [ -n "$ASSET_PATH" ]; then
  check_security_headers "$ASSET_PATH" "$(fetch_headers "${BASE}${ASSET_PATH}")"
else
  # Échec bloquant, et non un saut silencieux : ne pas avoir trouvé d'asset
  # n'est pas la même chose que ne pas en avoir cherché. Une page d'accueil
  # sans référence /assets/… signale de toute façon un déploiement cassé.
  printf '  \033[31mINTROUVABLE\033[0m  aucun /assets/… référencé par la page daccueil   <-- à vérifier !\n'
  FAILURES=$((FAILURES + 1))
fi

# En-têtes qui en disent trop sur la stack (à masquer côté nginx/Symfony)
section "Fuites d'information (server_tokens, X-Powered-By...)"
grep -E '^(server|x-powered-by|x-aspnet|x-generator|x-debug-token)' <<< "$HEADERS" | printable_lines || echo "  rien de bavard, bien"

# ---------------------------------------------------------------------------
# 5. Certificat TLS : échéance, nom couvert, chaîne de confiance.
#    Le jugement vit dans tools/lib/tls-certificate.sh, partagé avec le
#    contrôle quotidien (tools/check-tls-expiry.sh, issue #719).
#
#    Ici un seuil fixe de 14 jours, plus bas que celui du contrôle quotidien,
#    et c'est voulu : cet audit est le gate d'audit-preprod, check requis de
#    `main`. Un seuil plus haut bloquerait une release quand le renouvellement
#    est en échec, celle du hotfix qui le répare comprise ; l'alerte précoce
#    est le rôle du contrôle quotidien. 14 reste sous le point de
#    renouvellement de cert-manager pour 90, 64 et 45 jours de vie (30, 21,
#    15) : un certificat sain ne l'atteint jamais.
# ---------------------------------------------------------------------------
section "Certificat TLS"
CERT="$(fetch_tls_certificate "$DOMAIN" "${DOMAIN}:443")"
openssl x509 -noout -subject -issuer <<< "$CERT"
check_tls_certificate "$DOMAIN" 14 "$CERT"

# ---------------------------------------------------------------------------
# 6. Fichiers publics attendus : leur absence est surtout un sujet SEO.
# ---------------------------------------------------------------------------
section "Fichiers publics"
for path in /robots.txt /sitemap.xml /favicon.ico /humans.txt; do
  printf '%-16s %s\n' "$path" "$(curl -q -sS "${CURL_OPTS[@]}" -o /dev/null -w '%{http_code}' "${BASE}${path}")"
done

# ---------------------------------------------------------------------------
# 6bis. security.txt (RFC 9116) : le canal de signalement publié (constat A14).
#
#    Contrairement à la section 6, celle-ci est BLOQUANTE. Un security.txt
#    absent laisse un chercheur ouvrir une issue publique sur une faille
#    exploitable ; un security.txt périmé est pire, puisqu'il donne un canal
#    que son lecteur croit valide. La RFC borne d'ailleurs la validité par un
#    champ obligatoire, Expires : le vérifier activement ici est ce qui
#    transforme « il faudra penser à le renouveler » en un gate de pipeline.
#
#    Le fichier est servi par la location `^~ /.well-known/` du nginx frontend
#    (docker/node/nginx.conf), qui fait `try_files $uri =404` : un fichier
#    manquant donne un vrai 404, jamais le fallback SPA. On peut donc se fier
#    au code HTTP sans la ruse de comparaison de taille de la section 7.
# ---------------------------------------------------------------------------
section "security.txt (RFC 9116)"
SECURITY_TXT_URL="${BASE}/.well-known/security.txt"
SECURITY_TXT_RAW="$(tr 'A-Z' 'a-z' <<< "$(fetch_headers "$SECURITY_TXT_URL")")"
SECURITY_TXT_CODE="$(sed -n 's/^x-audit-http-code: //p' <<< "$SECURITY_TXT_RAW" | tr -d '\r' | tail -1)"
# `tail -1` : avec -L, le dump empile les en-têtes des redirections traversées
# (une 308 de l'ingress porte son propre Content-Type) — seule la dernière
# réponse compte, même raison que dans check_security_headers.
SECURITY_TXT_TYPE="$(sed -n 's/^content-type:[[:space:]]*//p' <<< "$SECURITY_TXT_RAW" | tr -d '\r' | tail -1)"

if [ "$SECURITY_TXT_CODE" = "200" ]; then
  printf '  \033[32mOK\033[0m      HTTP 200 sur /.well-known/security.txt\n'
else
  printf '  \033[31mECHEC\033[0m   HTTP %s sur /.well-known/security.txt   <-- attendu 200 !\n' "${SECURITY_TXT_CODE:-?}"
  FAILURES=$((FAILURES + 1))
fi

# La RFC impose text/plain. Un application/octet-stream (type par défaut quand
# nginx ne reconnaît pas l'extension) ferait télécharger le fichier au lieu de
# l'afficher, et plusieurs outils d'analyse le refusent alors purement et
# simplement. Le paramètre charset éventuel est ignoré par ce test.
case "$SECURITY_TXT_TYPE" in
  text/plain*)
    printf '  \033[32mOK\033[0m      Content-Type: %s\n' "$(printable "$SECURITY_TXT_TYPE")" ;;
  *)
    printf '  \033[31mECHEC\033[0m   Content-Type: %s   <-- text/plain attendu !\n' "$(printable "${SECURITY_TXT_TYPE:-absent}")"
    FAILURES=$((FAILURES + 1)) ;;
esac

SECURITY_TXT_BODY="$(curl -q -sS "${CURL_OPTS[@]}" -L "$SECURITY_TXT_URL")"

# Champs obligatoires de la RFC 9116. Les noms de champs y sont
# insensibles à la casse, d'où le grep -i, ancré en début de ligne pour ne pas
# compter une occurrence citée dans un commentaire.
if grep -qiE '^contact:[[:space:]]*[^[:space:]]' <<< "$SECURITY_TXT_BODY"; then
  printf '  \033[32mOK\033[0m      champ Contact présent\n'
else
  printf '  \033[31mECHEC\033[0m   champ Contact absent   <-- obligatoire (RFC 9116) !\n'
  FAILURES=$((FAILURES + 1))
fi

SECURITY_TXT_EXPIRES="$(grep -iE '^expires:' <<< "$SECURITY_TXT_BODY" | head -1 \
  | sed -e 's/^[Ee][Xx][Pp][Ii][Rr][Ee][Ss]:[[:space:]]*//' -e 's/[[:space:]]*$//' | tr -d '\r')"
if [ -z "$SECURITY_TXT_EXPIRES" ]; then
  printf '  \033[31mECHEC\033[0m   champ Expires absent   <-- obligatoire (RFC 9116) !\n'
  FAILURES=$((FAILURES + 1))
# date -d est GNU : le script tourne en CI (ubuntu-latest) et sur Linux du propriétaire.
# Sur macOS, -d veut dire autre chose ; gdate de GNU coreutils serait l'équivalent.
# Comportement accepté : hors périmètre (pas de détection d'OS ni de repli).
elif ! SECURITY_TXT_EXPIRES_TS="$(date -u -d "$SECURITY_TXT_EXPIRES" +%s 2>/dev/null)"; then
  # Une date que `date` ne sait pas lire n'est pas une date valide au sens de
  # la RFC (horodatage ISO 8601) : échec franc plutôt que saut silencieux.
  printf '  \033[31mECHEC\033[0m   Expires illisible : %s   <-- horodatage ISO 8601 attendu !\n' "$(printable "$SECURITY_TXT_EXPIRES")"
  FAILURES=$((FAILURES + 1))
elif [ "$SECURITY_TXT_EXPIRES_TS" -le "$(date -u +%s)" ]; then
  printf '  \033[31mECHEC\033[0m   Expires dépassé : %s   <-- fichier à renouveler !\n' "$(printable "$SECURITY_TXT_EXPIRES")"
  FAILURES=$((FAILURES + 1))
else
  printf '  \033[32mOK\033[0m      Expires: %s (encore %s jours)\n' "$(printable "$SECURITY_TXT_EXPIRES")" \
    "$(( (SECURITY_TXT_EXPIRES_TS - $(date -u +%s)) / 86400 ))"
fi

# ---------------------------------------------------------------------------
# 6ter. Métadonnées OAuth de la connexion MCP (#647) : BLOQUANT.
#
#    Le serveur MCP publie deux documents hors de /api, là où la norme les
#    place : la ressource protégée (RFC 9728) et le serveur d'autorisation
#    (RFC 8414). Servis par le backend, ils n'y arrivent que par l'Ingress
#    dédié (k8s/base/ingress-oauth-metadata.yaml) ; sans lui, le frontend
#    répond 404 et aucun client MCP ne trouve le serveur d'autorisation. Un
#    `issuer` ou une `resource` sur un autre hôte (APP_FRONTEND_BASE_URL ou
#    APP_PUBLIC_API_BASE_URL mal posée) ferait refuser les jetons par le
#    client, qui compare ces valeurs à l'octet près (RFC 8414 §3.3, RFC 9728
#    §3.3) : d'où l'égalité exacte avec `${BASE}/api/oauth` et
#    `${BASE}/api/mcp`, jamais un simple préfixe (une barre finale, un chemin
#    dérivé passeraient).
#
#    Lus SANS la Basic Auth de la préprod (CURL_OPTS_ANONYMOUS) : un client MCP
#    ne sait pas y répondre, et l'Ingress dédié n'en porte volontairement
#    aucune. Les lire avec elle masquerait précisément sa régression.
#    Sans -L : un document servi ailleurs après une redirection n'est pas
#    celui que le client attend à cette adresse.
#
#    Le JSON est lu par jq (préinstallé sur ubuntu-latest) : Symfony échappe
#    les barres (`https:\/\/…`), une lecture par grep comparerait n'importe
#    quoi. Absent, c'est un échec franc, jamais un saut.
#
#    Aucun document OpenID Connect n'est servi (le serveur n'émet pas de jeton
#    d'identité) : /.well-known/openid-configuration doit rester le 404 du
#    frontend. Celui-là passe par l'Ingress principal, donc avec la Basic
#    Auth en préprod (sans elle, ce serait un 401).
# ---------------------------------------------------------------------------
section "Métadonnées OAuth de la connexion MCP (RFC 9728, RFC 8414)"

# check_oauth_metadata <chemin> <champ> <valeur attendue> : 200,
# `application/json`, et le champ (`resource` ou `issuer`) vaut exactement la
# valeur attendue.
check_oauth_metadata() {
  local path="$1" field="$2" expected="$3" response meta body code content_type value jq_status
  # Code et type à la suite du corps, sur une dernière ligne à part. Comme dans `probe_headers_body`, la capture s'arrête à
  # 64 Kio et un octet (un corps sans fin remplirait la mémoire jusqu'au `--max-time`) et un octet nul brut devient `\001` :
  # `$(…)` le jetterait, et `{"resource":"…/api/mcp\0"}` se lirait comme la valeur exacte. Le `x` de garde empêche `$(…)` de
  # retirer des sauts de ligne finals, qui comptent dans la taille.
  response="$(curl -q -sS "${CURL_OPTS_ANONYMOUS[@]}" -w '\n%{http_code} %{content_type}' "${BASE}${path}" \
    | head -c 65537 | LC_ALL=C tr '\0' '\001'; printf x)"
  response="${response%x}"
  # Au-delà de 64 Kio, la réponse est refusée avant toute lecture, le code compris : la dernière ligne d'une réponse tronquée
  # viendrait du corps, pas de `-w`.
  if [ "$(printf '%s' "$response" | LC_ALL=C wc -c)" -gt 65536 ]; then
    printf '  \033[31mECHEC\033[0m   réponse de plus de 64 Kio sur %s   <-- à vérifier !\n' "$path"
    FAILURES=$((FAILURES + 1))
    return
  fi
  meta="${response##*$'\n'}"
  body="${response%$'\n'*}"
  read -r code content_type <<< "$meta"
  content_type="$(tr '[:upper:]' '[:lower:]' <<< "${content_type:-}")"

  if [ "$code" = "200" ]; then
    printf '  \033[32mOK\033[0m      HTTP 200 sur %s\n' "$path"
  else
    printf '  \033[31mECHEC\033[0m   HTTP %s sur %s   <-- attendu 200, sans Basic Auth !\n' "${code:-?}" "$path"
    FAILURES=$((FAILURES + 1))
    return
  fi

  # `application/json` seul ou suivi de paramètres : jamais un préfixe nu, qui
  # admettrait `application/json-patch+json`.
  case "$content_type" in
    application/json|application/json\;*)
      printf '  \033[32mOK\033[0m      Content-Type: %s\n' "$(printable "$content_type")" ;;
    *)
      printf '  \033[31mECHEC\033[0m   Content-Type: %s   <-- application/json attendu !\n' "$(printable "${content_type:-absent}")"
      FAILURES=$((FAILURES + 1)) ;;
  esac

  if ! command -v jq > /dev/null; then
    printf '  \033[31mECHEC\033[0m   jq absent : champ %s non vérifié   <-- installer jq !\n' "$field"
    FAILURES=$((FAILURES + 1))
    return
  fi
  # Un octet de contrôle brut est du JSON invalide (RFC 8259) : l'octet nul brut, devenu `\001`, est refusé ici, sans dépendre
  # de la version de jq (la 1.7 le refuse aussi).
  if [[ "$body" == *$'\001'* ]]; then
    printf '  \033[31mECHEC\033[0m   document %s illisible : octet de contrôle brut   <-- à vérifier !\n' "$path"
    FAILURES=$((FAILURES + 1))
    return
  fi
  # `-s` : tout le corps en un tableau, qui doit tenir un seul objet ; en flux, jq lirait deux documents à la suite et, avec
  # `-j`, collerait leurs valeurs (`{"resource":"…/api"}{"resource":"/mcp"}` donnerait la valeur exacte). `-j` : la chaîne brute,
  # sans saut de ligne ajouté ; le `x` de garde empêche `$(…)` de retirer les sauts de ligne finals de la valeur (`"…/api/mcp\n"`
  # passerait pour `…/api/mcp`), puis s'ôte. Un octet nul échappé (`\u0000`), qu'aucune variable bash ne garde, fait refuser la
  # valeur dès jq. Le code de jq dit la cause : 4, aucun résultat (champ absent, non textuel ou avec un octet nul) ; tout autre
  # (5 en jq 1.7, pour un JSON invalide comme pour l'`error` du filtre), document illisible ou pas un seul objet JSON (vide,
  # `null`, un tableau, deux documents).
  value="$(jq -sej --arg field "$field" \
    'if length == 1 and (.[0] | type) == "object" then .[0][$field] | strings | select(explode | all(. != 0))
     else error("un seul objet JSON attendu") end' <<< "$body" 2> /dev/null && printf x)"
  jq_status=$?
  if [ "$jq_status" -eq 4 ]; then
    printf '  \033[31mECHEC\033[0m   champ %s absent, non textuel ou avec un octet nul   <-- à vérifier !\n' "$field"
    FAILURES=$((FAILURES + 1))
    return
  elif [ "$jq_status" -ne 0 ]; then
    printf '  \033[31mECHEC\033[0m   document %s illisible ou pas un seul objet JSON   <-- à vérifier !\n' "$path"
    FAILURES=$((FAILURES + 1))
    return
  fi
  value="${value%x}"
  # Comparaison de chaînes, à l'octet près, comme le client.
  if [ "$value" = "$expected" ]; then
    printf '  \033[32mOK\033[0m      %s: %s\n' "$field" "$(printable "$value")"
  else
    printf '  \033[31mECHEC\033[0m   %s: %s   <-- attendu exactement %s !\n' "$field" "$(printable "$value")" "$expected"
    FAILURES=$((FAILURES + 1))
  fi
}

check_oauth_metadata /.well-known/oauth-protected-resource/api/mcp resource "${BASE}/api/mcp"
check_oauth_metadata /.well-known/oauth-authorization-server/api/oauth issuer "${BASE}/api/oauth"

OIDC_CODE="$(curl -q -sS "${CURL_OPTS[@]}" -o /dev/null -w '%{http_code}' "${BASE}/.well-known/openid-configuration")"
if [ "$OIDC_CODE" = "404" ]; then
  printf '  \033[32mOK\033[0m      HTTP 404 sur /.well-known/openid-configuration (aucun document OIDC)\n'
else
  printf '  \033[31mECHEC\033[0m   HTTP %s sur /.well-known/openid-configuration   <-- attendu 404 !\n' "${OIDC_CODE:-?}"
  FAILURES=$((FAILURES + 1))
fi

# ---------------------------------------------------------------------------
# 6quater. Portée de la Basic Auth de préprod (#653, Ingress `cp-ghostotof-mcp-oauth`).
#    Seulement quand l'audit porte la Basic Auth (préprod) : la SPA, la page de consentement,
#    l'autorisation, le compte, la connexion, le backoffice et les voisins des chemins `Exact` DOIVENT rester derrière elle (401 + défi Basic) ; seuls les
#    trois chemins machine en sont exemptés (section suivante). Sondes ANONYMES : on prouve ce
#    qu'un visiteur sans identifiant reçoit.
# ---------------------------------------------------------------------------
# probe_headers <url> [option curl…] : « <code> » sur la première ligne, puis les en-têtes de la réponse (CR retiré). Vide si curl échoue.
# Les options viennent après celles de l'audit, l'URL reste le dernier argument. Le code est lu dans la ligne de statut brute, que curl
# accepte avec une séquence d'échappement collée au nombre (`HTTP/1.1 401<ESC>]0;t<BEL> x`, curl 8.14, mesuré le 2026-11-30) : il est
# nettoyé dès l'extraction (octet hors de l'ASCII imprimable devenu `?`), car tout appelant l'imprime. Ses comparaisons n'y perdent
# rien : elles le confrontent à des nombres, qu'un code portant un `?` ne peut pas imiter, comme il ne le pouvait pas avant.
probe_headers() {
  local dump url="$1"
  shift
  dump="$(curl -q -sS "${CURL_OPTS_ANONYMOUS[@]}" "$@" -D - -o /dev/null "$url")" || return 0
  printf '%s\n' "$dump" | tr -d '\r' | LC_ALL=C awk 'NR == 1 { c = $2; gsub(/[^ -~]/, "?", c); print c; next } { print }'
}
# probe_headers_body <url> [option curl…] : comme probe_headers (un seul appel curl, `-D -`), mais le corps n'est pas jeté. Sortie : le code,
# les en-têtes (CR retirés des seuls en-têtes), puis, si la réponse a une ligne vide, une ligne `\036BODY` et le corps EXACT suivi d'un `x`
# de garde (le `$(…)` de l'appelant mangerait les sauts de ligne finaux : le garde les protège, l'appelant le retire). Sert à juger la
# signature exacte de `/healthz` (type ET corps) sans second appel.
#   - La LECTURE est bornée : `head -c 65536` en octets (`LC_ALL=C`), sans attendre la fin d'un corps énorme. Le code de sortie de curl est
#     ignoré (23 quand `head` ferme le tube : curl, qui ignore SIGPIPE, sort en « Failure writing output » et, à cause de `-sS`, l'écrit sur
#     stderr ; 28 si le délai tombe en plein corps alors que les en-têtes sont arrivés) : seule une sortie VIDE vaut « aucune réponse ».
#     `--max-filesize` ne suffirait pas : sans Content-Length, curl ne peut pas refuser avant de lire.
#   - Un NUL devient \001 (bash avertit et le perd dans un `$(…)`, ce qui ferait passer `ok\0` pour `ok`) : le corps n'est alors plus `ok`.
#   - Un U+001E dans les en-têtes (valeur renvoyée en écho) rendrait le marqueur forgeable : la réponse est refusée, code `illisible`
#     (l'appelant tombe dans son ECHEC « attendu 404/400 »), jamais découpée.
probe_headers_body() {
  local -x LC_ALL=C
  local dump head body="" has_body=0 url="$1"
  shift
  dump="$({ curl -q -sS "${CURL_OPTS_ANONYMOUS[@]}" "$@" -D - "$url" | head -c 65536 | tr '\0' '\001'; } || true; printf x)"
  dump="${dump%x}"
  [ -n "$dump" ] || return 0
  case "$dump" in
    *$'\r\n\r\n'*) head="${dump%%$'\r\n\r\n'*}"$'\r\n' body="${dump#*$'\r\n\r\n'}" has_body=1 ;;
    *) head="$dump" ;;
  esac
  if [[ "$head" == *$'\036'* ]]; then
    printf 'illisible\n'
    return 0
  fi
  printf '%s' "$head" | tr -d '\r' | awk 'NR == 1 { c = $2; gsub(/[^ -~]/, "?", c); print c; next } { print }'
  [ "$has_body" = 0 ] || printf '\036BODY\n%sx' "$body"
}
# has_healthz_signature <corps> : lit les en-têtes (probe_headers) sur l'entrée standard ; vrai si la réponse a la signature EXACTE de
# `/healthz`, telle que les deux nginx du dépôt la définissent (`return 200 "ok\n"` + `default_type text/plain` : docker/node/nginx.conf,
# k8s/base/backend-nginx.conf) : une seule ligne Content-Type, de type `text/plain` (paramètres admis), et le corps `ok` (+ un `\n` au plus).
# Le fallback SPA (`text/html`), un JSON d'erreur, une page d'un autre amont n'ont pas cette forme.
has_healthz_signature() {
  # nginx envoie `ok\n` : `ok`, avec au plus UN saut de ligne final ; ni CR ni autre octet (`o\rk`, `ok\r\n\r\n`, `\nok` refusés).
  [ "$1" = ok ] || [ "$1" = $'ok\n' ] || return 1
  awk '
    { line = tolower($0) }
    line ~ /^content-type:/ {
      n++
      if (line ~ /^content-type:[[:space:]]*text\/plain[[:space:]]*(;|$)/) plain = 1
    }
    END { exit (n == 1 && plain) ? 0 : 1 }'
}
# has_basic_challenge : lit probe_headers sur l'entrée standard ; vrai si une ligne WWW-Authenticate annonce Basic (casse ignorée)
# comme schéma À N'IMPORTE QUELLE POSITION de la liste (`Bearer …, Basic realm="…"` compris). Les valeurs entre guillemets sont
# vidées d'abord, comme quoted-string de la RFC 9110 (`"([^"\\]|\\.)*"` : un `\"` ne ferme pas la chaîne) : « Basic » dans un
# `realm="a, Basic b"` ou après un `error="x\""` ne se lit pas de travers. Un paramètre `basic=…` n'est pas un schéma non plus.
has_basic_challenge() {
  # Un seul awk, qui lit tout (comme has_mcp_backend_marker) : un `grep -q` en fin de pipeline sortait au premier succès et, sous `pipefail`,
  # l'amont recevait SIGPIPE sur plus de 64 Kio (141, lu « absent »). Même sémantique : casse ignorée, quoted-string vidées d'abord.
  awk '
    { line = tolower($0) }
    line ~ /^www-authenticate:/ {
      gsub(/"([^"\\]|\\.)*"/, "\"\"", line)
      if (line ~ /^www-authenticate:([^,]*,)*[[:space:]]*basic([[:space:]]|,|$)/) found = 1
    }
    END { exit found ? 0 : 1 }'
}

# has_allow_method <méthode> : lit probe_headers sur l'entrée standard ; vrai si une ligne Allow (nom en toute casse) liste la méthode
# comme jeton de la liste (`Allow: OPTIONS, POST`, blancs autour des jetons ignorés ; `POSTS` n'est pas `POST`).
has_allow_method() {
  # Un seul awk (voir has_basic_challenge) : jetons séparés par des virgules, blancs rognés, comparés tels quels (la méthode est sensible à la casse).
  awk -v want="$1" '
    tolower($0) ~ /^allow:/ {
      value = $0
      sub(/^[^:]*:/, "", value)
      count = split(value, tokens, ",")
      for (i = 1; i <= count; i++) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", tokens[i])
        if (tokens[i] == want) found = 1
      }
    }
    END { exit found ? 0 : 1 }'
}
# has_mcp_backend_marker : vrai si la réponse porte `Access-Control-Expose-Headers` listant `Mcp-Session-Id`, que le CORS du SDK MCP
# (valeurs par défaut, le bundle n'y touche pas) pose sur toute réponse de /api/mcp, le 406 compris : aucun en-tête de nginx ni du frontend.
# La valeur se lit par JETONS séparés par des virgules (blancs rognés, casse ignorée), comme has_allow_method : `X-Mcp-Session-Id-Proxy` n'est pas `Mcp-Session-Id`.
has_mcp_backend_marker() {
  # Un seul awk, qui lit tout : sous `pipefail`, un `grep -q` sorti avant la fin de `sed`/`tr` donnait SIGPIPE (141), donc un faux « absent ».
  awk '
    tolower($0) ~ /^access-control-expose-headers:/ {
      value = $0
      sub(/^[^:]*:/, "", value)
      count = split(value, tokens, ",")
      for (i = 1; i <= count; i++) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", tokens[i])
        if (tolower(tokens[i]) == "mcp-session-id") found = 1
      }
    }
    END { exit found ? 0 : 1 }'
}

check_preprod_basic_scope() {
  if [ "$audit_carries_basic_auth" != 1 ]; then
    # Sur la préprod, ne pas porter la Basic Auth rend la section sans objet MAIS l'audit aveugle : échec, jamais un saut silencieux
    # (la Pipeline la pose pour la préprod). Le nom de la variable est dans l'en-tête de tools/lib/smoke-http.sh, pas ici.
    case "$DOMAIN" in
      preprod.*)
        section "Portée de la Basic Auth de préprod (attendu : 401 + défi Basic, sans identifiant)"
        printf '  \033[31mECHEC\033[0m   hôte de préprod audité sans Basic Auth portée : la portée ne peut pas être prouvée   <-- poser la variable de la Basic Auth (couple utilisateur:mot de passe, voir tools/lib/smoke-http.sh) !\n'
        FAILURES=$((FAILURES + 1))
        ;;
    esac
    return 0
  fi
  section "Portée de la Basic Auth de préprod (attendu : 401 + défi Basic, sans identifiant)"
  local path headers code
  # Du 6e au dernier : voisins immédiats des chemins `Exact` de l'Ingress (le préfixe, la barre finale, un suffixe, le parent) : ils restent derrière la Basic Auth.
  for path in / /fr/oauth/consent /api/oauth/authorize /api/oauth/consent /api/me/mcp-connections \
    /api/login_check /api/backoffice /api/mcp/ /api/oauth/token/ /api/oauth/tokenx \
    /api/oauth/revoke/ /api/oauth/revokex /api/mcpx /api/oauth /api/oauth/; do
    headers="$(probe_headers "${BASE}${path}")"
    code="$(head -n 1 <<< "$headers")"
    if [ "$code" = "401" ] && has_basic_challenge <<< "$headers"; then
      printf '  \033[32mOK\033[0m      %s : 401 + défi Basic\n' "$path"
    else
      printf '  \033[31mECHEC\033[0m   %s : HTTP %s sans identifiant, défi Basic %s   <-- attendu 401 + Basic !\n' \
        "$path" "${code:-?}" "$(has_basic_challenge <<< "$headers" && echo reçu || echo absent)"
      FAILURES=$((FAILURES + 1))
    fi
  done
}
check_preprod_basic_scope

# ---------------------------------------------------------------------------
# 6quinquies. Chemins machine de la connexion MCP (#653), dans les deux environnements :
#   (a) aucun défi Basic ET le statut que rend le BACKEND (un 404 du frontend ou un 502 ne prouve pas que l'Ingress
#       envoie encore au backend) ;
#   (b) en http:// clair, 308 vers https:// au MÊME chemin (l'Ingress n'a pas de `tls`) : sondes anonymes,
#       jamais de `-K` ici, l'identifiant partirait en clair ;
#   (c) /api/mcp sans jeton valide rend le défi Bearer EXACT (décision D-B : la forme, pas la
#       recherche d'un nom ; `resource_metadata` pointe le document de CE site).
# ---------------------------------------------------------------------------
# Seule sonde à segment point que nginx normalise vers une route qu'il sert lui-même, SANS Basic Auth : `/healthz` (`location = /healthz` du nginx
# du frontend, docker/node/nginx.conf, et du sidecar du backend, k8s/base/backend-nginx.conf : `return 200 "ok\n"`, `default_type text/plain`).
# Un 200 n'y est admis (INFO) qu'avec cette signature exacte (Content-Type text/plain ET corps `ok`) ; tout autre 200 (fallback SPA en
# text/html, JSON, corps autre) est un ECHEC, comme le marqueur du SDK MCP, `Allow: POST`, un défi de /api/mcp ou un statut autre que 404/400/401.
# Le document du serveur d'autorisation n'y figure PAS : Symfony le sert et reçoit l'URI brute, un 200 par ce chemin est une autre route (S5-2).
DOT_ADMIT_PATHS=(/api/backoffice/../../healthz)
check_mcp_oauth_transport() {
  section "Chemins machine de la connexion MCP (attendu : sans Basic, 308 vers https, défi Bearer exact)"
  local path headers code probe target expected
  # (a) aucun défi Basic, et le statut du backend. Valeurs MESURÉES en dev le 2026-11-30 (GET anonyme sans en-tête, nginx du dev sur
  #     le port 8080 : le conteneur backend n'écoute pas en HTTP) : /api/mcp 406 (il demande un Accept), /api/oauth/token et
  #     /api/oauth/revoke 405 avec `Allow: POST` (routes POST seulement). Même code et mêmes routes en préprod/prod, derrière le
  #     nginx sidecar ; l'Ingress n'existe pas en dev, il ne change pas la réponse de l'application. `Allow` n'existe pas sur une
  #     page du frontend ni sur une 502 : il distingue le backend d'un 405 de passage.
  #     Pour /api/mcp (406 sans `Allow`) : le marqueur est `Access-Control-Expose-Headers` listant `Mcp-Session-Id`, posé par le CORS du
  #     SDK (défauts du bundle) sur toute réponse du SDK, 406 compris (mesuré en dev, même vendor dans l'image de prod) ; le `Content-Type`
  #     (`text/plain`) et `X-Powered-By` ne servent pas (`expose_php = Off` en prod). LIMITE : un 406 d'un autre amont qui porterait
  #     cet en-tête passerait ; l'en-tête vient du code du SDK, pas d'une conf nginx, donc un changement du SDK ou de `mcp.yaml` le
  #     retire et fait échouer la sonde (à relire alors, pas à contourner).
  local want_status want_allow
  for path in /api/mcp /api/oauth/token /api/oauth/revoke; do
    want_status=405 want_allow=POST
    [ "$path" = /api/mcp ] && { want_status=406; want_allow=; }
    headers="$(probe_headers "${BASE}${path}")"
    code="$(head -n 1 <<< "$headers")"
    if [ -z "$headers" ]; then
      printf '  \033[31mECHEC\033[0m   %s : aucune réponse\n' "$path"
      FAILURES=$((FAILURES + 1))
    elif has_basic_challenge <<< "$headers"; then
      printf '  \033[31mECHEC\033[0m   %s : défi WWW-Authenticate Basic reçu   <-- un client MCP ne sait pas y répondre !\n' "$path"
      FAILURES=$((FAILURES + 1))
    elif [ "$code" != "$want_status" ] || { [ -n "$want_allow" ] && ! has_allow_method "$want_allow" <<< "$headers"; }; then
      printf '  \033[31mECHEC\033[0m   %s : HTTP %s%s   <-- attendu %s%s (réponse du backend) !\n' "$path" "${code:-?}" \
        "${want_allow:+ sans « Allow: $want_allow »}" "$want_status" "${want_allow:+ + Allow: $want_allow}"
      FAILURES=$((FAILURES + 1))
    elif [ "$path" = /api/mcp ] && ! has_mcp_backend_marker <<< "$headers"; then
      printf '  \033[31mECHEC\033[0m   %s : HTTP %s sans le marqueur du backend (Access-Control-Expose-Headers : Mcp-Session-Id)   <-- pas la réponse du SDK MCP !\n' "$path" "$code"
      FAILURES=$((FAILURES + 1))
    else
      printf '  \033[32mOK\033[0m      %s : aucun défi Basic, HTTP %s (réponse du backend)\n' "$path" "$code"
    fi
  done
  # (d) onze segments point envoyés BRUTS (`--path-as-is` : sans lui curl les normalise avant l'envoi, la sonde ne prouverait rien), un seul
  #     appel curl chacun (`-D -`, corps lu dans la même réponse) : aucun ne doit atteindre le backend MCP. Ingress-nginx normalise le chemin
  #     pour choisir l'Ingress mais relaie l'URI BRUTE : Symfony la route telle quelle, sans résoudre `..`. Mesuré en dev le 2026-11-30 : 404 JSON
  #     de l'application, sans le marqueur du SDK, sur les dix premiers (le onzième, `/healthz`, est servi par nginx lui-même).
  #     Jamais la réponse du SDK (le marqueur). Sinon : 404/400 ; ou un défi 401 qui n'est pas celui de /api/mcp (sans `resource_metadata`),
  #     et sur la préprod (Basic Auth portée) ce défi doit être Basic, celui de l'Ingress. Seul cas INFO : 200 sur `/api/backoffice/../../healthz`
  #     avec la signature exacte de /healthz (`text/plain`, corps `ok`). Tout autre 200, y compris sur le document du serveur d'autorisation
  #     (servi par Symfony : un 200 y serait une autre route), est un ECHEC.
  local dot_path admit body
  #     Étendu (F7) au point de jeton (`/api/oauth/token`, `/api/oauth/revoke` : un GET y rend 405 + `Allow: POST`, mesuré en dev, 404 JSON
  #     par ces chemins) et aux documents `/.well-known/oauth-*` (200 sur le chemin direct, 404 JSON par ces chemins).
  for dot_path in /api/backoffice/../mcp /api/backoffice/%2e%2e/mcp /api/x/..%2Fmcp \
    /api/backoffice/../oauth/token /api/backoffice/%2e%2e/oauth/token /api/backoffice/../oauth/revoke \
    /api/backoffice/../../.well-known/oauth-protected-resource/api/mcp /api/backoffice/%2e%2e/%2e%2e/.well-known/oauth-protected-resource/api/mcp \
    /api/./mcp /api//mcp /api/backoffice/../../.well-known/oauth-authorization-server/api/oauth \
    "${DOT_ADMIT_PATHS[@]}"; do
    headers="$(probe_headers_body "${BASE}${dot_path}" --path-as-is)"
    body=""
    case "$headers" in *$'\036BODY'*) body="${headers#*$'\036BODY'}"; headers="${headers%%$'\036BODY'*}" ;; esac
    body="${body%x}" # le garde de probe_headers_body ; le corps reste EXACT (has_healthz_signature juge les sauts de ligne)
    body="${body#$'\n'}" # le saut de ligne que probe_headers_body écrit après `\036BODY`
    code="$(head -n 1 <<< "$headers")"
    admit=0
    case " ${DOT_ADMIT_PATHS[*]} " in *" $dot_path "*) admit=1 ;; esac
    if [ -z "$headers" ]; then
      printf '  \033[31mECHEC\033[0m   %s : aucune réponse (sonde brute)\n' "$dot_path"
      FAILURES=$((FAILURES + 1))
    elif has_mcp_backend_marker <<< "$headers"; then
      printf '  \033[31mECHEC\033[0m   %s : HTTP %s avec le marqueur du backend MCP   <-- un segment point atteint /api/mcp !\n' "$dot_path" "$code"
      FAILURES=$((FAILURES + 1))
    elif has_allow_method POST <<< "$headers"; then
      printf '  \033[31mECHEC\033[0m   %s : HTTP %s avec « Allow: POST »   <-- un segment point atteint le point de jeton ou de révocation !\n' "$dot_path" "$code"
      FAILURES=$((FAILURES + 1))
    elif [ "$code" = "404" ] || [ "$code" = "400" ]; then
      printf '  \033[32mOK\033[0m      %s : HTTP %s (jamais la réponse du backend MCP)\n' "$dot_path" "$code"
    elif [ "$admit" = 1 ] && [ "$code" = "200" ] && has_healthz_signature "$body" <<< "$headers"; then
      # nginx normalise ce chemin vers /healthz, servi sans Basic Auth : admis UNIQUEMENT avec la signature exacte de /healthz (text/plain, corps `ok`).
      printf '  \033[33mINFO\033[0m    %s : HTTP 200 text/plain « ok » (/healthz, normalisé par nginx, servi sans Basic Auth)\n' "$dot_path"
    elif [ "$code" = "401" ] && ! grep -qi 'resource_metadata' <<< "$headers" \
      && { { [ "$audit_carries_basic_auth" != 1 ] && grep -qi '^www-authenticate:' <<< "$headers"; } || has_basic_challenge <<< "$headers"; }; then
      printf '  \033[32mOK\033[0m      %s : HTTP 401 (défi qui n'"'"'est pas celui de /api/mcp)\n' "$dot_path"
    else
      printf '  \033[31mECHEC\033[0m   %s : HTTP %s   <-- attendu 404/400 (ou, derrière l'"'"'Ingress, un défi qui n'"'"'est pas celui de /api/mcp) !\n' "$dot_path" "${code:-?}"
      FAILURES=$((FAILURES + 1))
    fi
  done
  # (b) http:// -> 308 https://<même hôte><même chemin>.
  for path in /.well-known/oauth-protected-resource/api/mcp /.well-known/oauth-authorization-server/api/oauth \
    /api/mcp /api/oauth/token /api/oauth/revoke; do
    probe="$(curl -q -sS "${CURL_OPTS_ANONYMOUS[@]}" -o /dev/null -w '%{http_code} %{redirect_url}' "http://${DOMAIN}${path}")"
    read -r code target <<< "$probe"
    expected="https://${DOMAIN}${path}"
    if [ "${code:-}" = "308" ] && [ "${target:-}" = "$expected" ]; then
      printf '  \033[32mOK\033[0m      http://%s%s : 308 vers %s\n' "$DOMAIN" "$path" "$expected"
    else
      printf '  \033[31mECHEC\033[0m   http://%s%s : HTTP %s vers %s   <-- attendu 308 vers %s !\n' \
        "$DOMAIN" "$path" "${code:-?}" "$(printable "${target:-(aucune)}")" "$expected"
      FAILURES=$((FAILURES + 1))
    fi
  done
  # (c) défi Bearer exact (D-B) sur /api/mcp avec un jeton invalide.
  expected="Bearer resource_metadata=\"${BASE}/.well-known/oauth-protected-resource/api/mcp\", scope=\"nominative:read\", error=\"invalid_token\""
  headers="$(curl -q -sS "${CURL_OPTS_ANONYMOUS[@]}" -D - -o /dev/null -H 'Authorization: Bearer invalid' "${BASE}/api/mcp" | tr -d '\r')"
  local challenge
  # Une SEULE ligne WWW-Authenticate : un second défi (Basic compris) la ferait refuser par un client.
  local challenge_lines
  challenge_lines="$(grep -ciE '^www-authenticate:' <<< "$headers" || true)"
  challenge="$(grep -iE '^www-authenticate:' <<< "$headers" | head -n 1 | sed -E 's/^[^:]*:[[:space:]]*//')"
  if [ "$challenge_lines" = "1" ] && [ "$challenge" = "$expected" ]; then
    printf '  \033[32mOK\033[0m      /api/mcp avec un jeton invalide : défi Bearer exact\n'
  else
    printf '  \033[31mECHEC\033[0m   /api/mcp avec un jeton invalide : %s ligne(s) WWW-Authenticate, défi %s   <-- attendu : une ligne, %s\n' "$challenge_lines" "$(printable "${challenge:-(aucun)}")" "$expected"
    FAILURES=$((FAILURES + 1))
  fi
}
check_mcp_oauth_transport

# ---------------------------------------------------------------------------
# 7. Chemins sensibles Symfony/Docker : ceux-ci DOIVENT renvoyer 404 en prod.
#    Un 200 sur /.env ou /_profiler serait une fuite critique.
#
#    Piège SPA (Vue Router en mode history, pas de SSR) : le fallback
#    `try_files ... /index.html` renvoie 200 avec le shell générique de
#    l'app pour N'IMPORTE QUELLE URL inconnue — /.env y compris — sans que
#    le fichier existe ni ne soit lu. Un simple test de code HTTP donnerait
#    donc un faux positif sur chaque chemin de cette liste. On compare la
#    taille du corps à celle de la page d'accueil : taille identique = même
#    page SPA générique renvoyée pour tout, pas une fuite ; taille
#    différente sur un 200 = contenu réellement distinct à traiter en
#    priorité (ex. vrai fichier .env, page phpinfo()...).
# ---------------------------------------------------------------------------
section "Chemins sensibles (attendu : 404, ou le même fallback SPA que /)"
BASE_SIZE="$(curl -q -sS "${CURL_OPTS[@]}" -o /dev/null -w '%{size_download}' -L "$BASE")"
for path in /.env /.env.local /.git/config /_profiler /app_dev.php /index.php/_profiler \
            /composer.json /composer.lock /vendor/ /docker-compose.yml /phpinfo.php; do
  read -r code size <<< "$(curl -q -sS "${CURL_OPTS[@]}" -o /dev/null -w '%{http_code} %{size_download}' "${BASE}${path}")"
  if [ "$code" = "404" ] || [ "$code" = "403" ]; then
    printf '  \033[32m%s\033[0m  %s\n' "$code" "$path"
  elif [ "$code" = "200" ] && [ "$size" = "$BASE_SIZE" ]; then
    printf '  \033[33m%s\033[0m  %s   (identique à /, fallback SPA généraliste — pas une fuite)\n' "$code" "$path"
  else
    printf '  \033[31m%s\033[0m  %s   <-- à vérifier !\n' "$code" "$path"
    FAILURES=$((FAILURES + 1))   # contenu distinct sur un 200 = échec bloquant
  fi
done

# ---------------------------------------------------------------------------
# 8. Contenu servi : combien d'octets de HTML réel avant exécution du JS ?
#    Pour une SPA Vue non SSR, on trouve souvent une div vide -> impact SEO.
# ---------------------------------------------------------------------------
section "Contenu HTML brut (avant JS)"
BODY="$(curl -q -sS "${CURL_OPTS[@]}" -L "$BASE")"
echo "Taille du HTML : $(wc -c <<< "$BODY") octets"
echo "Balises <script> : $(grep -o '<script' <<< "$BODY" | wc -l)"
echo "Texte visible approximatif :"
sed -e 's/<[^>]*>//g' <<< "$BODY" | tr -s '[:space:]' ' ' | cut -c1-300 | printable_lines

# ---------------------------------------------------------------------------
# 9. Compression et cache des assets : perf.
# ---------------------------------------------------------------------------
section "Compression / cache"
curl -q -sS "${CURL_OPTS[@]}" -D - -o /dev/null -H 'Accept-Encoding: gzip, br' -L "$BASE" \
  | grep -iE '^(content-encoding|cache-control|etag|last-modified|vary)' | printable_lines || echo "  aucun en-tête de cache/compression"

echo -e "\nTerminé."

if [ "$FAILURES" -gt 0 ]; then
  echo "Échecs bloquants : $FAILURES"
  exit 1        # la CI/CD marque le job en rouge
fi
exit 0
