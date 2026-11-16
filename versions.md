# Matrice des versions (ADR-0011)

Chaque déploiement ajoute une ligne. Les fichiers Compose épinglent les tags d'image correspondants.

| Date | Environnement | visend-backend | visend-frontend | Contrat d'API | Remarque |
|---|---|---|---|---|---|
| 16/11/2026 | local | `local` (0.1.0, non publié) | `local` (0.1.0, non publié) | `openapi.yaml` 0.1.0 (vide) | Socle technique, aucune fonctionnalité métier |

## Images de base épinglées

| Image | Version | Usage |
|---|---|---|
| `python` | 3.13-slim (3.13.18 au 16/11/2026) | Backend |
| `node` | 26.13.1-alpine (LTS « Lithium ») | Build et développement du frontend |
| `nginxinc/nginx-unprivileged` | 1.30.6-alpine | Service du frontend |
| `nginx` | 1.30.6-alpine | Proxy |
| `postgres` | 18.7-alpine | Base de données |
