# CLAUDE.md — visend-infrastructure

Ce fichier complète le `CLAUDE.md` racine, qu'il faut lire en premier.

- **Jamais** de secret dans un fichier versionné. Les valeurs viennent de `.env` (créé par `make init-env`). Seul `.env.example` est versionné, avec des valeurs fictives.
- **Jamais** de déploiement, de création de compte chez un hébergeur ni de dépense sans autorisation explicite du fondateur (MISSION §21). Aucun environnement distant n'existe encore (PD-38).
- `make restore` est **destructif** : ne le lancez qu'avec l'accord explicite du fondateur, et jamais sur une base réelle sans sauvegarde préalable.
- Les migrations sont une étape séparée (`make migrate`), jamais lancée automatiquement au démarrage d'un conteneur.
- Toute modification du proxy doit être suivie de `make start`, qui lance le test de fumée. Gardez la CSP stricte : un assouplissement exige une justification documentée.
- Chaque déploiement ajoute une ligne à `versions.md`.
- Le chemin de l'espace de travail peut contenir des espaces : mettez toujours les chemins des scripts entre guillemets.
