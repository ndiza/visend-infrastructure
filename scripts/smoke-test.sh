#!/usr/bin/env bash
# Test de fumée de la pile démarrée (make up). Ne modifie aucune donnée.
set -euo pipefail
cd "$(dirname "$0")/.."

port=$(grep -E '^HTTP_PORT=' .env 2>/dev/null | cut -d= -f2 || true)
base="http://localhost:${port:-8080}"
failures=0

check() {
  local label=$1; shift
  if "$@"; then echo "  OK   ${label}"; else echo "  ÉCHEC ${label}"; failures=$((failures + 1)); fi
}

status_of() { curl -s -o /dev/null -w '%{http_code}' "$1"; }

echo "Test de fumée sur ${base}"
check "/healthz répond 200 et status=ok" \
  bash -c "curl -fsS '${base}/healthz' | grep -q '\"status\": *\"ok\"'"
check "/ sert l'application React" \
  bash -c "curl -fsS '${base}/' | grep -q '<div id=\"root\">'"
check "route applicative inconnue → index.html (SPA)" \
  bash -c "curl -fsS '${base}/app/route-test' | grep -q '<div id=\"root\">'"
check "route d'API inconnue → 404" test "$(status_of "${base}/api/v1/route-inexistante")" = "404"
check "en-tête X-Request-ID présent" bash -c "curl -s -D - -o /dev/null '${base}/healthz' | grep -qi '^x-request-id:'"
check "en-tête Content-Security-Policy présent" bash -c "curl -s -D - -o /dev/null '${base}/' | grep -qi '^content-security-policy:'"
check "en-tête X-Frame-Options: DENY" bash -c "curl -s -D - -o /dev/null '${base}/' | grep -qi '^x-frame-options: *DENY'"
check "version de Nginx masquée" bash -c "! curl -s -D - -o /dev/null '${base}/' | grep -qi '^server: nginx/'"

if (( failures > 0 )); then
  echo "${failures} vérification(s) en échec." >&2
  exit 1
fi
echo "Toutes les vérifications sont passées."
