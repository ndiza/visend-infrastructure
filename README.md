# visend-infrastructure

Orchestration Docker Compose de VISEND : proxy Nginx, frontend, backend et PostgreSQL 18. Ce dépôt contient aussi les scripts d'exploitation et la matrice des versions déployées.

> **État :** pile **locale** vérifiée le 16/11/2026. **Aucun environnement de staging ni de production n'existe** : l'hébergeur reste à décider (PD-38).

## Prérequis

- Docker et Docker Compose v2.
- Les dépôts `visend-backend` et `visend-frontend` clonés **à côté** de celui-ci, dans le même dossier parent.
- Pour le mode développement : les dépendances du frontend installées (`make -C ../visend-frontend install`).

## Démarrage rapide

```bash
make init-env   # crée .env avec des valeurs aléatoires (une seule fois)
make start      # construit, démarre, applique les migrations, lance le test de fumée
# → http://localhost:8080
make down       # arrête (les données sont conservées)
```

Mode développement, avec rechargement à chaud du backend et du frontend :

```bash
make dev-up     # → http://localhost:5173
make dev-down
```

## Commandes

Toutes ces commandes ont été vérifiées le 16/11/2026.

| Commande | Effet |
|---|---|
| `make init-env` | Crée `.env` depuis `.env.example`, avec des valeurs aléatoires. Refuse d'écraser un `.env` existant |
| `make config` | Valide les fichiers Compose |
| `make up` / `make migrate` / `make start` | Démarrage (attend les healthchecks) / migrations / les deux + test de fumée |
| `make smoke` | 8 vérifications : santé, application, SPA, 404 d'API, en-têtes de sécurité |
| `make ps` / `make logs` / `make down` | État / logs / arrêt |
| `make dev-up` / `make dev-down` | Mode développement (port 5173) |
| `make createsuperuser` | Crée un superutilisateur Django |
| `make backup` | Sauvegarde PostgreSQL dans `backups/` (contrôle d'intégrité + SHA-256) |
| `make restore FILE=…` | Restauration. **Destructive** : il faut saisir le nom de la base pour confirmer |

## Architecture

```text
Navigateur ──► proxy (nginx:1.30.6, :8080)
                 ├─ /            → frontend (nginx non root, fichiers statiques React)
                 ├─ /api/, /healthz, /django-admin/ → backend (gunicorn, Django)
                 └─ /protected-media/ (interne, X-Accel-Redirect)
               backend ──► db (postgres:18.7), sur le réseau « data », sans accès extérieur
```

Les détails sont dans `../docs/deployment/infrastructure-architecture.md`.

## Sécurité

- `.env` et `backups/` ne sont **jamais** versionnés (`.gitignore`). Les sauvegardes contiennent des données privées.
- La base n'est joignable que par le backend (réseau `internal`).
- Les en-têtes de sécurité et la limitation de débit sur `/api/v1/auth/` sont configurés dans `nginx/conf.d/default.conf`.

## Versions déployées

Voir `versions.md` (ADR-0011).
