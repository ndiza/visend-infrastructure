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

# Extrait le bloc "location <chemin> { ... }" qui s'applique le plus précisément à $1
# (recherche d'un bloc location dont le chemin est un préfixe de $1, en préférant le plus long,
# ce qui reproduit la sélection "longest prefix match" de Nginx pour les locations sans regex).
block_for_path() {
  local path=$1
  python3 - "$CONF" "$path" <<'PY'
import re, sys

conf_path, target = sys.argv[1], sys.argv[2]
text = open(conf_path, encoding="utf-8").read()

best_loc = None
best_block = ""
for m in re.finditer(r"location\s+(=\s+)?(\S+)\s*\{", text):
    exact = bool(m.group(1))
    loc = m.group(2)
    if exact:
        matched = (target == loc)
    else:
        matched = target.startswith(loc)
    if not matched:
        continue
    if best_loc is not None and len(loc) <= len(best_loc):
        continue
    # Capture le contenu du bloc en comptant les accolades depuis l'ouverture trouvée.
    start = m.end()
    depth = 1
    i = start
    while i < len(text) and depth > 0:
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
        i += 1
    best_loc = loc
    best_block = text[start:i - 1]

print(best_block)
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

echo "---"
echo "${pass_count} test(s) OK, ${fail_count} test(s) en échec."
[[ "$fail_count" -eq 0 ]]
