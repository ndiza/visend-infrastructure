# Exploitation locale de la pile VISEND. Prérequis : Docker + Docker Compose v2, et les dépôts
# visend-backend et visend-frontend présents à côté de ce dépôt.
DC := docker compose
DC_DEV := docker compose -f compose.yml -f compose.dev.yml
export HOST_UID := $(shell id -u)
export HOST_GID := $(shell id -g)

.DEFAULT_GOAL := help
.PHONY: help import-cities init-env config up migrate start smoke ps logs down dev-up dev-down \
	createsuperuser backup restore preflight

help: ## Liste les commandes
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-16s %s\n", $$1, $$2}'

init-env: ## Crée .env depuis .env.example avec des valeurs aléatoires (refuse d'écraser)
	./scripts/init-env.sh

config: ## Valide la configuration Compose
	$(DC) config --quiet && $(DC_DEV) config --quiet && echo "Configuration valide"

up: ## Construit et démarre la pile (attend les healthchecks)
	$(DC) up -d --build --wait

migrate: ## Applique les migrations (étape dédiée, jamais automatique)
	$(DC) exec backend python manage.py migrate --noinput

start: up migrate smoke ## up + migrate + smoke

smoke: ## Test de fumée de la pile démarrée
	./scripts/smoke-test.sh

ps: ## État des services
	$(DC) ps

logs: ## Logs (suivi)
	$(DC) logs -f --tail=100

down: ## Arrête la pile (les volumes sont conservés)
	$(DC) down

dev-up: ## Mode développement : runserver + Vite (http://localhost:5173)
	$(DC_DEV) up -d --build --wait
	$(DC_DEV) exec backend python manage.py migrate --noinput

dev-down: ## Arrête le mode développement
	$(DC_DEV) down

create-admin: ## Crée un administrateur VISEND : make create-admin NAME=identifiant EMAIL=adresse (mot de passe affiché une fois)
	@test -n "$(NAME)" -a -n "$(EMAIL)" || (echo "Usage : make create-admin NAME=identifiant EMAIL=adresse" && exit 1)
	$(DC) exec backend python manage.py create_admin "$(NAME)" --email "$(EMAIL)"

import-cities: ## Charge la grille des villes : make import-cities FILE=grille.csv ADMIN=identifiant [ESSAI=1]
	@test -n "$(FILE)" -a -n "$(ADMIN)" || (echo "Usage : make import-cities FILE=grille.csv ADMIN=identifiant [ESSAI=1]" && exit 1)
	$(DC) exec -T backend python manage.py import_delivery_cities /dev/stdin --admin "$(ADMIN)" $(if $(ESSAI),--dry-run,) < "$(FILE)"

createsuperuser: ## Crée un superutilisateur Django (admin Django seulement, PAS le rôle admin VISEND)
	$(DC) exec backend python manage.py createsuperuser

backup: ## Sauvegarde la base dans backups/
	./scripts/backup-db.sh

restore: ## Restaure une sauvegarde : make restore FILE=backups/xxx.dump (destructif, demande confirmation)
	./scripts/restore-db.sh "$(FILE)"

preflight: ## Vérification locale unique avant mise en ligne (B9) : verify backend + frontend + tests infra
	$(MAKE) -C ../visend-backend verify
	$(MAKE) -C ../visend-frontend verify
	./tests/run.sh
