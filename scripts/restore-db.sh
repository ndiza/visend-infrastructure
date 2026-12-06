#!/usr/bin/env bash
# Restaure une sauvegarde produite par backup-db.sh (base + fichiers media/private_media,
# chiffrée ou non). OPÉRATION DESTRUCTIVE : elle remplace le contenu actuel de la base et des
# volumes media/private_media. Confirmation obligatoire (saisie interactive ou
# CONFIRM=<nom de la base>).
#
# Usage : scripts/restore-db.sh backups/visend-db-AAAAMMJJTHHMMSSZ.dump
# Variable BACKUP_ENCRYPTION_PASSPHRASE (environnement, sinon .env) si la sauvegarde est chiffrée.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/env.sh
source "$SCRIPT_DIR/lib/env.sh"
cd "$SCRIPT_DIR/.."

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

passphrase=$(env_var BACKUP_ENCRYPTION_PASSPHRASE "")
tmp_dump=$(mktemp)
tmp_files=$(mktemp)
tmp_err=$(mktemp)
cleanup() { rm -f "$tmp_dump" "$tmp_files" "$tmp_err"; }
trap cleanup EXIT

# Déchiffre si le fichier est un message GPG symétrique (sinon utilisé tel quel).
decrypt_or_copy() {
  local src=$1 dest=$2
  if gpg --batch -d --list-only "$src" >/dev/null 2>&1; then
    if [[ -z "$passphrase" ]]; then
      echo "ERREUR : ${src} est chiffré, mais BACKUP_ENCRYPTION_PASSPHRASE n'est définie ni dans l'environnement ni dans .env." >&2
      exit 1
    fi
    gpg --batch --yes --pinentry-mode loopback --passphrase-fd 3 --no-symkey-cache \
      -d -o "$dest" "$src" 3<<<"$passphrase"
  else
    cp "$src" "$dest"
  fi
}

decrypt_or_copy "$file" "$tmp_dump"

# Fichiers (media/private_media), si une archive correspondante existe pour ce même horodatage.
files_archive=${file/visend-db-/visend-files-}
files_archive=${files_archive%.dump}.tar.gz
has_files=0
if [[ -f "$files_archive" ]]; then
  decrypt_or_copy "$files_archive" "$tmp_files"
  # Contrôle d'intégrité de l'archive de fichiers AVANT de toucher au conteneur backend : une
  # archive invalide ne doit jamais entraîner la suppression des fichiers actuels sans remplacement.
  if ! tar tzf "$tmp_files" > "$tmp_err" 2>&1; then
    echo "ERREUR : l'archive de fichiers ${files_archive} est illisible, restauration annulée avant toute suppression : $(cat "$tmp_err")" >&2
    exit 1
  fi
  has_files=1
fi

docker compose stop backend
docker compose exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner --single-transaction' < "$tmp_dump"

# Fichiers (media/private_media) : restaurés DANS le conteneur backend (volumes Docker nommés),
# via "docker compose exec". Ceci exige le conteneur backend démarré ("docker compose exec" ne
# fonctionne pas sur un conteneur arrêté) : impossible, avec l'interface déjà autorisée
# (docker compose exec/stop/start, pas "docker run"), de restaurer les fichiers AVANT de redémarrer
# le backend. Fenêtre de risque acceptée : le backend redémarre avec l'ancien contenu média
# pendant quelques secondes, le temps de l'exec qui suit — aucune requête ne doit lui être
# routée avant la fin de ce script et de smoke-test.sh.
docker compose start backend

if [[ "$has_files" -eq 1 ]]; then
  # "/app/media" et "/app/private_media" sont des points de montage (volumes Docker nommés) :
  # "rm -rf /app/media" échoue ("Device or resource busy", le dossier racine du volume ne peut
  # pas être supprimé). On vide seulement le CONTENU avec "find -mindepth 1 -delete", on
  # extrait, puis on rend les fichiers à l'utilisateur "app". "-u root" : nécessaire si "app"
  # n'a pas le droit d'écrire sur le dossier parent.
  if docker compose exec -T -u root backend sh -c '
      set -e
      find /app/media /app/private_media -mindepth 1 -delete
      tar xzf - -C /
      chown -R app:app /app/media /app/private_media
    ' < "$tmp_files"; then
    echo "Fichiers media/ et private_media/ restaurés depuis ${files_archive}."
  else
    echo "ERREUR : la restauration des fichiers media/private_media a échoué." >&2
    exit 1
  fi
else
  echo "ATTENTION : pas d'archive de fichiers (${files_archive}) pour cet horodatage, media/private_media non restaurés." >&2
fi

echo "Restauration terminée. Lancez ./scripts/smoke-test.sh pour vérifier."
