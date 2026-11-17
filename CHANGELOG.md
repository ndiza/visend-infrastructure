# Changelog — visend-infrastructure

Format : [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/). Versionnement : SemVer.

## [Non publié]

### Ajouté (17/11/2026)

- `make create-admin NAME=identifiant` : crée un administrateur VISEND (rôle admin).
- `VITE_SUPPORT_WHATSAPP` transmis au build du frontend (`compose.yml`, `.env.example` avec une valeur fictive) : numéro WhatsApp du support (DEC-89).

### Corrigé

- Mode développement : l'envoi de la CNI échouait (PermissionError), car le volume `private_media` appartient à l'utilisateur de l'image de production. En dev, les CNI vont dans `visend-backend/private_media/` (ignoré par Git).

### Ajouté

- Volume `private_media` pour les pièces d'identité des vendeurs (DEC-75), monté dans le backend uniquement, jamais dans Nginx.
- Variable `SMS_BACKEND` (`console` en local ; la production refuse `console`).
- `compose.yml` : proxy, frontend, backend et PostgreSQL 18, avec healthchecks et réseaux séparés (`edge` et `data` interne).
- `compose.dev.yml` : backend `runserver` et frontend Vite, avec rechargement à chaud.
- Proxy Nginx : même origine, en-têtes de sécurité, CSP, limitation de débit sur l'authentification, médias protégés.
- Scripts : `init-env.sh`, `smoke-test.sh` (8 vérifications), `backup-db.sh`, `restore-db.sh`. La sauvegarde et la restauration ont été testées par un aller-retour.
- `versions.md` : matrice de compatibilité.
