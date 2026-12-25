# Relais familial, notifications push et partage d’écran

Le relais transmet les demandes d’installation et les réponses chiffrées. À la première écriture d’une demande, il envoie une alerte générique aux parents inscrits sur ce canal. Le parent ouvre l’application, la déverrouille et consulte la demande pour accepter ou refuser. Les notifications ne contiennent ni le nom de l’enfant, ni le nom de l’application demandée, ni un lien de validation.

Les deux téléphones doivent utiliser la même adresse HTTPS et le même jeton de relais, puis être associés par leur code familial. Le parent doit aussi autoriser les notifications dans l’application et dans le système. La synchronisation et la décision locale restent disponibles sans notifications. Le fichier APK reste sur le téléphone de l’enfant.

Lors d’un partage d’écran consenti sur le téléphone de l’enfant, le relais garde uniquement la dernière image chiffrée de chaque canal en mémoire vive. Elle expire après cinq secondes, même si le parent la consulte plusieurs fois. Le relais supprime aussi les images expirées quand aucun téléphone ne le contacte. Le partage ne crée ni enregistrement SQLite ni notification, même si le relais dispose d’un volume persistant.

## Essai local

Depuis le dossier `relay/`, avec Python 3.13, lancez les tests puis démarrez le serveur. Les tests simulent les appels aux services de notification.

```sh
python3 -B -m unittest discover -v
export FAMILLY_RELAY_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
python3 -B server.py
```

Le serveur écoute sur `127.0.0.1:8080`. La variable `FAMILLY_RELAY_TOKEN` doit contenir au moins 32 caractères ASCII visibles sans espace. Utilisez un secret aléatoire distinct du mot de passe administrateur. Conservez-le dans un gestionnaire de secrets pour le réutiliser lors des prochains démarrages.

Sans `FAMILLY_RELAY_DB`, les messages, les inscriptions et la file de notifications restent en mémoire. Un redémarrage les efface. Les deux téléphones doivent alors se synchroniser de nouveau, en commençant par le parent. Pour conserver les données, indiquez le chemin d’un fichier SQLite dans un répertoire privé accessible en écriture. Utilisez une seule instance du relais.

## Activer les notifications

L’image Docker inclut les bibliothèques nécessaires. Hors Docker, installez-les avec `python3 -m pip install -r requirements.txt` dans un environnement virtuel. Configurez les variables utiles au lancement du relais. Montez les fichiers de clés en lecture seule. Gardez-les hors du dépôt, de l’image, du serveur de fichiers et des applications mobiles.

| Variable du relais | Utilisation |
| --- | --- |
| `GOOGLE_APPLICATION_CREDENTIALS` | Chemin du JSON du compte de service du projet Firebase de l’APK parent. Active [Firebase Cloud Messaging HTTP v1](https://firebase.google.com/docs/cloud-messaging/send/v1-api). |
| `FAMILLY_APNS_TEAM_ID` | Identifiant de l’équipe Apple qui signe Familly Parent. |
| `FAMILLY_APNS_SANDBOX_KEY_FILE` et `FAMILLY_APNS_SANDBOX_KEY_ID` | Chemin du fichier `.p8` et identifiant de la clé APNs de développement, pour un profil Apple Development. |
| `FAMILLY_APNS_KEY_FILE` et `FAMILLY_APNS_KEY_ID` | Chemin du fichier `.p8` et identifiant de la clé APNs de production. |

Pour Android, activez l’API **Firebase Cloud Messaging** et accordez au compte de service le droit d’envoyer des messages au projet. L’APK du parent doit être compilé avec la configuration publique du même projet. Le relais utilise un [identifiant d’installation Firebase](https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages) ou un ancien jeton FCM.

Pour iPhone, activez les notifications pour `org.familly.mdm.parent` et créez une [clé APNs](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns) correspondant à l’environnement du profil. Le relais envoie les [alertes Apple par HTTPS et HTTP/2](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns). L’environnement dépend de la signature de l’application. Une compilation Release exportée pour le développement utilise le serveur de développement.

Chaque fournisseur est facultatif. En cas d’absence ou d’échec de chargement des clés, son inscription renvoie HTTP 503. Une inscription réussie atteste uniquement l’enregistrement sur le relais. Testez la réception sur un téléphone réel après chaque changement de configuration.

## Hébergement privé avec Docker ou Coolify

Déployez ce dossier comme service indépendant avec son propre Dockerfile. Configurez un proxy inverse HTTPS pour acheminer `/v1/*` de `https://mdm.corevault.fr` vers le port 8080 du relais sans retirer le préfixe. L’adresse de base à indiquer sur les deux téléphones est `https://mdm.corevault.fr`. Pour un essai sur une machine hébergeant le proxy, la commande suivante lance le relais avec FCM et un volume persistant. Le fichier source doit être lisible par l’UID 65534 du conteneur. Ajoutez les montages et les variables APNs si nécessaire.

```sh
docker build -t familly-relay .
docker run --rm --name familly-relay --read-only --cap-drop=ALL \
  --security-opt=no-new-privileges -p 127.0.0.1:8080:8080 \
  -e FAMILLY_RELAY_TOKEN -e FAMILLY_RELAY_DB=/data/push.sqlite3 \
  -v familly-relay-data:/data \
  -v "$GOOGLE_APPLICATION_CREDENTIALS:/run/secrets/firebase.json:ro" \
  -e GOOGLE_APPLICATION_CREDENTIALS=/run/secrets/firebase.json familly-relay
```

- Transmettez les requêtes `GET` et `PUT`, ainsi que `DELETE` pour le partage d’écran, avec le champ `Authorization` et une longueur explicite pour les envois. Utilisez un certificat valide et reconnu par les téléphones. Le jeton du relais ne doit apparaître ni dans une URL ni dans l’image Docker.
- Désactivez la mise en cache et la journalisation des chemins, en-têtes et corps sur cette route. Limitez le débit, les connexions simultanées et le temps de lecture. Le [Caddyfile fourni](../deploy/apk/Caddyfile) limite les corps à 8 192 octets et accepte jusqu’à 262 144 octets uniquement pour `PUT /v1/{channel}/screen`. Appliquez ces plafonds à tout autre proxy. Limitez l’accès au réseau familial ou à un VPN si possible.
- Le serveur repose sur [http.server](https://docs.python.org/3/library/http.server), que Python déconseille en production. Réservez ce service à un usage familial privé derrière le proxy. Évitez toute exposition directe du port 8080.
- Protégez le volume et ses sauvegardes. Le relais voit les adresses réseau, identifiants de canal et de message, sens, tailles et horaires des échanges. Il conserve en clair les identifiants de notification nécessaires à l’envoi. Toute personne possédant le jeton et un identifiant de canal peut lire ou remplacer les enveloppes chiffrées et inscrire un autre téléphone aux alertes. Le relais ne vérifie pas l’identité du parent. L’application authentifie chaque décision et la rattache à la demande. En cas de fuite, remplacez le jeton côté serveur et sur les téléphones, puis supprimez les inscriptions inconnues.

## Contrat HTTP

Chaque appel comporte l’en-tête `Authorization: Bearer <jeton>`. Les paramètres `channel`, `id` et `device` comportent chacun exactement 32 chiffres hexadécimaux minuscules. Le segment `direction` vaut `requests` ou `answers`. Tous les envois exigent un `Content-Length` explicite. Les messages et les inscriptions utilisent un corps `text/plain` de 1 à 8 192 octets ASCII.

| Méthode et chemin | Résultat |
| --- | --- |
| `PUT /v1/{channel}/{direction}/{id}` | Écrit ou remplace un message et renvoie le statut 204. |
| `GET /v1/{channel}/{direction}` | Renvoie le statut 200 et un tableau JSON de chaînes, de la dernière écriture à la plus ancienne. Une file vide renvoie `[]`. La lecture conserve les messages. |
| `PUT /v1/{channel}/push/{device}` | Inscrit ou actualise un appareil avec `fcm:<identifiant>`, `apns:<jeton hexadécimal>` ou `apns-sandbox:<jeton hexadécimal>`. Le corps `off` désinscrit cet appareil. Renvoie le statut 204. |
| `PUT /v1/{channel}/screen` | Remplace l’image du canal par une enveloppe chiffrée `application/octet-stream` de 37 à 262 144 octets. Renvoie le statut 204. |
| `GET /v1/{channel}/screen` | Sans paramètres ni corps. Renvoie le statut 200 et l’enveloppe binaire `application/octet-stream` ou le statut 204 en l’absence d’image récente. |
| `DELETE /v1/{channel}/screen` | Sans paramètres ni corps. Efface l’image et annule les envois du canal en cours de réception. Renvoie le statut 204 même si l’image est déjà absente. |

Le relais accepte jusqu’à 32 canaux de partage simultanés (8 Mio d’images au maximum) et huit transferts d’images à la fois. Si un plafond est atteint, la suppression d’une image reste disponible. L’arrêt du partage sur le téléphone émetteur doit interrompre la capture et les envois avant la requête de suppression. Le relais ne peut pas déclencher une capture et ne conserve aucun historique du partage.

L’identifiant `device` est aléatoire et stable sur le téléphone du parent. Aucune route ne permet de lire les inscriptions. Elles expirent après 90 jours sans renouvellement. Le relais accepte huit appareils par canal et 1 024 inscriptions au total.

La réécriture du même identifiant de message dans le même canal et le même sens remplace le contenu et relance son délai de sept jours. La file conserve les 32 dernières écritures distinctes par canal et par sens, avec une limite de 2 048 messages sur l’ensemble du serveur. Quand une limite est atteinte, le message le plus ancien est évincé.

Une nouvelle demande déclenche un envoi en arrière-plan par appareil déjà inscrit. Les synchronisations répétées de la même demande n’ajoutent aucune alerte tant que la demande est conservée. Une réponse annule les envois encore en attente. En cas d’erreur temporaire, le relais réessaie à intervalles croissants, jusqu’à six tentatives dans l’heure. Les jetons déclarés invalides sont supprimés. Les fournisseurs peuvent regrouper ou perdre une alerte. Un arrêt après l’envoi et avant l’enregistrement du succès peut entraîner un doublon.

Un jeton de relais absent ou incorrect donne le statut 401. Un chemin invalide donne 404. Pour un envoi refusé, les statuts 400, 411, 413 et 415 indiquent respectivement un corps ou un en-tête invalide, une longueur manquante, un message trop volumineux et un type de contenu incorrect. Le statut 429 signale une limite d’inscriptions, de canaux de partage ou de transferts simultanés. Le statut 503 indique un fournisseur désactivé.
