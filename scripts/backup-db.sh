#!/usr/bin/env bash
# Sauvegarde PostgreSQL au format custom dans backups/, avec contrôle d'intégrité et empreinte SHA-256.
# Les sauvegardes contiennent des données privées : ne jamais les versionner ni les partager.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p backups
chmod 700 backups
timestamp=$(date -u +%Y%m%dT%H%M%SZ)
output="backups/visend-db-${timestamp}.dump"

umask 077
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom --no-owner' > "$output"

# Contrôle : l'archive doit être lisible par pg_restore.
if ! docker compose exec -T db pg_restore --list < "$output" > /dev/null; then
  echo "ERREUR : la sauvegarde ${output} est illisible." >&2
  exit 1
fi

sha256sum "$output" > "${output}.sha256"
echo "Sauvegarde OK : ${output} ($(du -h "$output" | cut -f1))"
