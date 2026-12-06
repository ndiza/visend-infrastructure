#!/usr/bin/env bash
# Tests shell (sans bats, non installé) pour backup-db.sh / restore-db.sh (plan de test B3).
#
# Isolation : "docker" est remplacé par tests/helpers/docker (sur le PATH), qui simule un
# conteneur
# Postgres factice (pg_dump/pg_restore/echo $POSTGRES_DB). C'est la seule dépendance externe
# mockée ; la logique testée (couverture media/private_media, chiffrement, rotation, copie
# distante, confirmation de restauration) est celle des scripts réels, exécutés sans
# modification.
#
# Hypothèses d'interface (H6, le correctif n'existe pas encore) :
#   - BACKUP_ENCRYPTION_PASSPHRASE : clé de chiffrement de la sauvegarde (obligatoire sauf
#     BACKUP_ALLOW_PLAINTEXT=1, lue dans l'environnement sinon dans .env).
#   - BACKUP_RETENTION_COUNT       : nombre de sauvegardes à garder (rotation).
#   - BACKUP_REMOTE_DIR            : destination de copie hors serveur (vide = pas de copie).
#   - BACKUP_ALLOW_PLAINTEXT       : "1" pour autoriser une sauvegarde sans passphrase (tests/local).
# Si le correctif retenu utilise d'autres noms, mettre à jour ces variables suffit.
#
# Usage : ./tests/test_backup_restore.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPERS="${REPO_ROOT}/tests/helpers"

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

# Prépare un faux dépôt (scripts + données de test) isolé par test.
make_sandbox() {
  local dir
  dir=$(mktemp -d)
  mkdir -p "$dir/scripts/lib" "$dir/media/produits" "$dir/private_media/cni" "$dir/backups"
  cp "$REPO_ROOT/scripts/backup-db.sh" "$dir/scripts/"
  cp "$REPO_ROOT/scripts/restore-db.sh" "$dir/scripts/"
  cp "$REPO_ROOT/scripts/lib/env.sh" "$dir/scripts/lib/"
  echo "photo de test" > "$dir/media/produits/photo.jpg"
  echo "cni de test" > "$dir/private_media/cni/piece.png"
  chmod +x "$dir/scripts/"*.sh
  echo "$dir"
}

# BACKUP_ALLOW_PLAINTEXT=1 : ces tests portent sur la couverture/rotation/copie, pas sur le
# chiffrement (déjà couvert par B3-02/B3-09/B3-10) ; ils n'ont pas besoin d'une passphrase.
run_backup() {
  local dir=$1
  (cd "$dir" && PATH="$HELPERS:$PATH" env -i PATH="$HELPERS:$PATH" HOME="$HOME" \
    BACKUP_ALLOW_PLAINTEXT=1 \
    bash scripts/backup-db.sh)
}

# B3-01 : la sauvegarde couvre la base ET les fichiers media/private_media.
test_B3_01() {
  local dir; dir=$(make_sandbox)
  run_backup "$dir" >/tmp/b3_01.log 2>&1
  local ok=1
  # On accepte toute archive (dump, tar.gz, etc.) produite dans backups/ qui, une fois
  # inspectée, référence les deux fichiers de test de media/ et private_media/.
  shopt -s nullglob
  for f in "$dir"/backups/*; do
    if tar -tzf "$f" 2>/dev/null | grep -q "photo.jpg" && \
       tar -tzf "$f" 2>/dev/null | grep -q "piece.png"; then
      ok=0
    fi
  done
  shopt -u nullglob
  rm -rf "$dir"
  report B3-01 "$ok" "l'archive de sauvegarde contient media/ ET private_media/"
}

# B3-02 : la sauvegarde est chiffrée quand une clé de test est configurée.
test_B3_02() {
  local dir; dir=$(make_sandbox)
  (cd "$dir" && PATH="$HELPERS:$PATH" env -i PATH="$HELPERS:$PATH" HOME="$HOME" \
    BACKUP_ENCRYPTION_PASSPHRASE="phrase-de-test-123" \
    bash scripts/backup-db.sh) >/tmp/b3_02.log 2>&1
  local ok=1
  shopt -s nullglob
  for f in "$dir"/backups/*.dump; do
    # Un dump en clair commence par la signature personnalisée pg_dump ("PGDMP") ou, ici,
    # par notre faux contenu "FAKE-PGDUMP". Un fichier chiffré ne doit pas montrer ce motif.
    if ! grep -aq "FAKE-PGDUMP" "$f" 2>/dev/null; then
      ok=0
    fi
  done
  shopt -u nullglob
  rm -rf "$dir"
  report B3-02 "$ok" "le fichier de sauvegarde n'est pas lisible en clair avec une clé configurée"
}

# B3-03 : rotation locale, seules les N copies les plus récentes restent.
test_B3_03() {
  local dir; dir=$(make_sandbox)
  for _ in 1 2 3 4 5; do
    (cd "$dir" && PATH="$HELPERS:$PATH" env -i PATH="$HELPERS:$PATH" HOME="$HOME" \
      BACKUP_RETENTION_COUNT=3 BACKUP_ALLOW_PLAINTEXT=1 \
      bash scripts/backup-db.sh) >/tmp/b3_03.log 2>&1
    sleep 1 # garantit des horodatages distincts (le nom de fichier est à la seconde)
  done
  local count
  count=$(find "$dir/backups" -maxdepth 1 -name '*.dump' | wc -l)
  local ok=1
  [[ "$count" -le 3 ]] && ok=0
  rm -rf "$dir"
  report B3-03 "$ok" "au plus 3 sauvegardes restent après 5 passages (compté: ${count})"
}

# B3-04 : copie hors serveur optionnelle, destination vide par défaut (non-régression attendue).
test_B3_04() {
  local dir; dir=$(make_sandbox)
  run_backup "$dir" >/tmp/b3_04.log 2>&1
  local rc=$?
  local ok=1
  [[ "$rc" -eq 0 ]] && ok=0
  rm -rf "$dir"
  report B3-04 "$ok" "la sauvegarde réussit sans destination distante configurée (code sortie ${rc})"
}

# B3-05 : copie hors serveur quand une destination est configurée.
test_B3_05() {
  local dir; dir=$(make_sandbox)
  local remote; remote=$(mktemp -d)
  (cd "$dir" && PATH="$HELPERS:$PATH" env -i PATH="$HELPERS:$PATH" HOME="$HOME" \
    BACKUP_REMOTE_DIR="$remote" BACKUP_ALLOW_PLAINTEXT=1 \
    bash scripts/backup-db.sh) >/tmp/b3_05.log 2>&1
  local ok=1
  if find "$remote" -maxdepth 1 -name '*.dump' 2>/dev/null | grep -q .; then
    ok=0
  fi
  rm -rf "$dir" "$remote"
  report B3-05 "$ok" "une copie apparaît dans la destination distante configurée"
}

# B3-07 : non-régression, le script échoue explicitement sur un dump illisible.
test_B3_07() {
  local dir; dir=$(make_sandbox)
  # Fake docker renvoie un dump vide si pg_dump échoue : on simule en vidant la sortie via
  # une variante du stub qui force pg_restore --list à échouer (entrée vide).
  cat > "$dir/scripts/force-empty-dump-docker" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "compose" && "$2" == "exec" ]]; then
  shift 3
  [[ "${1:-}" == "db" ]] && shift
  cmd="$*"
  case "$cmd" in
    *pg_dump*) printf '' ;;  # dump vide : simule une base corrompue/un échec
    *pg_restore*--list*) cat >/dev/null; exit 1 ;;
    *'echo "$POSTGRES_DB"'*) echo "visend_test_db" ;;
    *) exit 99 ;;
  esac
  exit 0
fi
exit 99
EOF
  chmod +x "$dir/scripts/force-empty-dump-docker"
  mkdir -p "$dir/binoverride"
  ln -sf "$dir/scripts/force-empty-dump-docker" "$dir/binoverride/docker"
  # PATH garde le PATH système (en plus du dossier de substitution, prioritaire) : sinon "env -i"
  # ne retrouve plus "bash" lui-même et le test "réussirait" sans jamais exécuter le script.
  (cd "$dir" && PATH="$dir/binoverride:$PATH" env -i PATH="$dir/binoverride:$PATH" HOME="$HOME" \
    BACKUP_ALLOW_PLAINTEXT=1 bash scripts/backup-db.sh) \
    >/tmp/b3_07.log 2>&1
  local rc=$?
  local ok=1
  [[ "$rc" -ne 0 ]] && ok=0
  rm -rf "$dir"
  report B3-07 "$ok" "le script échoue explicitement (code non nul) sur un dump illisible"
}

# B3-08 : non-régression, confirmation destructive de restauration refuse un nom incorrect.
test_B3_08() {
  local dir; dir=$(make_sandbox)
  echo "FAKE-PGDUMP-contenu" > "$dir/backups/visend-db-test.dump"
  (cd "$dir" && PATH="$HELPERS:$PATH" env -i PATH="$HELPERS:$PATH" HOME="$HOME" \
    CONFIRM="mauvais_nom_de_base" \
    bash scripts/restore-db.sh backups/visend-db-test.dump) >/tmp/b3_08.log 2>&1
  local rc=$?
  local ok=1
  [[ "$rc" -ne 0 ]] && ok=0
  rm -rf "$dir"
  report B3-08 "$ok" "la restauration est annulée avec une confirmation incorrecte (code ${rc})"
}

# B3-09 : la passphrase lue depuis .env (pas l'environnement) suffit à chiffrer.
test_B3_09() {
  local dir; dir=$(make_sandbox)
  echo 'BACKUP_ENCRYPTION_PASSPHRASE=phrase-depuis-dotenv' > "$dir/.env"
  (cd "$dir" && PATH="$HELPERS:$PATH" env -i PATH="$HELPERS:$PATH" HOME="$HOME" \
    bash scripts/backup-db.sh) >/tmp/b3_09.log 2>&1
  local rc=$?
  local ok=1
  if [[ "$rc" -eq 0 ]]; then
    shopt -s nullglob
    local found=0
    for f in "$dir"/backups/*.dump; do
      grep -aq "FAKE-PGDUMP" "$f" 2>/dev/null || found=1
    done
    shopt -u nullglob
    [[ "$found" -eq 1 ]] && ok=0
  fi
  rm -rf "$dir"
  report B3-09 "$ok" "passphrase lue depuis .env (pas l'environnement) → sauvegarde chiffrée (code ${rc})"
}

# B3-10 : sans passphrase ni BACKUP_ALLOW_PLAINTEXT (ni environnement, ni .env), échec explicite.
test_B3_10() {
  local dir; dir=$(make_sandbox)
  (cd "$dir" && PATH="$HELPERS:$PATH" env -i PATH="$HELPERS:$PATH" HOME="$HOME" \
    bash scripts/backup-db.sh) >/tmp/b3_10.log 2>&1
  local rc=$?
  local ok=1
  [[ "$rc" -ne 0 ]] && ok=0
  rm -rf "$dir"
  report B3-10 "$ok" "sauvegarde refusée explicitement sans passphrase ni BACKUP_ALLOW_PLAINTEXT (code ${rc})"
}

# B3-11 : l'échec de l'archivage media/private_media annule toute la sauvegarde (pas de dump
# partiel écrit, pas de rotation déclenchée).
test_B3_11() {
  local dir; dir=$(make_sandbox)
  cat > "$dir/scripts/force-backend-tar-failure-docker" <<EOF
#!/usr/bin/env bash
set -uo pipefail
case " \$* " in
  *" exec "*" backend "*)
    echo "fake-docker: panne simulée de tar (backend)" >&2
    exit 1
    ;;
esac
exec "$HELPERS/docker" "\$@"
EOF
  chmod +x "$dir/scripts/force-backend-tar-failure-docker"
  mkdir -p "$dir/binoverride2"
  ln -sf "$dir/scripts/force-backend-tar-failure-docker" "$dir/binoverride2/docker"
  (cd "$dir" && PATH="$dir/binoverride2:$PATH" env -i PATH="$dir/binoverride2:$PATH" HOME="$HOME" \
    BACKUP_ALLOW_PLAINTEXT=1 bash scripts/backup-db.sh) >/tmp/b3_11.log 2>&1
  local rc=$?
  local count
  count=$(find "$dir/backups" -maxdepth 1 -name '*.dump' 2>/dev/null | wc -l)
  local ok=1
  [[ "$rc" -ne 0 && "$count" -eq 0 ]] && ok=0
  rm -rf "$dir"
  report B3-11 "$ok" "l'échec de l'archivage media/private_media annule toute la sauvegarde (code ${rc}, dumps écrits : ${count})"
}

# B3-12 : restauration complète (base + fichiers) sans jamais appeler "rm -rf" sur le point de
# montage (refusé par le faux docker, voir tests/helpers/docker) ; l'état restauré correspond à
# l'état sauvegardé, pas à l'état local modifié après la sauvegarde.
test_B3_12() {
  local dir; dir=$(make_sandbox)
  run_backup "$dir" >/tmp/b3_12_backup.log 2>&1
  local backup_rc=$?
  echo "parasite" > "$dir/media/produits/parasite.txt"
  rm -f "$dir/private_media/cni/piece.png"
  local dump; dump=$(cd "$dir" && ls backups/visend-db-*.dump 2>/dev/null | head -1)
  local ok=1
  if [[ -n "$dump" ]]; then
    (cd "$dir" && PATH="$HELPERS:$PATH" env -i PATH="$HELPERS:$PATH" HOME="$HOME" \
      CONFIRM="visend_test_db" \
      bash scripts/restore-db.sh "$dump") >/tmp/b3_12_restore.log 2>&1
    local restore_rc=$?
    if [[ "$backup_rc" -eq 0 && "$restore_rc" -eq 0 \
          && -f "$dir/private_media/cni/piece.png" \
          && ! -f "$dir/media/produits/parasite.txt" ]]; then
      ok=0
    fi
  fi
  rm -rf "$dir"
  report B3-12 "$ok" "restauration complète media/private_media sans rm -rf du point de montage"
}

test_B3_01
test_B3_02
test_B3_03
test_B3_04
test_B3_05
test_B3_07
test_B3_08
test_B3_09
test_B3_10
test_B3_11
test_B3_12

echo "---"
echo "${pass_count} test(s) OK, ${fail_count} test(s) en échec."
[[ "$fail_count" -eq 0 ]]
