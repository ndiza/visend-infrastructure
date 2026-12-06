#!/usr/bin/env bash
# Lecture contrôlée d'une variable depuis le fichier .env du dépôt — jamais de `source .env`
# (qui exécuterait n'importe quelle ligne comme du shell) : analyse ligne à ligne, une seule
# variable à la fois, valeur extraite sans interprétation.
#
# Priorité : une variable déjà exportée dans l'environnement du processus l'emporte toujours
# sur la valeur lue dans .env (utile pour les tests : `env -i VAR=... bash script.sh`).
#
# Usage : à sourcer (`source "$(dirname "$0")/lib/env.sh"`) puis `valeur=$(env_var NOM_VAR "défaut")`.
# ENV_FILE (variable) : chemin du fichier .env à lire ; par défaut ".env" (répertoire courant).
#
# Limite connue (analyse volontairement simple, pas un vrai analyseur de .env) : un commentaire
# en fin de ligne (ex. `CLE=valeur # commentaire`) fait partie de la valeur — il n'existe pas de
# notion de commentaire en fin de ligne ici. Mettre chaque variable seule sur sa ligne, sans rien
# après la valeur.

_env_file_value() {
  local key=$1 file="${ENV_FILE:-.env}"
  [[ -f "$file" ]] || return 1
  local line
  # Seule la DERNIÈRE ligne "KEY=..." (sans espace avant le nom, donc pas en commentaire) compte,
  # comme le ferait un vrai chargeur de .env.
  line=$(grep -E "^${key}=" "$file" | tail -n1) || return 1
  [[ -z "$line" ]] && return 1
  local value="${line#*=}"
  # Fichier .env édité/transféré depuis Windows (fin de ligne CRLF) : retire un éventuel \r final
  # AVANT de retirer les guillemets, sinon le \r resterait collé à l'intérieur de la valeur.
  value=${value%$'\r'}
  if [[ "$value" == \"*\" && ${#value} -ge 2 ]]; then
    value="${value#\"}"; value="${value%\"}"
  elif [[ "$value" == \'*\' && ${#value} -ge 2 ]]; then
    value="${value#\'}"; value="${value%\'}"
  fi
  printf '%s' "$value"
}

env_var() {
  local key=$1 default=${2:-}
  if [[ -n "${!key+x}" ]]; then
    printf '%s' "${!key}"
    return 0
  fi
  local v
  if v=$(_env_file_value "$key"); then
    printf '%s' "$v"
    return 0
  fi
  printf '%s' "$default"
}
