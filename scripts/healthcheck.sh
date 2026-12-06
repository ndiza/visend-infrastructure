#!/usr/bin/env bash
# Contrôle local (plan de test B4) : vérifie /healthz et l'espace disque, et alerte en cas
# d'échec. Pensé pour tourner sans dépendance externe (pas d'appel réseau hors la cible locale),
# via cron sur le serveur. La sonde externe gratuite (ex. UptimeRobot) reste à créer par le
# fondateur (H7) : voir docs/operations/guide-domaine-et-serveur.md.
#
# Usage :
#   scripts/healthcheck.sh [--url <URL /healthz>] [--disk-threshold <pourcentage>] [--path <chemin disque>]
#
# Valeurs par défaut (si l'option correspondante n'est pas donnée sur la ligne de commande) :
# HEALTHCHECK_URL, HEALTHCHECK_DISK_THRESHOLD, HEALTHCHECK_ALERT_CMD — lues dans l'environnement
# du processus en priorité, sinon dans le .env du dépôt (voir .env.example). HEALTHCHECK_URL
# doit viser l'URL publique réelle (ex. https://accessdigitalgroupe.com/healthz) : une cible
# http://127.0.0.1/healthz derrière un proxy qui redirige en HTTPS (Caddy) répond 308, pas 200,
# et déclenche une fausse alerte.
#
# Code de sortie non nul en cas d'échec (service down ou seuil disque dépassé). L'alerte est
# toujours écrite sur stderr (donc dans le journal cron/syslog) ; HEALTHCHECK_ALERT_CMD (réservée
# à l'opérateur, jamais une valeur reçue de l'extérieur) peut brancher une alerte supplémentaire
# (ex. envoi d'e-mail).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/env.sh
source "$SCRIPT_DIR/lib/env.sh"
ENV_FILE="$SCRIPT_DIR/../.env"

url=$(env_var HEALTHCHECK_URL "http://127.0.0.1/healthz")
disk_threshold=$(env_var HEALTHCHECK_DISK_THRESHOLD "90")
disk_path="/"
alert_cmd=$(env_var HEALTHCHECK_ALERT_CMD "")

while [[ $# -gt 0 ]]; do
  case "$1" in
    --url) url=$2; shift 2 ;;
    --disk-threshold) disk_threshold=$2; shift 2 ;;
    --path) disk_path=$2; shift 2 ;;
    *) echo "Option inconnue : $1" >&2; exit 2 ;;
  esac
done

# Seuil disque : doit être un nombre entier de 1 à 3 chiffres AVANT tout calcul arithmétique
# (sinon une valeur invalide — vide, texte, injectée — ferait planter ou fausserait la
# comparaison "(( disk_used >= disk_threshold ))" plus bas).
if ! [[ "$disk_threshold" =~ ^[0-9]{1,3}$ ]]; then
  echo "ERREUR : --disk-threshold doit être un nombre entier de 1 à 3 chiffres (reçu : « ${disk_threshold} »)." >&2
  exit 2
fi

alerts=()
tmp_body=$(mktemp)
tmp_err=$(mktemp)
cleanup() { rm -f "$tmp_body" "$tmp_err"; }
trap cleanup EXIT

# Contrôle /healthz : accepte 200, refuse tout le reste (erreur HTTP, redirection, timeout).
# --noproxy '*' : la cible est toujours locale ou publique directe, un HTTP_PROXY éventuel ne
# doit pas s'appliquer (B4-05, pas de dépendance à Internet). --retry-connrefused : tolère un
# très court délai de démarrage du service visé (évite une fausse alerte sur un simple retard).
http_code=$(curl -s --noproxy '*' --retry 3 --retry-delay 1 --retry-connrefused \
  -o "$tmp_body" -w '%{http_code}' --max-time 5 "$url" 2>"$tmp_err")
curl_rc=$?
if [[ "$curl_rc" -ne 0 ]]; then
  alerts+=("/healthz injoignable (curl code ${curl_rc}) : $(cat "$tmp_err" 2>/dev/null)")
elif [[ "$http_code" != "200" ]]; then
  alerts+=("/healthz a répondu ${http_code} (attendu 200) sur ${url}")
fi

# Contrôle de l'espace disque : pourcentage utilisé du système de fichiers de $disk_path.
disk_used=$(df -P "$disk_path" | awk 'NR==2 {gsub("%","",$5); print $5}')
if [[ -z "$disk_used" ]]; then
  alerts+=("impossible de lire l'espace disque pour ${disk_path}")
elif (( disk_used >= disk_threshold )); then
  alerts+=("disque à ${disk_used}% (seuil ${disk_threshold}%) sur ${disk_path}")
fi

if [[ ${#alerts[@]} -gt 0 ]]; then
  for a in "${alerts[@]}"; do
    echo "ALERTE healthcheck.sh : ${a}" >&2
  done
  if [[ -n "$alert_cmd" ]]; then
    printf '%s\n' "${alerts[@]}" | bash -c "$alert_cmd" || true
  fi
  exit 1
fi

echo "OK : ${url} répond, disque à ${disk_used}% (seuil ${disk_threshold}%)."
exit 0
