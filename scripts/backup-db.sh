#!/usr/bin/env bash
# Sauvegarde quotidienne de VISEND (plan de test B3, audit du 03/12/2026) :
#   - base PostgreSQL (format custom, intégrité vérifiée par pg_restore --list) ;
#   - fichiers media/ et private_media/ (photos produits, pièces d'identité des vendeurs),
#     lus DANS le conteneur backend (volumes Docker nommés) via "docker compose exec" ;
#   - chiffrement symétrique (GPG/AES-256), obligatoire par défaut (voir BACKUP_ALLOW_PLAINTEXT) ;
#   - rotation locale (ne garde que les N sauvegardes les plus récentes) ;
#   - copie optionnelle vers une destination distante (vide par défaut = aucune copie).
#
# Variables (voir .env.example) — lues dans l'environnement du processus en priorité, sinon
# dans le .env du dépôt (analyse ligne à ligne contrôlée, jamais de `source .env`) :
#   BACKUP_ENCRYPTION_PASSPHRASE : passphrase de chiffrement. Vide = sauvegarde refusée, sauf
#                                  BACKUP_ALLOW_PLAINTEXT=1 (usage local explicite uniquement).
#   BACKUP_RETENTION_COUNT       : nombre de sauvegardes datées à garder localement.
#   BACKUP_REMOTE_DIR            : destination de copie hors serveur (répertoire monté,
#                                  ex. un point de montage SFTP/S3FS). Vide = pas de copie.
#   BACKUP_ALLOW_PLAINTEXT       : "1" pour autoriser une sauvegarde non chiffrée (local
#                                  uniquement ; jamais en production).
#
# PROPOSITION — NON VALIDÉE : la fréquence (quotidienne, via cron, voir deploy/cron.example)
# et la valeur par défaut de BACKUP_RETENTION_COUNT (14) sont des choix provisoires. Le RPO/RTO
# cible n'est pas fixé (question ouverte au fondateur, voir pending-decisions.md) ; ajuster ces
# deux variables dans .env une fois la décision prise.
#
# Les sauvegardes contiennent des données privées : ne jamais les versionner ni les partager.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/env.sh
source "$SCRIPT_DIR/lib/env.sh"
cd "$SCRIPT_DIR/.."

mkdir -p backups
chmod 700 backups
umask 077

timestamp=$(date -u +%Y%m%dT%H%M%SZ)
db_dump="backups/visend-db-${timestamp}.dump"
files_archive="backups/visend-files-${timestamp}.tar.gz"

passphrase=$(env_var BACKUP_ENCRYPTION_PASSPHRASE "")
retention=$(env_var BACKUP_RETENTION_COUNT "14")
remote_dir=$(env_var BACKUP_REMOTE_DIR "")
allow_plaintext=$(env_var BACKUP_ALLOW_PLAINTEXT "0")

if [[ -z "$passphrase" && "$allow_plaintext" != "1" ]]; then
  echo "ERREUR : BACKUP_ENCRYPTION_PASSPHRASE n'est pas définie (ni dans l'environnement, ni dans .env)." >&2
  echo "Sauvegarde refusée pour éviter une sauvegarde en clair. Définissez-la, ou BACKUP_ALLOW_PLAINTEXT=1 pour un usage local explicite (jamais en production)." >&2
  exit 1
fi

tmp_dump=$(mktemp)
tmp_files=$(mktemp)
tmp_err=$(mktemp)
cleanup() { rm -f "$tmp_dump" "$tmp_files" "$tmp_err"; }
trap cleanup EXIT

# 1. Dump PostgreSQL vers un fichier temporaire en clair.
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom --no-owner' > "$tmp_dump"

# 2. Contrôle d'intégrité AVANT tout chiffrement/archivage : l'archive doit être lisible.
if ! docker compose exec -T db pg_restore --list < "$tmp_dump" > /dev/null; then
  echo "ERREUR : le dump de base est illisible (pg_restore --list a échoué), sauvegarde annulée." >&2
  exit 1
fi

# 3. Archive de media/ et private_media/ : lus DANS le conteneur backend (volumes Docker nommés,
#    pas de bind mount), via "docker compose exec" — la seule interface déjà autorisée pour
#    toucher ces fichiers. /app/media et /app/private_media existent toujours dans l'image
#    (créés au build, voir visend-backend/Dockerfile). Un échec ici annule toute la sauvegarde
#    (pas d'archive partielle, pas de rotation) : les fichiers sont aussi importants que la base.
if ! docker compose exec -T backend tar czf - -C / app/media app/private_media > "$tmp_files" 2>"$tmp_err"; then
  echo "ERREUR : l'archivage de media/private_media depuis le conteneur backend a échoué : $(cat "$tmp_err")" >&2
  exit 1
fi

# Contrôle d'intégrité de l'archive de fichiers, avant chiffrement (même logique que pour la base).
if ! tar tzf "$tmp_files" > "$tmp_err" 2>&1; then
  echo "ERREUR : l'archive de fichiers générée est invalide, sauvegarde annulée : $(cat "$tmp_err")" >&2
  exit 1
fi

# 4. Chiffrement symétrique (GPG, AES-256) — sauf BACKUP_ALLOW_PLAINTEXT=1 sans passphrase.
encrypt_to() {
  local src=$1 dest=$2
  gpg --batch --yes --pinentry-mode loopback --passphrase-fd 3 --no-symkey-cache \
    --symmetric --cipher-algo AES256 -o "$dest" "$src" 3<<<"$passphrase"
}

if [[ -n "$passphrase" ]]; then
  encrypt_to "$tmp_dump" "$db_dump"
  encrypt_to "$tmp_files" "$files_archive"
else
  cp "$tmp_dump" "$db_dump"
  cp "$tmp_files" "$files_archive"
fi

sha256sum "$db_dump" > "${db_dump}.sha256"
sha256sum "$files_archive" > "${files_archive}.sha256"

echo "Sauvegarde OK : ${db_dump} ($(du -h "$db_dump" | cut -f1))"
echo "Sauvegarde OK : ${files_archive} ($(du -h "$files_archive" | cut -f1))"

# 5. Rotation locale : ne garde que les $retention sauvegardes de base les plus récentes
#    (et les fichiers associés : .sha256, archive de fichiers, empreinte de l'archive).
if [[ "$retention" =~ ^[0-9]+$ ]] && (( retention > 0 )); then
  mapfile -t old_dumps < <(ls -1t backups/visend-db-*.dump 2>/dev/null | tail -n "+$((retention + 1))")
  for old in "${old_dumps[@]:-}"; do
    [[ -z "$old" ]] && continue
    ts=$(basename "$old" .dump)
    ts=${ts#visend-db-}
    rm -f "$old" "${old}.sha256" "backups/visend-files-${ts}.tar.gz" "backups/visend-files-${ts}.tar.gz.sha256"
    echo "Rotation : suppression de la sauvegarde ${ts}."
  done
fi

# 6. Copie optionnelle hors serveur (vide par défaut = aucune tentative, aucune erreur réseau).
if [[ -n "$remote_dir" ]]; then
  if mkdir -p "$remote_dir" 2>/dev/null; then
    if cp -p "$db_dump" "${db_dump}.sha256" "$remote_dir/" 2>/dev/null; then
      echo "Copie distante OK : ${db_dump} → ${remote_dir}"
    else
      echo "ATTENTION : copie distante de ${db_dump} vers ${remote_dir} a échoué." >&2
    fi
    if cp -p "$files_archive" "${files_archive}.sha256" "$remote_dir/" 2>/dev/null; then
      echo "Copie distante OK : ${files_archive} → ${remote_dir}"
    else
      echo "ATTENTION : copie distante de ${files_archive} vers ${remote_dir} a échoué." >&2
    fi
  else
    echo "ATTENTION : destination distante ${remote_dir} inaccessible, sauvegarde restée locale." >&2
  fi
fi
