#!/usr/bin/env bash
# Restaure une sauvegarde produite par backup-db.sh. OPÉRATION DESTRUCTIVE : elle remplace le
# contenu actuel de la base. Confirmation obligatoire (saisie interactive ou CONFIRM=<nom de la base>).
set -euo pipefail
cd "$(dirname "$0")/.."

file=${1:-}
if [[ -z "$file" || ! -f "$file" ]]; then
  echo "Usage : $0 backups/visend-db-AAAAMMJJTHHMMSSZ.dump" >&2
  exit 1
fi

if [[ -f "${file}.sha256" ]]; then
  sha256sum --check --quiet "${file}.sha256"
  echo "Empreinte SHA-256 vérifiée."
else
  echo "ATTENTION : pas d'empreinte ${file}.sha256, intégrité non vérifiée."
fi

db_name=$(docker compose exec -T db sh -c 'echo "$POSTGRES_DB"' | tr -d '\r')
echo "La base « ${db_name} » va être REMPLACÉE par ${file}."
confirm=${CONFIRM:-}
if [[ -z "$confirm" ]]; then
  read -r -p "Tapez le nom de la base pour confirmer : " confirm
fi
if [[ "$confirm" != "$db_name" ]]; then
  echo "Confirmation incorrecte, restauration annulée." >&2
  exit 1
fi

docker compose stop backend
docker compose exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner --single-transaction' < "$file"
docker compose start backend
echo "Restauration terminée. Lancez ./scripts/smoke-test.sh pour vérifier."
