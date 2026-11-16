# Changelog — visend-infrastructure

Format : [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/). Versionnement : SemVer.

## [Non publié]

### Ajouté

- Volume `private_media` pour les pièces d'identité des vendeurs (DEC-75), monté dans le backend uniquement, jamais dans Nginx.
- Variable `SMS_BACKEND` (`console` en local ; la production refuse `console`).
- `compose.yml` : proxy, frontend, backend et PostgreSQL 18, avec healthchecks et réseaux séparés (`edge` et `data` interne).
- `compose.dev.yml` : backend `runserver` et frontend Vite, avec rechargement à chaud.
- Proxy Nginx : même origine, en-têtes de sécurité, CSP, limitation de débit sur l'authentification, médias protégés.
- Scripts : `init-env.sh`, `smoke-test.sh` (8 vérifications), `backup-db.sh`, `restore-db.sh`. La sauvegarde et la restauration ont été testées par un aller-retour.
- `versions.md` : matrice de compatibilité.
