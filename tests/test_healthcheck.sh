#!/usr/bin/env bash
# Tests shell pour le script de surveillance locale (plan de test B4).
# Le script n'existe pas encore : ces tests échouent aujourd'hui ("No such file or directory"),
# ce qui est le résultat attendu avant correctif (H7 : seul le script local est testé ici,
# pas la sonde externe réelle).
#
# Hypothèses d'interface (le correctif n'existe pas encore, à ajuster si différent) :
#   scripts/healthcheck.sh [--url <URL /healthz>] [--disk-threshold <pourcentage>]
#   Code de sortie non nul en cas d'échec (service down ou seuil disque dépassé).
#
# Usage : ./tests/test_healthcheck.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/healthcheck.sh"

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

require_script() {
  if [[ ! -x "$SCRIPT" ]]; then
    return 1
  fi
  return 0
}

# Petit serveur HTTP de test (python) pour simuler /healthz, sain ou en échec.
# Port choisi dynamiquement par l'OS (bind sur le port 0) et SO_REUSEADDR activé : évite les
# échecs intermittents liés à un port fixe encore en TIME_WAIT d'un test précédent. Le script
# écrit "PORT=<port>" sur sa sortie standard une fois prêt ; on le lit avant d'interroger l'URL.
start_fake_server() {
  local status_code=$1 ready_file
  ready_file=$(mktemp)
  python3 - "$status_code" "$ready_file" >/tmp/healthcheck_fake_server_$$.log 2>&1 <<'PY' &
import http.server, socketserver, sys
code = int(sys.argv[1]); ready_file = sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"status": "ok"}' if code == 200 else b'{"status": "down"}')
    def log_message(self, *a): pass
class S(socketserver.TCPServer):
    allow_reuse_address = True
with S(("127.0.0.1", 0), H) as httpd:
    with open(ready_file, "w") as f:
        f.write(str(httpd.server_address[1]))
    httpd.serve_forever()
PY
  local pid=$!
  local port=""
  for _ in $(seq 1 50); do
    port=$(cat "$ready_file" 2>/dev/null)
    [[ -n "$port" ]] && break
    sleep 0.1
  done
  rm -f "$ready_file"
  echo "${pid} ${port}"
}

# B4-01 : alerte quand /healthz répond en erreur.
test_B4_01() {
  if ! require_script; then
    report B4-01 1 "scripts/healthcheck.sh est absent (pas encore implémenté)"
    return
  fi
  local pid port; read -r pid port < <(start_fake_server 503)
  "$SCRIPT" --url "http://127.0.0.1:${port}/healthz" --disk-threshold 100 >/tmp/b4_01.log 2>&1
  local rc=$?
  kill "$pid" 2>/dev/null
  local ok=1
  [[ "$rc" -ne 0 ]] && ok=0
  report B4-01 "$ok" "le script signale l'échec quand /healthz répond en erreur (code ${rc})"
}

# B4-02 : pas d'alerte quand /healthz répond correctement.
test_B4_02() {
  if ! require_script; then
    report B4-02 1 "scripts/healthcheck.sh est absent (pas encore implémenté)"
    return
  fi
  local pid port; read -r pid port < <(start_fake_server 200)
  "$SCRIPT" --url "http://127.0.0.1:${port}/healthz" --disk-threshold 100 >/tmp/b4_02.log 2>&1
  local rc=$?
  kill "$pid" 2>/dev/null
  local ok=1
  [[ "$rc" -eq 0 ]] && ok=0
  report B4-02 "$ok" "le script réussit quand /healthz répond correctement (code ${rc})"
}

# B4-03 : alerte quand le disque dépasse le seuil configuré (seuil de test très bas : 1 %).
test_B4_03() {
  if ! require_script; then
    report B4-03 1 "scripts/healthcheck.sh est absent (pas encore implémenté)"
    return
  fi
  local pid port; read -r pid port < <(start_fake_server 200)
  "$SCRIPT" --url "http://127.0.0.1:${port}/healthz" --disk-threshold 1 >/tmp/b4_03.log 2>&1
  local rc=$?
  kill "$pid" 2>/dev/null
  local ok=1
  [[ "$rc" -ne 0 ]] && ok=0
  report B4-03 "$ok" "le script signale un dépassement avec un seuil disque de test à 1 % (code ${rc})"
}

# B4-04 : pas d'alerte sous un seuil réaliste (90 %) sur un disque local non plein.
test_B4_04() {
  if ! require_script; then
    report B4-04 1 "scripts/healthcheck.sh est absent (pas encore implémenté)"
    return
  fi
  local pid port; read -r pid port < <(start_fake_server 200)
  "$SCRIPT" --url "http://127.0.0.1:${port}/healthz" --disk-threshold 90 >/tmp/b4_04.log 2>&1
  local rc=$?
  kill "$pid" 2>/dev/null
  local ok=1
  [[ "$rc" -eq 0 ]] && ok=0
  report B4-04 "$ok" "le script réussit sous le seuil disque réaliste (code ${rc})"
}

# B4-05 : le script fonctionne sans dépendance externe (pas d'appel réseau hors la cible locale).
test_B4_05() {
  if ! require_script; then
    report B4-05 1 "scripts/healthcheck.sh est absent (pas encore implémenté)"
    return
  fi
  local pid port; read -r pid port < <(start_fake_server 200)
  # HTTP_PROXY pointant vers une adresse injoignable : si le script dépendait d'Internet ou
  # d'un outil non présent localement, il échouerait ici avec une erreur de dépendance.
  env http_proxy="http://10.255.255.1:9" https_proxy="http://10.255.255.1:9" \
    "$SCRIPT" --url "http://127.0.0.1:${port}/healthz" --disk-threshold 90 >/tmp/b4_05.log 2>&1
  local rc=$?
  kill "$pid" 2>/dev/null
  local ok=1
  [[ "$rc" -eq 0 ]] && ok=0
  report B4-05 "$ok" "le script s'exécute sans erreur de dépendance externe (code ${rc})"
}

# B4-06 : seuil disque invalide (non numérique) refusé avant tout calcul, code de sortie 2.
test_B4_06() {
  if ! require_script; then
    report B4-06 1 "scripts/healthcheck.sh est absent (pas encore implémenté)"
    return
  fi
  local pid port; read -r pid port < <(start_fake_server 200)
  "$SCRIPT" --url "http://127.0.0.1:${port}/healthz" --disk-threshold "abc" >/tmp/b4_06.log 2>&1
  local rc=$?
  kill "$pid" 2>/dev/null
  local ok=1
  [[ "$rc" -eq 2 ]] && ok=0
  report B4-06 "$ok" "seuil disque invalide refusé avant calcul (code ${rc}, attendu 2)"
}

test_B4_01
test_B4_02
test_B4_03
test_B4_04
test_B4_05
test_B4_06

echo "---"
echo "${pass_count} test(s) OK, ${fail_count} test(s) en échec."
[[ "$fail_count" -eq 0 ]]
