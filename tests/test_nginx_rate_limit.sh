#!/usr/bin/env bash
# Tests statiques (analyse du fichier) pour la limite anti-abus Nginx (plan de test B5).
# N'exige pas la pile démarrée : on vérifie que la configuration elle-même exclut
# auth/me et auth/csrf de la zone limit_req, tout en gardant login/signup/mot de
# passe/téléphone/renvoi d'e-mail limités.
#
# B5-08 (en-têtes de sécurité inchangés) reste une vérification manuelle (comparaison
# avant/après pile démarrée), hors périmètre de ce test statique.
#
# Usage : ./tests/test_nginx_rate_limit.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONF="$REPO_ROOT/nginx/conf.d/default.conf"

pass_count=0
fail_count=0

report() {
  local id=$1 ok=$2 msg=$3
  if [[ "$ok" == "0" ]]; then
    echo "PASS ${id} - ${msg}"
    pass_count=$((pass_count + 1))
  else
    echo "FAIL ${id} - ${msg}"
    fail_count=$((fail_count + 1))
  fi
}

# Extrait le bloc "location <chemin|regex> { ... }" qui s'applique à $1, en reproduisant la
# sélection de Nginx : (1) correspondance exacte ("=") ; sinon (2) le préfixe sans regex le
# plus long qui correspond, mémorisé ; (3) les locations regex ("~"), dans l'ordre du fichier —
# la première qui correspond l'emporte sur le préfixe mémorisé (aucune location "^~" dans ce
# fichier, donc ce cas n'est pas traité).
block_for_path() {
  local path=$1
  python3 - "$CONF" "$path" <<'PY'
import re, sys

conf_path, target = sys.argv[1], sys.argv[2]
text = open(conf_path, encoding="utf-8").read()


def block_at(end_of_header):
    depth = 1
    i = end_of_header
    while i < len(text) and depth > 0:
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
        i += 1
    return text[end_of_header:i - 1]


exact_block = None
best_prefix_loc = None
best_prefix_block = ""
regex_matches = []  # [(order, block)], dans l'ordre du fichier

for order, m in enumerate(re.finditer(r"location\s+(=\s+|~\s+)?(\S+)\s*\{", text)):
    modifier = (m.group(1) or "").strip()
    loc = m.group(2)
    block = block_at(m.end())
    if modifier == "=":
        if target == loc:
            exact_block = block
    elif modifier == "~":
        if re.match(loc, target):
            regex_matches.append((order, block))
    else:
        if target.startswith(loc) and (best_prefix_loc is None or len(loc) > len(best_prefix_loc)):
            best_prefix_loc = loc
            best_prefix_block = block

if exact_block is not None:
    print(exact_block)
elif regex_matches:
    print(regex_matches[0][1])
else:
    print(best_prefix_block)
PY
}

check_no_limit_req() {
  local id=$1 path=$2
  local block; block=$(block_for_path "$path")
  local ok=1
  if [[ -n "$block" ]] && ! grep -q "limit_req" <<<"$block"; then
    ok=0
  fi
  report "$id" "$ok" "${path} n'est couvert par aucun limit_req (bloc trouvé: $( [[ -n "$block" ]] && echo oui || echo non ))"
}

check_has_limit_req() {
  local id=$1 path=$2
  local block; block=$(block_for_path "$path")
  local ok=1
  if [[ -n "$block" ]] && grep -q "limit_req" <<<"$block"; then
    ok=0
  fi
  report "$id" "$ok" "${path} reste couvert par un limit_req"
}

# B5-01 : auth/me hors limite.
check_no_limit_req B5-01 "/api/v1/auth/me"
# B5-02 : auth/csrf hors limite.
check_no_limit_req B5-02 "/api/v1/auth/csrf"
# B5-03 : login toujours limité.
check_has_limit_req B5-03 "/api/v1/auth/login"
# B5-04 : signup toujours limité.
check_has_limit_req B5-04 "/api/v1/auth/signup"
# B5-05 : mot de passe oublié toujours limité.
check_has_limit_req B5-05 "/api/v1/auth/password/forgot"
# B5-06 : vérification téléphone toujours limitée.
check_has_limit_req B5-06 "/api/v1/auth/phone/verify"
# B5-07 : renvoi d'e-mail de confirmation toujours limité.
check_has_limit_req B5-07 "/api/v1/auth/email/resend"

# Relecture (DEC-158) : changement de compte de versement et ses sous-routes limités,
# comme l'authentification (10 tentatives de mot de passe par minute, même zone auth_limit).
check_has_limit_req B5-09 "/api/v1/seller/payout-account/change"
check_has_limit_req B5-10 "/api/v1/seller/payout-account/change/resend"
check_has_limit_req B5-11 "/api/v1/seller/payout-account/change/confirm"

# Relecture (DEC-162, lot L4) : envoi de pièces jointes (jusqu'à 110 Mo) désormais limité,
# côté vendeur comme côté admin/employé (même location), avec un plafond de connexions
# simultanées par IP en plus du débit.
check_has_limit_req B5-12 "/api/v1/seller/messages"
check_has_limit_req B5-13 "/api/v1/admin/conversations/11111111-1111-1111-1111-111111111111/messages"

check_has_limit_conn() {
  local id=$1 path=$2
  local block; block=$(block_for_path "$path")
  local ok=1
  if [[ -n "$block" ]] && grep -q "limit_conn " <<<"$block"; then
    ok=0
  fi
  report "$id" "$ok" "${path} reste couvert par un limit_conn"
}

check_has_limit_conn B5-14 "/api/v1/seller/messages"

# P-04 : la limite de débit de la messagerie ne doit s'appliquer qu'à l'envoi (POST), pas à
# la lecture (GET), via une clé de zone vide pour les autres méthodes (non comptée par nginx).
check_upload_limit_only_on_post() {
  local id=P-04-01
  local ok=1
  if grep -qE '^\s*map\s+\$request_method\s+\$upload_key\s*\{' "$CONF" \
     && grep -qE '^\s*POST\s+\$binary_remote_addr;' "$CONF" \
     && grep -qE 'limit_req_zone\s+\$upload_key\s+zone=upload_limit' "$CONF"; then
    ok=0
  fi
  report "$id" "$ok" "la zone upload_limit n'est indexée que sur les requêtes POST (clé vide sinon)"
}
check_upload_limit_only_on_post

echo "---"
echo "${pass_count} test(s) OK, ${fail_count} test(s) en échec."
[[ "$fail_count" -eq 0 ]]
