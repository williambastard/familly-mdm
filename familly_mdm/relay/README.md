# Relais familial, notifications push et partage d’écran

Le relais transmet les demandes d’installation et les réponses chiffrées. À la première écriture d’une demande, il envoie une alerte générique aux parents inscrits sur ce canal. Le parent ouvre l’application, la déverrouille et consulte la demande pour accepter ou refuser. Les notifications ne contiennent ni le nom de l’enfant, ni le nom de l’application demandée, ni un lien de validation.

L’application utilise par défaut `https://mdm.corevault.fr`. L’association familiale autorise automatiquement les échanges sur ce canal; aucun jeton de relais n’est à saisir sur les téléphones. Le parent doit aussi autoriser les notifications dans l’application et dans le système. La synchronisation et la décision locale restent disponibles sans notifications. Le fichier APK reste sur le téléphone de l’enfant.

Lors d’un partage d’écran consenti sur le téléphone de l’enfant, le relais garde uniquement la dernière image chiffrée de chaque canal en mémoire vive. Elle expire après cinq secondes, même si le parent la consulte plusieurs fois. Le relais supprime aussi les images expirées quand aucun téléphone ne le contacte. Le partage ne crée ni enregistrement SQLite ni notification, même si le relais dispose d’un volume persistant.

## Essai local

Depuis le dossier `relay/`, avec Python 3.13, lancez les tests puis démarrez le serveur. Les tests simulent les appels aux services de notification.

```sh
python3 -B -m unittest discover -v
export FAMILLY_RELAY_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
python3 -B server.py
```

Le serveur écoute sur `127.0.0.1:8080`. Sans `FAMILLY_RELAY_TOKEN`, il accepte l’authentification par canal fournie automatiquement par les applications associées. Un jeton global reste disponible pour la compatibilité avec les anciens clients et doit contenir au moins 32 caractères ASCII visibles sans espace.

Sans `FAMILLY_RELAY_DB`, les messages, les inscriptions et la file de notifications restent en mémoire. Un redémarrage les efface. Les deux téléphones doivent alors se synchroniser de nouveau, en commençant par le parent. Pour conserver les données, indiquez le chemin d’un fichier SQLite dans un répertoire privé accessible en écriture. Utilisez une seule instance du relais.

## Synchronisation Pub/Sub

Chaque écriture dans `requests` ou `answers` publie un signal `changed` sur le canal Redis `familly:sync:{channel}/{direction}`, y compris quand un identifiant existant est remplacé. Seul le relais communique avec Redis. Le signal ne contient aucune donnée du message. Les rapports d’inventaire, les réglages et les confirmations de blocage réveillent les abonnés sans déclencher d’alerte d’installation.

Le parent écoute `requests` pour chaque enfant et l’enfant écoute `answers`. Après avoir lu une boîte, le téléphone présente son `ETag` à `/v1/{channel}/pub/sub/{direction}`. Le relais vérifie le contenu de SQLite à l’ouverture de l’abonnement, à chaque signal et à l’expiration du délai. En cas de changement, le téléphone relit uniquement la boîte concernée puis traite les messages chiffrés. Une reconnexion avec une ancienne version détecte donc aussi les changements manqués. Sans Redis, le relais unique utilise les notifications locales du processus.

Les téléphones renouvellent l’écoute après 5 secondes par défaut. Le réglage **Vérification du relais** permet de choisir 2, 5, 10, 20 ou 30 secondes. Autorisez au moins 30 secondes d’attente sur le proxy et transmettez les en-têtes `Prefer`, `If-None-Match` et `ETag`. Le proxy fourni achemine déjà ces routes. Les anciens clients restent compatibles. Si le serveur renvoie 404 ou 429 à un abonnement, les applications passent à des lectures périodiques.

## Alertes avec Redis et APNs

Android ne dépend plus de Firebase. Le relais utilise Redis comme file durable d’alertes. Le parent Android relève sa file lors de la synchronisation et par un travail système périodique d’au moins 15 minutes. Android peut retarder ce travail. Redis ne réveille pas un téléphone en veille. L’inscription Android renvoie 503 si Redis n’est pas joignable.

| Variable du relais | Utilisation |
| --- | --- |
| `FAMILLY_RELAY_REDIS_URL` | URL Redis privée, par exemple `redis://:mot-de-passe@familly-redis:6379/0`. Active Pub/Sub et les files d’alertes Android et iPhone. |
| `FAMILLY_APNS_TEAM_ID` | Identifiant de l’équipe Apple qui signe Familly MDM en mode Parent. |
| `FAMILLY_APNS_SANDBOX_KEY_FILE` et `FAMILLY_APNS_SANDBOX_KEY_ID` | Fichier `.p8` et identifiant de la clé APNs de développement, pour un profil Apple Development. |
| `FAMILLY_APNS_KEY_FILE` et `FAMILLY_APNS_KEY_ID` | Fichier `.p8` et identifiant de la clé APNs de production. |

Par défaut, Familly MDM en mode Parent utilise une file Redis par appareil et par canal. Le trousseau de l’iPhone conserve sur ce seul appareil l’adresse du relais, les identifiants de file et les justificatifs d’accès aux canaux pour relever les alertes après le premier déverrouillage. Les clés d’association et le mot de passe restent hors de cette tâche. Avec un ancien jeton global, les alertes locales sont limitées à l’app ouverte.

Pour utiliser APNs sur iPhone, activez les notifications pour `org.familly.mdm.parent` et créez une [clé APNs](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns) correspondant à l’environnement du profil. Le relais envoie les [alertes Apple par HTTPS et HTTP/2](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns). L’environnement dépend de la signature de l’application.

Redis doit être privé, protégé par mot de passe et configuré avec persistance AOF ou RDB. Les clés de file contiennent seulement des identifiants de canal et le signal générique `request`. Les messages d’installation demeurent dans SQLite et chiffrés de bout en bout entre les téléphones. Montez les clés Apple en lecture seule et gardez-les hors du dépôt, de l’image et des applications mobiles.

## Hébergement privé avec Docker ou Coolify

Pour [Coolify avec une seule application et Redis](../docs/coolify.md#relais-et-notifications), le Dockerfile principal démarre le relais sur `127.0.0.1:8081` derrière Caddy. Laissez `FAMILLY_RELAY_UPSTREAM` vide et configurez `FAMILLY_RELAY_REDIS_URL` sur l’application. Montez un volume privé inscriptible par l’UID 65534 dans `/data`.

Depuis le dossier `familly_mdm`, `docker compose up -d --build` démarre le site, le relais et Redis dans trois conteneurs sur le même réseau privé. La construction du site demande `FAMILLY_KEYSTORE_B64` et `FAMILLY_STORE_PASSWORD`. Le site achemine `/v1/*` vers le service `familly-relay` et le relais garde les notifications Android dans Redis. N’exposez publiquement ni le port 8080 du relais ni Redis.

```sh
docker build -t familly-relay .
docker run --rm --name familly-relay --read-only --cap-drop=ALL \
  --security-opt=no-new-privileges -p 127.0.0.1:8080:8080 \
  -e FAMILLY_RELAY_TOKEN -e FAMILLY_RELAY_DB=/data/push.sqlite3 \
  -e FAMILLY_RELAY_REDIS_URL \
  -v familly-relay-data:/data familly-relay
```

Cette commande attend un service Redis accessible par le nom d’hôte de `FAMILLY_RELAY_REDIS_URL`. Pour la variante avec push Apple, ajoutez les variables APNs et montez le fichier `.p8` en lecture seule.

- Transmettez les requêtes `GET` et `PUT`, ainsi que `DELETE` pour le partage d’écran, avec le champ `Authorization` et une longueur explicite pour les envois. Utilisez un certificat valide et reconnu par les téléphones. Le jeton du relais ne doit apparaître ni dans une URL ni dans l’image Docker.
- Désactivez la mise en cache et la journalisation des chemins, en-têtes et corps sur cette route. Limitez le débit, les connexions simultanées et le temps de lecture. Le [Caddyfile fourni](../deploy/apk/Caddyfile) limite les corps à 8 192 octets et accepte jusqu’à 262 144 octets uniquement pour `PUT /v1/{channel}/screen`.
- Le serveur repose sur [http.server](https://docs.python.org/3/library/http.server), réservé ici à un usage familial privé derrière le proxy. Le proxy fourni désactive ses journaux afin de ne pas conserver les identifiants de canal présents dans les chemins.
- Protégez les volumes et leurs sauvegardes. Chaque canal est initialisé avec une preuve HMAC dérivée de la clé QR/code d’association; le relais ne stocke que son empreinte. Les anciennes installations peuvent encore s’authentifier avec un jeton global. L’application authentifie chaque décision et la rattache à la demande.

## Contrat HTTP

Chaque appel comporte `Authorization: Familly <preuve-du-canal>`; les anciens clients peuvent employer `Authorization: Bearer <jeton>`. Les paramètres `channel`, `id` et `device` comportent chacun exactement 32 chiffres hexadécimaux minuscules. Le segment `direction` vaut `requests` ou `answers`. Tous les envois exigent un `Content-Length` explicite. Les messages et les inscriptions utilisent un corps `text/plain` de 1 à 8 192 octets ASCII.

| Méthode et chemin | Résultat |
| --- | --- |
| `PUT /v1/{channel}/{direction}/{id}` | Écrit ou remplace un message et renvoie le statut 204. |
| `GET /v1/{channel}/{direction}` | Renvoie le statut 200, un `ETag` et un tableau JSON de chaînes, de la dernière écriture à la plus ancienne. Une file vide renvoie `[]`. La lecture conserve les messages. |
| `GET /v1/{channel}/pub/sub/{direction}` | Avec `If-None-Match`, attend un changement pendant `Prefer: wait=N` secondes (1 à 30, 5 par défaut). Renvoie 204 et l’`ETag` courant en cas de changement ou sans version initiale, 304 si le contenu reste identique. Aucun corps. Limite de 32 attentes simultanées partagée avec les anciens clients, puis 429. |
| `GET /v1/{channel}/answers` avec `Prefer: wait=20` | Renvoie un tableau et son `ETag`. Avec `If-None-Match` et le même contenu, attend jusqu’à 20 secondes une modification sur ce canal. Le statut 304 indique que le contenu reste identique. Le relais accepte 32 lectures de ce type simultanées et renvoie 429 au-delà. |
| `PUT /v1/{channel}/push/{device}` | Inscrit ou actualise un appareil avec `redis:poll`, `apns:<jeton hexadécimal>` ou `apns-sandbox:<jeton hexadécimal>`. Le corps `off` désinscrit cet appareil. Renvoie le statut 204. |
| `PUT /v1/{channel}/screen` | Remplace l’image du canal par une enveloppe chiffrée `application/octet-stream` de 37 à 262 144 octets. Renvoie le statut 204. |
| `GET /v1/{channel}/screen` | Renvoie le statut 200 avec l’enveloppe binaire `application/octet-stream` ou 204 en l’absence d’image récente. Ces deux réponses signalent une consultation pendant quatre secondes, uniquement en mémoire. |
| `GET /v1/{channel}/screen/viewer` | Renvoie le statut 200 et le texte `active` si une vue a demandé une image dans les quatre dernières secondes, sinon 204. Cette lecture ne prolonge ni le signal ni la durée de vie de l’image. |
| `DELETE /v1/{channel}/screen` | Efface l’image et le signal de consultation et annule les envois en cours de réception. Renvoie le statut 204 même si l’image est déjà absente. |

Ces lectures et suppressions sont sans paramètres ni corps. En mode **Jusqu’au verrouillage**, l’Android de l’enfant vérifie le signal de consultation toutes les deux secondes pendant la session autorisée. Sans consultation récente, il suspend la production et l’envoi d’images. La limite est de 32 canaux de consultation simultanés, y compris en attente. Déployez le relais avant la mise à jour Android. Si la route `/screen/viewer` est absente, le partage prolongé s’arrête. Le mode de deux minutes ne dépend pas de cette route.

Le relais accepte jusqu’à 32 canaux de partage simultanés (8 Mio d’images au maximum) et huit transferts d’images à la fois. Si un plafond est atteint, la suppression d’une image reste disponible. L’arrêt du partage sur le téléphone émetteur doit interrompre la capture et les envois avant la requête de suppression. Le relais ne peut pas déclencher une capture et ne conserve aucun historique du partage.

L’identifiant `device` est aléatoire et stable sur le téléphone du parent. Aucune route ne permet de lire les inscriptions. Elles expirent après 90 jours sans renouvellement. Le relais accepte huit appareils par canal et 1 024 inscriptions au total.

La réécriture du même identifiant de message dans le même canal et le même sens remplace le contenu et relance son délai de sept jours. La file conserve les 32 dernières écritures distinctes par canal et par sens, avec une limite de 2 048 messages sur l’ensemble du serveur. Quand une limite est atteinte, le message le plus ancien est évincé.

Une nouvelle demande dépose un signal dans la file Redis de chaque appareil inscrit avec `redis:poll`. Pour les appareils inscrits avec APNs, elle déclenche un envoi APNs en arrière-plan. Les synchronisations répétées de la même demande n’ajoutent aucune alerte tant que la demande est conservée. Une réponse annule les envois encore en attente. En cas d’erreur temporaire, le relais réessaie à intervalles croissants, jusqu’à six tentatives dans l’heure. Les jetons déclarés invalides sont supprimés. Les fournisseurs peuvent regrouper ou perdre une alerte. Un arrêt après l’envoi et avant l’enregistrement du succès peut entraîner un doublon.

Un jeton de relais absent ou incorrect donne le statut 401. Un chemin invalide donne 404. Pour un envoi refusé, les statuts 400, 411, 413 et 415 indiquent respectivement un corps ou un en-tête invalide, une longueur manquante, un message trop volumineux et un type de contenu incorrect. Le statut 429 signale une limite d’inscriptions, de canaux de partage ou de transferts simultanés. Le statut 503 indique un fournisseur désactivé.
