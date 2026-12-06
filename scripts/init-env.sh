#!/usr/bin/env bash
# Crée .env à partir de .env.example en remplaçant chaque CHANGE_ME_* par une valeur aléatoire.
# Refuse d'écraser un .env existant.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -e .env ]]; then
  echo "ERREUR : .env existe déjà. Supprimez-le vous-même si vous voulez le régénérer." >&2
  exit 1
fi

random_value() { head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'; }

umask 077
cp .env.example .env
while grep -q 'CHANGE_ME_[A-Z_]*' .env; do
  placeholder=$(grep -o 'CHANGE_ME_[A-Z_]*' .env | head -n1)
  sed -i "s/${placeholder}/$(random_value)/" .env
done
chmod 600 .env
echo ".env créé (permissions 600). Il ne doit jamais être versionné."
