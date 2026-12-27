# Relais familial, archives Android, notifications push et partage d’écran

**Option Managed Google Play.** Le [guide d’inscription et de configuration](../docs/managed-google-play.md) décrit le mode Android Management API, désactivé par défaut. Pour ces accords uniquement, le relais reçoit aussi le nom du paquet en clair dans la connexion HTTPS, l’horodatage et une preuve d’autorisation. Il rend la fiche disponible pour une installation manuelle avec la règle `AVAILABLE` propre à chaque appareil associé. La clé de chiffrement familiale ne doit jamais être fournie au serveur.

Le relais transmet les demandes d’installation et les réponses chiffrées. À la première écriture d’une demande, il envoie une alerte générique aux parents inscrits sur ce canal. Le parent ouvre l’application, la déverrouille et consulte la demande pour accepter ou refuser. Les notifications ne contiennent ni le nom de l’enfant, ni le nom de l’application demandée, ni un lien de validation.

L’application utilise par défaut `https://mdm.corevault.fr`. L’association familiale autorise automatiquement les échanges sur ce canal. Aucun jeton de relais n’est à saisir sur les téléphones. Le parent doit aussi autoriser les notifications dans l’application et dans le système. La synchronisation et la décision locale restent disponibles sans notifications.

Pour [une demande Google Play](../README.md#demandes-google-play-et-notifications), le téléphone parent envoie une décision par Android de l’enfant. L’enfant confirme la première installation dans le Play Store. Les autres Android entièrement gérés du même profil récupèrent les applications compatibles [depuis les archives chiffrées](#archives-android).

Lors d’un partage d’écran consenti sur le téléphone de l’enfant, le relais garde uniquement la dernière image chiffrée de chaque canal en mémoire vive. Elle expire après cinq secondes, même si le parent la consulte plusieurs fois. Le relais supprime aussi les images expirées quand aucun téléphone ne le contacte. Le partage ne crée ni enregistrement SQLite ni notification, même si le relais dispose d’un volume persistant.

## Compteur familial

Le parent enregistre les deux semaines types et la période active en même temps que les associations. Le relais reçoit les limites en minutes, les dates de vacances éventuelles et un identifiant aléatoire par enfant pour arbitrer le temps partagé. Les prénoms, les noms des équipements, la sélection d’applications et les commandes d’installation restent chiffrés. Une installation directe contacte le serveur HTTPS de l’éditeur depuis l’Android.

Les appareils utilisent la même authentification individuelle que les catalogues pour `PUT /v1/families/time`. Le serveur détermine l’enfant à partir de l’association autorisée par le parent. SQLite débite les réservations de 30 secondes dans la même transaction que le retour de la part inutilisée de la précédente. Seul le dernier jeton de cet appareil pour cet enfant et ce jour permet une restitution. Le relais conserve le total courant et la dernière réservation de chaque appareil. Il purge les journées passées lors du nettoyage. Le changement de clé du catalogue n’efface pas le temps consommé. Les parents voient le solde via la lecture authentifiée de la famille.

Le parent écoute `GET /v1/families/{famille}/time-live` avec son autorisation parent. En ajoutant `/{revision}` à la route, il attend jusqu’à six secondes un changement des soldes de la famille. Pour chaque enfant, `charged` inclut les réservations. Les durées restantes de ces réservations, en millisecondes, figurent dans `running`. L’affichage les décompte indépendamment jusqu’à zéro. SQLite conserve uniquement l’échéance de la réservation courante par appareil dans `time_activity`. La restitution du crédit nécessite toujours le jeton de réservation.

La réponse au parent indique l’instant de la mesure (`serverTime`, en millisecondes depuis l’époque Unix) et l’attente côté relais (`waitedMs`). Ces valeurs restent hors du calcul de la révision. Le parent déduit l’attente de la durée aller-retour pour estimer le délai de transmission, puis utilise une horloge monotone. Le relais vérifie au moins une fois par seconde les échéances qui peuvent changer la révision sans écriture en base.

L’Android géré utilise la valeur `watch` reçue avec sa réservation pour écouter `GET /v1/families/time-live/{watch}` avec son autorisation individuelle. Un changement lui fait relire le solde et les règles de son profil. Cette écoute ne transmet ni identifiant des autres appareils ni jeton de réservation. Les appareils sans planning commun envoient le temps restant dans le rapport chiffré de réglages déjà transmis par la boîte `requests`.

Seul un parent authentifié peut envoyer `PUT /v1/families/{famille}/time-reset` avec l’identifiant `child`, la `version` du registre et l’échéance `renewAt` du solde affiché. Le relais vérifie le planning et la journée en cours puis supprime dans la même transaction le débit et les réservations de cet enfant. Une ancienne réservation ne peut donc pas recréditer le nouveau solde.

### Punition par enfant

Un parent envoie `PUT /v1/families/{famille}/punishment` avec `version`, `child` et `minutes` (1 à 1 440) pour lancer une punition. Pour l’arrêter, il remplace `minutes` par `session`, l’identifiant de la punition en cours. Une version ou une session périmée renvoie HTTP 409. Pendant la punition, le relais suspend les nouvelles réservations et inclut `punishment` dans le solde de l’enfant.

L’Android corrige localement chaque exercice. Il envoie à `PUT /v1/families/time` un objet `answer` contenant `session`, `index` (à partir de zéro) et `correct` (booléen) avec la preuve individuelle du profil. Le relais valide une seule réponse par position. SQLite conserve les compteurs, l’heure de départ et l’échéance ajustée, sans les questions ni le texte saisi. Le [barème](../README.md#mode-punition) utilise l’horloge du relais. Une remise à zéro du planning ou un changement de journée conserve la progression.

Déployez le relais avec sa base SQLite persistante et ses données de fuseaux horaires avant les clients. Utilisez des clients à jour pour modifier le registre. Sauvegardez la base, car la copie chiffrée des parents contient les plannings mais pas la consommation en cours.

## Essai local

Depuis le dossier `relay/`, avec Python 3.13, lancez les tests puis démarrez le serveur. Les tests simulent les appels aux services de notification.

```sh
python3 -B -m unittest discover -v
export FAMILLY_RELAY_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
python3 -B server.py
```

Le serveur écoute sur `127.0.0.1:8080`. Sans `FAMILLY_RELAY_TOKEN`, il accepte l’authentification par canal fournie automatiquement par les applications associées. Un jeton global reste disponible pour la compatibilité avec les anciens clients et doit contenir au moins 32 caractères ASCII visibles sans espace.

En local, `server.py` conserve sa base dans `~/.local/share/familly-mdm/push.sqlite3`. Pour choisir un autre fichier, définissez `FAMILLY_RELAY_DB`. Le relais ajoute le suffixe `.archives` au chemin effectif de cette base pour y conserver les archives Android. Les deux fichiers doivent rester ensemble lors d’une [sauvegarde ou migration](#sauvegarde-et-restauration).

## Synchronisation Pub/Sub

Si Redis est configuré, chaque écriture dans `requests` ou `answers` publie un signal `changed` sur le canal Redis `familly:sync:{channel}/{direction}`, y compris quand un identifiant existant est remplacé. Seul le relais communique avec Redis. Le signal ne contient aucune donnée du message. Les rapports d’inventaire, les réglages et les confirmations de blocage réveillent les abonnés sans déclencher d’alerte d’installation.

Le parent écoute `requests` pour chaque enfant et l’enfant écoute `answers`. Après avoir lu une boîte, le téléphone présente son `ETag` à `/v1/{channel}/pub/sub/{direction}`. Le relais vérifie le contenu de SQLite à l’ouverture de l’abonnement, à chaque signal et à l’expiration du délai. Une reconnexion avec une ancienne version détecte donc aussi les changements manqués. Sans Redis, le relais unique utilise les notifications locales du processus.

Quand un parent répond à une demande d’installation, les autres parents reçoivent aussi un signal sur `requests`. L’`ETag` de cette boîte tient compte des demandes UUIDv4 pour lesquelles une réponse est présente sur le même canal. Les enveloppes initiales restent disponibles. Les parents relisent les demandes et les réponses pour vérifier la décision avant de mettre à jour leur liste.

Les téléphones renouvellent l’écoute après 5 secondes par défaut. Le réglage **Vérification du relais** permet de choisir 2, 5, 10, 20 ou 30 secondes. Autorisez au moins 30 secondes d’attente sur le proxy et transmettez les en-têtes `Prefer`, `If-None-Match` et `ETag`. Le proxy fourni achemine déjà ces routes. Les anciens clients restent compatibles. Si le serveur renvoie 404 ou 429 à un abonnement, les applications passent à des lectures périodiques.

## Alertes avec SQLite et APNs

Le relais inscrit l’alerte et la demande chiffrée dans une même transaction SQLite. Le téléphone parent relève ses alertes à la synchronisation et lors des passages périodiques du système. Android peut retarder le travail périodique, dont l’intervalle minimal est de 15 minutes. L’inscription et la relève fonctionnent aussi lorsque Redis est absent.

| Variable du relais | Utilisation |
| --- | --- |
| `FAMILLY_RELAY_REDIS_URL` | URL Redis privée facultative pour les signaux Pub/Sub uniquement. |
| `FAMILLY_APNS_TEAM_ID` | Identifiant de l’équipe Apple qui signe Familly MDM en mode Parent. |
| `FAMILLY_APNS_SANDBOX_KEY_FILE` et `FAMILLY_APNS_SANDBOX_KEY_ID` | Fichier `.p8` et identifiant de la clé APNs de développement, pour un profil Apple Development. |
| `FAMILLY_APNS_KEY_FILE` et `FAMILLY_APNS_KEY_ID` | Fichier `.p8` et identifiant de la clé APNs de production. |

Par défaut, Familly MDM en mode Parent utilise une file SQLite par appareil et par canal. Le trousseau de l’iPhone conserve sur ce seul appareil l’adresse du relais, les identifiants de file et les justificatifs d’accès aux canaux pour relever les alertes après le premier déverrouillage. Les clés d’association et le mot de passe restent hors de cette tâche. Avec un ancien jeton global, les alertes locales sont limitées à l’app ouverte.

Pour utiliser APNs sur iPhone, activez les notifications pour `org.familly.mdm.parent` et créez une [clé APNs](https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns) correspondant à l’environnement du profil. Le relais envoie les [alertes Apple par HTTPS et HTTP/2](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns). L’environnement dépend de la signature de l’application.

Les files SQLite contiennent uniquement le nombre d’alertes restant à relever et leur échéance. Chaque appareil reçoit le signal générique `request`. Les messages d’installation restent chiffrés de bout en bout entre les téléphones. Montez les clés Apple en lecture seule et gardez-les hors du dépôt, de l’image et des applications mobiles.

## Hébergement privé avec Docker ou Coolify

Pour [Coolify avec une seule application](../docs/coolify.md#relais-et-notifications), laissez `FAMILLY_RELAY_UPSTREAM` vide. Montez le volume SQLite persistant dans `/var/lib/sqlite`, inscriptible par l’UID 65534. Si vous utilisiez `/data`, [copiez d’abord les anciennes bases](../docs/coolify.md#préserver-les-données-de-lancienne-image).

Depuis le dossier `familly_mdm`, `docker compose up -d --build` démarre le site et le relais. Le volume nommé `relay-data` est réutilisé au nouveau chemin. Gardez le même projet Compose et évitez `down -v`. La construction demande `FAMILLY_KEYSTORE_B64` et `FAMILLY_STORE_PASSWORD`. Le profil facultatif `--profile redis` active le service Redis pour Pub/Sub si vous définissez aussi `FAMILLY_RELAY_REDIS_URL=redis://familly-redis:6379/0`. Gardez le relais et Redis sur le réseau privé.

Pour démarrer uniquement le relais depuis ce même dossier, utilisez les commandes suivantes.

```sh
docker build -t familly-relay ./relay
docker run --rm --name familly-relay --read-only --cap-drop=ALL \
  --security-opt=no-new-privileges -p 127.0.0.1:8080:8080 \
  -e FAMILLY_RELAY_TOKEN \
  -v familly-relay-data:/var/lib/sqlite familly-relay
```

Pour la variante avec push Apple, ajoutez les variables APNs et montez le fichier `.p8` en lecture seule.

- Transmettez les requêtes `GET` et `PUT`, ainsi que `DELETE` pour le partage d’écran et les archives, avec le champ `Authorization` et une longueur explicite pour les envois. Utilisez un certificat valide et reconnu par les téléphones. Le jeton du relais ne doit apparaître ni dans une URL ni dans l’image Docker.
- Désactivez la mise en cache et la journalisation des chemins, en-têtes et corps sur ces routes. Limitez le débit, les connexions simultanées et le temps de lecture. Le [Caddyfile fourni](../deploy/apk/Caddyfile) limite les corps à 8 192 octets par défaut. Il accepte 262 144 octets pour les images et le registre familial, 66 560 pour la publication d’une archive et 4 194 332 pour chaque morceau. Si un autre proxy précède Caddy, appliquez les mêmes limites et transmettez aussi `X-Familly-Archive`, `X-Familly-Approval` et `X-Familly-Removed`.
- Le serveur repose sur [http.server](https://docs.python.org/3/library/http.server), réservé ici à un usage familial privé derrière le proxy. Le proxy fourni désactive ses journaux afin de ne pas conserver les identifiants de canal présents dans les chemins.
- Protégez les volumes et leurs sauvegardes. Chaque canal est initialisé avec une preuve HMAC dérivée de la clé QR/code d’association. Le relais ne stocke que son empreinte. Les anciennes installations peuvent encore s’authentifier avec un jeton global. L’application authentifie chaque décision et la rattache à la demande.

### Sauvegarde et restauration

Utilisez une seule instance du relais. Les deux images Docker activent `FAMILLY_RELAY_REQUIRE_VOLUME=1`. Montez le répertoire entier `/var/lib/sqlite` sur un volume persistant pour le conteneur qui exécute `server.py`. Avec Compose, il s’agit de `familly-relay`. Le compte `65534:65534` doit pouvoir y créer et modifier les fichiers SQLite et leurs journaux. Les images préparent le répertoire avec les droits `0700`.

1. Relevez le chemin affiché au démarrage du relais. Les images privilégient `/var/lib/sqlite/push.sqlite3`. Si seul l’ancien volume est monté avec une base existante, le relais peut encore utiliser `/data/push.sqlite3`.
2. Arrêtez le relais et faites une sauvegarde chiffrée du volume complet hors du conteneur. Conservez ensemble `push.sqlite3` pour les associations, les messages et les autorisations, et `push.sqlite3.archives` pour les archives. Si vous migrez une ancienne installation, suivez la [procédure de copie SQLite](../docs/coolify.md#préserver-les-données-de-lancienne-image). Vérifiez la présence des deux copies si les deux fichiers existaient à la source.
3. Restaurez le même instantané avec le relais arrêté, puis contrôlez les droits du compte de service. Vérifiez que `PRAGMA quick_check` renvoie `ok` sur chaque base. Dans la base des archives, `SELECT count(*), coalesce(sum(size), 0) FROM uploads WHERE publication IS NOT NULL` donne le nombre d’archives publiées et le volume de leurs morceaux en octets, sans afficher leurs identifiants.
4. Redémarrez une seule instance, vérifiez le chemin annoncé et comparez les compteurs avec ceux de la sauvegarde. Les téléphones doivent toujours disposer des clés de déchiffrement pour utiliser les archives.

## Contrat HTTP

### Catalogues par profil enfant

Le parent écrit dans le registre un champ `appSync`. Chaque Android reçoit un annuaire chiffré contenant uniquement les profils associés à cet appareil, les informations de vérification de leur code et leurs règles d’accès aux applications. Lors du retrait du dernier profil, le parent transmet un annuaire vide. Les appareils hors ligne l’appliquent à leur retour. Pour les anciennes familles, `PUT /v1/families/{family}/apps` initialise les autorisations après contrôle de la version.

Chaque couple appareil et profil utilise sa propre preuve `FamillyApps` pour accéder à son catalogue et réserver du temps. Le `GET` sur `/v1/families/apps` renvoie les catalogues chiffrés du profil. Le `PUT` remplace uniquement celui de l’appareil et exige l’autorisation courante. Le relais connaît les identifiants opaques associés au même catalogue. Les catalogues survivent au délai de sept jours des messages. Un retrait renouvelle la clé du profil concerné. Les appareils restants republient leurs applications à la reconnexion.

### Archives Android

Chaque requête utilise HTTPS, l’[authentification du canal](#canaux-des-appareils) et un unique en-tête `X-Familly-Archive` contenant 64 chiffres hexadécimaux minuscules. Cette preuve est distincte de la clé de chiffrement. L’emplacement `slot` correspond aux 32 premiers chiffres hexadécimaux du SHA-256 des 32 octets de la preuve. Des appareils sur des canaux différents peuvent lire et publier dans le même emplacement s’ils possèdent la même preuve. Le relais accepte les nouveaux canaux au premier accès. Limitez donc les créations et le trafic au niveau du proxy si le service est exposé publiquement.

Le relais voit les identifiants de transfert, le numéro de version, les tailles et les dates. Le manifeste chiffré contient le nom du paquet et les empreintes du certificat et des fichiers. Le téléphone vérifie le contenu et la compatibilité avant l’installation.

L’adresse de base est `/v1/{channel}/apks/{slot}`. Les identifiants `channel`, `slot` et `upload` comportent chacun 32 chiffres hexadécimaux minuscules. Chaque nouvel envoi utilise un identifiant `upload` aléatoire. Les écritures exigent une longueur explicite, sans compression ni `Transfer-Encoding`.

Pour les catalogues, `X-Familly-Approval` identifie la date de première installation sur l’appareil source. Les anciennes archives utilisent la date de l’accord parental. Pour un même envoi, tous les morceaux et la publication utilisent la même date. Les anciens clients peuvent omettre cet en-tête sur `GET` et `PUT`. Le relais attribue alors la valeur interne zéro, comme pour les archives antérieures à la migration. Toute date transmise doit être un entier décimal strictement positif en millisecondes Unix, avec au plus cinq minutes d’avance sur le relais.

| Méthode et chemin relatif | Comportement |
| --- | --- |
| `PUT /{upload}/{index}` | Dépose un morceau chiffré `application/octet-stream` de 1 à 4 194 332 octets, avec un index de 0 à 127. Renvoie 201 au premier dépôt, 204 pour une reprise identique avant publication ou 409 pour une tentative de remplacement. |
| `PUT` à l’adresse de base | Publie un objet `application/json` de 66 560 octets au maximum. Renvoie 201 à la création ou 204 au remplacement. |
| `GET` à l’adresse de base | Renvoie 200 et le dernier objet publié, ou 404 si aucune version n’est disponible. |
| `GET /{upload}/{index}` | Renvoie 200 et le morceau binaire de la version courante. Les morceaux absents, incomplets ou remplacés renvoient 404. |
| `DELETE` à l’adresse de base | Après désinstallation, supprime les archives couvertes par la date de retrait. Les deux en-têtes de date sont obligatoires. La requête est sans corps et renvoie 204, y compris si elle est répétée. |

L’objet de publication contient exactement `version` (entier positif signé sur 64 bits), `upload`, `chunks` (de 1 à 128) et `manifest` (texte base64url canonique sans remplissage de 1 à 65 535 caractères). Le relais vérifie que tous les index de zéro à `chunks - 1` sont présents, sans supplément. La version doit être strictement supérieure à celle déjà publiée. La publication et la suppression des morceaux précédents se font dans une même transaction. Les identifiants d’envois publiés restent réservés jusqu’à l’effacement de leur historique.

Lors d’une désinstallation, l’appareil envoie `X-Familly-Approval` et `X-Familly-Removed`. La date de retrait doit être égale ou postérieure à la date de l’accord. Le relais efface les morceaux, les publications et l’historique de cet emplacement pour tous les accords antérieurs ou égaux à la date de retrait, y compris les envois incomplets. Une suppression transmise en différé préserve les envois liés à un accord plus récent que le retrait.

Le relais conserve durablement la date de retrait la plus récente de chaque emplacement, même vide. Un `GET` ou un `PUT` provenant de n’importe quel canal avec un accord absent ou trop ancien reçoit **410**. Un nouvel accord postérieur au retrait est nécessaire. Le contrôle a lieu dans la transaction d’écriture, y compris pour un morceau en cours de transfert au moment de la suppression. Les sauvegardes hors ligne du volume conservent leur état antérieur. Restaurer un instantané plus ancien peut rétablir les archives et annuler des révocations ultérieures.

| Limite | Valeur |
| --- | --- |
| Archive Android | 512 Mio avant chiffrement, répartis sur 128 morceaux au maximum, avec 28 octets supplémentaires par morceau |
| Morceaux publiés | 6 Gio au total, 1 024 emplacements et 4 096 publications cumulées par emplacement |
| Emplacements suivis | 16 384 emplacements distincts, en comptant les publications, les envois incomplets et les révocations. Au plafond, le relais réserve encore la possibilité de supprimer un emplacement existant. |
| Envois incomplets | 2 Gio au total, 64 envois dont 3 au maximum par emplacement |
| Transferts HTTP d’archives | 4 à la fois, lectures et écritures confondues |
| Fichier SQLite des archives | 9 Gio au maximum, hors journaux et base principale |

Les envois incomplets expirent 24 heures après le premier morceau. Le nettoyage s’exécute au démarrage puis à intervalles d’une minute. Si les trois places d’un même emplacement sont occupées, une nouvelle tentative peut remplacer l’envoi incomplet le moins récemment actif après cinq minutes d’inactivité. Chaque morceau accepté, y compris la reprise à l’identique, relance ce délai de cinq minutes. Si les trois envois sont encore actifs, le relais renvoie 429.

La version publiée reste disponible jusqu’à son remplacement ou à la réception d’une suppression autorisée. La suppression d’une association seule ne purge pas l’archive.

En cas de réponse **403**, vérifiez la preuve d’archive. Après un **409** ou la disparition d’un morceau en cours de lecture, relisez la version publiée avant de reprendre le transfert. Un **429** indique un plafond de transferts, d’envois, d’emplacements ou de versions. Un **507** indique un quota de stockage atteint ou un manque d’espace. Surveillez aussi l’espace libre du volume. Pour accepter un morceau, le relais réserve, en plus de sa taille, 128 Mio et deux fois la taille cumulée des envois de l’emplacement le plus volumineux, en tenant compte du morceau reçu. Cette marge sert aux journaux et à la réorganisation de SQLite.

### Registre familial

Chaque famille a une adresse `/v1/families/{id}`. Les identifiants de famille et de demande d’association contiennent 32 chiffres hexadécimaux minuscules. Les requêtes utilisent HTTPS et un seul en-tête `Authorization`. `FamillyParent <jeton>` donne accès à la gestion de la famille et `FamillyJoin <jeton>` sert à rejoindre la famille. Les deux jetons distincts contiennent chacun 64 chiffres hexadécimaux minuscules. SQLite ne conserve que leurs empreintes. Le jeton global `Bearer` et les preuves de canal ne donnent aucun accès au registre.

Les écritures exigent un objet JSON UTF-8, le type `application/json` et un `Content-Length` de 262 144 octets au maximum. Le registre chiffré `roster` accepte de 1 à 65 536 caractères. Une enveloppe `payload` ou `reply` accepte de 1 à 8 192 caractères. Ces champs utilisent l’alphabet base64url sans remplissage. La clé publique `publicKey` utilise 43 caractères de cet alphabet et son étiquette d’authentification `publicKeyTag` contient 64 chiffres hexadécimaux minuscules. L’application vérifie cette étiquette avant d’envoyer sa demande.

| Méthode et chemin relatif à la famille | Accès | Comportement |
| --- | --- | --- |
| `PUT` à l’adresse de la famille | Parent | Crée la famille avec `joinToken`, `publicKey`, `publicKeyTag` et `roster`. Pour restaurer sa copie chiffrée, le parent peut aussi fournir sa `version` d’origine. Renvoie 201 ou 409 si la famille existe. |
| `GET` à l’adresse de la famille | Association | Renvoie uniquement `publicKey` et `publicKeyTag`. |
| `GET` à l’adresse de la famille | Parent | Renvoie aussi `roster`, `version` (1 par défaut à la création) et `pending`, une liste d’objets avec `id` et `payload`. |
| `PUT /joins/{id}` | Association | Dépose `payload`. Une nouvelle écriture identique renvoie 204, une modification renvoie 409. |
| `GET /joins/{id}` | Association | Renvoie `reply` avec la valeur `null` pendant l’attente, puis une enveloppe chiffrée ou `denied`. Une demande absente ou expirée renvoie 404. |
| `PUT /roster` | Parent | Fournit la dernière `version` lue, le nouveau `roster` et `decisions`, une liste éventuellement vide d’objets avec `id` et `reply`. Le relais applique l’ensemble, incrémente la version et renvoie 204. |

Si un autre parent a modifié la liste ou si une décision ne correspond plus à une demande en attente, le relais refuse toute la mise à jour avec le statut 409. Le parent relit la famille avant de réessayer. Les nouvelles demandes d’association ne changent pas la version du registre.

Une demande en attente expire après sept jours. Sa réponse reste disponible sept jours à partir de la décision. Le relais conserve chaque famille pendant 365 jours à compter du dernier accès parental réussi. Il accepte 1 024 familles et 4 096 demandes au total, avec 64 demandes conservées par famille dont 16 en attente. Un dépassement de capacité renvoie 429.

### Canaux des appareils

Chaque appel comporte `Authorization: Familly <preuve-du-canal>`; les anciens clients peuvent employer `Authorization: Bearer <jeton>`. Les paramètres `channel`, `id` et `device` comportent chacun exactement 32 chiffres hexadécimaux minuscules. Le segment `direction` vaut `requests` ou `answers`. Tous les envois exigent un `Content-Length` explicite. Les messages et les inscriptions utilisent un corps `text/plain` de 1 à 8 192 octets ASCII.

| Méthode et chemin | Résultat |
| --- | --- |
| `PUT /v1/{channel}/{direction}/{id}` | Écrit un message et renvoie 204. Une décision d’installation différente de celle déjà enregistrée renvoie 409. |
| `GET /v1/{channel}/{direction}` | Renvoie le statut 200, un `ETag` et un tableau JSON de chaînes, de la dernière écriture à la plus ancienne. Une file vide renvoie `[]`. La lecture conserve les messages. |
| `GET /v1/{channel}/pub/sub/{direction}` | Avec `If-None-Match`, attend un changement pendant `Prefer: wait=N` secondes (1 à 30, 5 par défaut). Renvoie 204 et l’`ETag` courant en cas de changement ou sans version initiale, 304 si le contenu reste identique. Aucun corps. Limite de 32 attentes simultanées partagée avec les anciens clients, puis 429. |
| `GET /v1/{channel}/answers` avec `Prefer: wait=20` | Renvoie un tableau et son `ETag`. Avec `If-None-Match` et le même contenu, attend jusqu’à 20 secondes une modification sur ce canal. Le statut 304 indique que le contenu reste identique. Le relais accepte 32 lectures de ce type simultanées et renvoie 429 au-delà. |
| `PUT /v1/{channel}/push/{device}` | Inscrit ou actualise un appareil avec `redis:poll`, `apns:<jeton hexadécimal>` ou `apns-sandbox:<jeton hexadécimal>`. Le corps `off` désinscrit cet appareil. Renvoie le statut 204. |
| `PUT /v1/{channel}/screen` | Remplace l’image du canal par une enveloppe chiffrée `application/octet-stream` de 37 à 262 144 octets. Renvoie le statut 204. |
| `GET /v1/{channel}/screen` | Renvoie le statut 200 avec l’enveloppe binaire `application/octet-stream` et son `ETag`, 204 en l’absence d’image récente ou 304 si l’image est inchangée. Une lecture signale une consultation pendant quatre secondes, uniquement en mémoire. |
| `GET /v1/{channel}/screen/viewer` | Renvoie le statut 200 et le texte `active` si une vue a demandé une image dans les quatre dernières secondes, sinon 204. Cette lecture ne prolonge ni le signal ni la durée de vie de l’image. |
| `DELETE /v1/{channel}/screen` | Efface l’image et le signal de consultation et annule les envois en cours de réception. Renvoie le statut 204 même si l’image est déjà absente. |

Ces lectures et suppressions sont sans paramètres ni corps. En mode **Jusqu’au verrouillage**, l’Android de l’enfant vérifie la présence d’un parent toutes les deux secondes pendant la session autorisée. Sans consultation récente, il suspend la production et l’envoi d’images. Le relais peut garder la requête `/screen/viewer` ouverte jusqu’à 1,5 seconde pour signaler immédiatement l’ouverture de la vue.

Le lecteur envoie `Prefer: wait=1` et, dès la deuxième image, `If-None-Match` avec le dernier `ETag`. Le relais livre immédiatement toute nouvelle image disponible ou attend au maximum une seconde. Plusieurs lecteurs peuvent être réveillés par le même envoi. Un statut 304 économise le transfert d’une image identique sans prolonger sa validité. La suppression interrompt les attentes. Les lectures et envois réussis peuvent réutiliser la connexion HTTP/1.1. Les anciens clients restent compatibles.

Le relais accepte 32 canaux de consultation simultanés, y compris en attente. Quatre lectures au maximum peuvent attendre la première image afin de laisser des places aux envois. Déployez le relais avant la mise à jour Android. Si la route `/screen/viewer` est absente, le partage prolongé s’arrête. Le mode de deux minutes ne dépend pas de cette route.

La demande de partage utilise l’identifiant fixe `5c000000000000000000000000000001` dans `answers` et sa réponse utilise le même emplacement dans `requests`. Chaque enveloppe chiffrée contient un identifiant de demande distinct. Android ignore une demande traitée ou vieille de deux minutes. Les réponses réveillent les abonnements sans déclencher d’alerte d’installation. Seule la confirmation locale dans Android autorise une nouvelle capture.

La réinitialisation d’usine utilise l’emplacement `af000000000000000000000000000001` dans `answers`. Seul un Android géré disposant du droit d’effacement annonce un `resetNonce` aléatoire dans son rapport chiffré `device-state`. Le parent renvoie cette valeur dans le champ `nonce` de l’enveloppe `factory-reset`, avec `issued` en millisecondes Unix. À la réception, l’appareil invalide la valeur correspondante avant tout effacement. Il rejette une commande vieille de cinq minutes ou plus, ou datée de plus de dix secondes dans le futur. Le parent ne renvoie jamais cette commande automatiquement. Le statut HTTP confirme uniquement le dépôt sur le relais.

Le relais accepte jusqu’à 32 canaux de partage simultanés (8 Mio d’images au maximum) et huit transferts d’images à la fois. Si un plafond est atteint, la suppression d’une image reste disponible. L’arrêt du partage sur le téléphone émetteur doit interrompre la capture et les envois avant la requête de suppression. Le relais ne peut pas déclencher une capture et ne conserve aucun historique du partage.

L’identifiant `device` est aléatoire et stable sur le téléphone du parent. Aucune route ne permet de lire les inscriptions. Elles expirent après 90 jours sans renouvellement. Le relais accepte huit appareils par canal et 1 024 inscriptions au total.

Dans `answers`, la première décision reçue pour un UUIDv4 sans tirets fait foi tant qu’elle reste dans la file. Un nouvel envoi strictement identique renvoie 204 sans prolonger la conservation. Une autre enveloppe renvoie 409 et le parent doit relire la décision enregistrée. Pour les autres messages, la réécriture du même identifiant dans le même canal et le même sens remplace le contenu et relance son délai de sept jours. La file conserve les 32 dernières écritures distinctes par canal et par sens, avec une limite de 2 048 messages sur l’ensemble du serveur. Quand une limite est atteinte, le message le plus ancien est évincé.

Une nouvelle demande ajoute une alerte à la file SQLite de chaque appareil inscrit avec `redis:poll`. Ce libellé est conservé pour les clients existants. La file contient au plus 32 alertes et expire sept jours après le dernier ajout. Pour les appareils inscrits avec APNs, elle déclenche un envoi APNs en arrière-plan. Les synchronisations répétées de la même demande n’ajoutent aucune alerte tant que la demande est conservée. Une réponse annule les envois encore en attente. En cas d’erreur temporaire, le relais réessaie à intervalles croissants, jusqu’à six tentatives dans l’heure. Les jetons déclarés invalides sont supprimés. Les fournisseurs peuvent regrouper ou perdre une alerte. Un arrêt après l’envoi et avant l’enregistrement du succès peut entraîner un doublon.

Un jeton de relais absent ou incorrect donne le statut 401. Un chemin invalide donne 404. Pour un envoi refusé, les statuts 400, 411, 413 et 415 indiquent respectivement un corps ou un en-tête invalide, une longueur manquante, un message trop volumineux et un type de contenu incorrect. Le statut 429 signale une limite d’inscriptions, de canaux de partage ou de transferts simultanés. Le statut 503 indique un fournisseur désactivé.
