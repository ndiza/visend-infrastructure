#!/usr/bin/env bash
# Tests de scripts/lib/env.sh : lecture contrôlée d'une variable depuis un fichier .env.
# Usage : ./tests/test_env_lib.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../scripts/lib/env.sh
source "$REPO_ROOT/scripts/lib/env.sh"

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

# ENVLIB-01 : fichier .env en fins de ligne CRLF (Windows) — la valeur numérique est reconnue
# sans le \r collé à la fin.
test_ENVLIB_01() {
  local dir file v ok=1
  dir=$(mktemp -d)
  file="$dir/.env"
  printf 'BACKUP_RETENTION_COUNT=14\r\n' > "$file"
  ENV_FILE="$file" v=$(env_var BACKUP_RETENTION_COUNT "")
  [[ "$v" == "14" ]] && ok=0
  rm -rf "$dir"
  report ENVLIB-01 "$ok" "valeur numérique CRLF lue comme « 14 » (lu : « ${v} »)"
}

# ENVLIB-02 : une URL en fin de ligne CRLF ne garde pas le \r (sinon curl la rejetterait).
test_ENVLIB_02() {
  local dir file v ok=1
  dir=$(mktemp -d)
  file="$dir/.env"
  printf 'HEALTHCHECK_URL=https://example.test/healthz\r\n' > "$file"
  ENV_FILE="$file" v=$(env_var HEALTHCHECK_URL "")
  [[ "$v" == "https://example.test/healthz" ]] && ok=0
  rm -rf "$dir"
  report ENVLIB-02 "$ok" "URL CRLF lue sans \\r (lu : « ${v} »)"
}

# ENVLIB-03 : non-régression — valeur entre guillemets, fin de ligne normale (\n), toujours nettoyée.
test_ENVLIB_03() {
  local dir file v ok=1
  dir=$(mktemp -d)
  file="$dir/.env"
  printf 'BACKUP_REMOTE_DIR="/mnt/sauvegardes"\n' > "$file"
  ENV_FILE="$file" v=$(env_var BACKUP_REMOTE_DIR "")
  [[ "$v" == "/mnt/sauvegardes" ]] && ok=0
  rm -rf "$dir"
  report ENVLIB-03 "$ok" "guillemets retirés, pas de \\r résiduel (lu : « ${v} »)"
}

test_ENVLIB_01
test_ENVLIB_02
test_ENVLIB_03

echo "---"
echo "${pass_count} test(s) OK, ${fail_count} test(s) en échec."
[[ "$fail_count" -eq 0 ]]
