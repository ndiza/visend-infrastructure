#!/usr/bin/env bash
# Lance tous les tests shell du plan de test (B3, B4, B5). Pas de framework bats (absent de
# l'environnement) : chaque fichier est un script autonome qui affiche PASS/FAIL par ID de cas
# de test et se termine en échec (code non nul) si au moins un cas échoue.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

status=0
for f in test_env_lib.sh test_backup_restore.sh test_healthcheck.sh test_nginx_rate_limit.sh; do
  echo "=== ${f} ==="
  ./"${f}" || status=1
  echo
done
exit "$status"
