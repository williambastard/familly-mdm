# Publier Familly MDM avec Coolify

Le dépôt utilise la branche `main` pour diffuser le gestionnaire Android `org.familly.mdm`. Coolify compile Flutter, exécute les tests, signe l’APK et redéploie un serveur de fichiers Caddy. Le téléphone de l’enfant vérifie lui-même les mises à jour. Si le relais est configuré, Caddy transmet les demandes chiffrées et les inscriptions aux notifications à un conteneur séparé.

## Publication sur chaque push

L’application `familly-mdm-apk` du projet `mdm`, environnement `production`, utilise l’intégration GitHub App. Une fois la configuration initiale effectuée, un push vers `main` déclenche le déploiement. Dans Coolify, consultez **Deployment Logs** et vérifiez le commit publié, puis [contrôlez les fichiers en ligne](#vérifier-un-déploiement). Aucun jeton Coolify dans GitHub Actions ni second webhook manuel n’est nécessaire.

## Configuration avec GitHub App

1. Dans le projet `mdm`, créez une application via [l’intégration GitHub de Coolify](https://coolify.io/docs/applications/sources/github/app). Sélectionnez le dépôt `williambastard/familly-mdm`, la branche `main` et un serveur de compilation Linux x86-64 compatible avec Docker BuildKit. Le SDK Android, Flutter et les caches Gradle nécessitent de l’espace disque. Une nouvelle compilation doit pouvoir accéder aux dépôts de paquets.
2. Choisissez les paramètres du tableau ci-dessous. Si Coolify détecte les deux Dockerfiles du dépôt, vérifiez que le chemin résolu est exactement `/familly_mdm/Dockerfile`. Désactivez les déploiements de prévisualisation. Limitez les droits de modification de `main` aux personnes autorisées à diffuser des mises à jour sur tous les appareils gérés. Contrôlez les changements du Dockerfile et des scripts de signature avant fusion.
3. Ajoutez les deux secrets de production indiqués plus bas. Configurez les [secrets Docker BuildKit](https://coolify.io/docs/applications/configuration/environment-variables) avant le premier déploiement. Vérifiez la disponibilité de BuildKit sur le serveur. N’utilisez pas les arguments de compilation pour une clé privée.
4. Cliquez sur **Deploy**. Vérifiez les fichiers publics, puis contrôlez qu’un prochain push déclenche automatiquement un déploiement. Si le tableau de bord est derrière Cloudflare Access, le webhook signé de l’intégration GitHub doit pouvoir atteindre son point d’entrée. Vérifiez les livraisons du webhook en cas d’absence de déploiement. Maintenez la protection du tableau de bord et de l’API.

| Paramètre | Valeur |
| --- | --- |
| Build Pack | Dockerfile |
| Base Directory | `/familly_mdm` |
| Dockerfile Location | `/Dockerfile` |
| Domaine | `https://mdm.corevault.fr` |
| Port interne | `8080` |
| Contrôle de santé | Intégré au Dockerfile, GET `/version.json` |
| Auto deploy | [Deploy on push (webhooks)](https://coolify.io/docs/applications/sources/github/auto-deploy) |
| Preview deployments | Désactivés |
| Build secrets | Docker BuildKit secrets |
| Build arguments | Gérés manuellement par le Dockerfile |

Le Dockerfile utilise un contexte relatif au [répertoire de base Coolify](https://coolify.io/docs/applications/builds/dockerfile). Le service `relay/` reste indépendant. Aucune clé de l’API Coolify ou GitHub n’est nécessaire dans le conteneur.

### Signature

Conservez une sauvegarde chiffrée hors du dépôt du fichier PKCS#12 et du mot de passe. Les versions suivantes doivent utiliser la même clé, sous l’alias `familly-mdm`. Une nouvelle clé ne permettrait pas de mettre à jour les installations existantes. Gradle et `tool/publish_apk.py` vérifient la même [empreinte du certificat MDM](../android/mdm-certificate.sha256).

| Variable Coolify | Contenu |
| --- | --- |
| `FAMILLY_KEYSTORE_B64` | Fichier PKCS#12 de diffusion encodé en base64, sur une ligne |
| `FAMILLY_STORE_PASSWORD` | Mot de passe du fichier et de la clé |

[Coolify peut copier les valeurs en prévisualisation lors de leur création en production](https://github.com/coollabsio/coolify/blob/main/app/Models/EnvironmentVariable.php). Pour chacune des deux variables, procédez dans cet ordre.

1. Créez la variable avec la valeur factice `DISABLED`, activez **Build time**, désactivez **Runtime** et choisissez **Literal**.
2. Verrouillez la variable de production avec **Lock**, puis remplacez sa valeur par le secret dans **Production** uniquement.
3. Vérifiez que la prévisualisation conserve `DISABLED` et que la valeur de production est masquée.

Dans Docker, `deploy/apk/build.sh` compile un APK intermédiaire sans clé avec `-PfamillyIsolatedBuild=true`. Une étape sans réseau décode la clé dans un système de fichiers temporaire, signe l’APK et vérifie le certificat avant publication. Pour [signer localement avec Gradle](../README.md#construire-et-vérifier), utilisez le fichier PKCS#12 et son mot de passe hors du dépôt.

## Relais et notifications

Le site conserve son domaine `https://mdm.corevault.fr`. [Caddy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) transmet uniquement `/v1/*` au relais en conservant le chemin et l’en-tête d’autorisation. Le téléchargement de l’APK et des exercices reste indépendant.

1. Déployez une seconde application Dockerfile, répertoire `/familly_mdm/relay`, Dockerfile `/Dockerfile`, port interne 8080, sur le réseau privé du conteneur Caddy. Ne publiez pas son port directement. Dans l’application de téléchargement, définissez la variable d’exécution `FAMILLY_RELAY_UPSTREAM` avec le nom DNS interne du relais et le port, par défaut `familly-relay:8080`. Restreignez l’accès et le débit des routes `/v1/*` au niveau du proxy. Désactivez leur mise en cache et la journalisation des chemins et des corps.
2. Sur le relais, définissez `FAMILLY_RELAY_TOKEN` et `FAMILLY_RELAY_DB=/data/push.sqlite3`. Montez un volume privé inscriptible par l’UID 65534 dans `/data`. Suivez [la configuration du relais](../relay/README.md#activer-les-notifications) pour les clés privées FCM et APNs. Elles restent exclusivement dans ce conteneur. Le jeton du relais est saisi par le parent sur les deux appareils.
3. Pour les parents Android, enregistrez `org.familly.mdm` dans le même projet Firebase que le compte de service. Ajoutez ensemble les quatre variables publiques ci-dessous aux secrets BuildKit de compilation de l’APK. Utilisez les valeurs du client Android correspondant dans `google-services.json`. En local, exportez ces variables avant la compilation. Après un changement des valeurs, reconstruisez sans cache et mettez à jour l’APK du parent. Sans ces valeurs, l’APK fonctionne sans notifications Android. Le téléphone doit disposer des [services Google Play](https://firebase.google.com/docs/cloud-messaging/android/get-started).
4. Pour les parents sur iPhone, activez [Push Notifications](https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns) pour `org.familly.mdm.parent`, actualisez le profil de signature puis copiez `ios/Flutter/Push.xcconfig.example` dans `ios/Flutter/Push.xcconfig` avant la compilation. Choisissez `development` pour le profil Apple Development, y compris une IPA de développement, ou `production` pour TestFlight et l’App Store. Utilisez la clé du même environnement sur le relais.
5. Vérifiez le parcours sur deux appareils associés avec une fiche Google Play. Mettez le parent en arrière-plan et confirmez la réception d’une alerte, puis l’absence de doublon après deux synchronisations. Vérifiez le verrouillage à l’ouverture, le refus, puis l’accord sur une nouvelle demande. Vérifiez aussi l’état du contrôle des installations sur l’enfant. En cas d’indisponibilité des notifications, les demandes restent accessibles par synchronisation.

| Variable publique de compilation | Valeur Firebase |
| --- | --- |
| `FAMILLY_FIREBASE_APP_ID` | `client[].client_info.mobilesdk_app_id` |
| `FAMILLY_FIREBASE_API_KEY` | `client[].api_key[].current_key` |
| `FAMILLY_FIREBASE_PROJECT_ID` | `project_info.project_id` |
| `FAMILLY_FIREBASE_SENDER_ID` | `project_info.project_number` |

### Vérifier le routage du relais

Sans transmettre de jeton, exécutez `curl -sS -o /dev/null -w '%{http_code}\n' https://mdm.corevault.fr/v1/`. Le relais vérifie l’authentification avant le chemin et doit répondre `401`. Un `502` indique un échec du proxy. Vérifiez que le conteneur du relais démarre avec son jeton, que le volume est accessible en écriture et que `FAMILLY_RELAY_UPSTREAM` désigne son nom DNS interne et son port sur le réseau de Caddy. Le contrôle de santé de `/version.json` ne teste pas le relais. Si la synchronisation fonctionne mais que l’inscription aux notifications renvoie `503`, vérifiez les clés du fournisseur concerné sur le relais.

## Première installation

Après activation du domaine, ouvrez [la page de téléchargement](https://mdm.corevault.fr/).

- **Parent** — Téléchargez [l’APK](https://mdm.corevault.fr/familly-mdm.apk), installez-le normalement et choisissez **Parent**. Les mises à jour se font manuellement avec le même lien.
- **Enfant** — Utilisez le [QR d’inscription](https://mdm.corevault.fr/provision.png) de la version courante sur un appareil neuf ou déjà réinitialisé. Suivez le [guide de provisionnement](provisionnement.md). Une réinitialisation efface les données. Sauvegardez-les avant toute opération. Vérifiez **Accord parental requis** après la création du compte.

Le QR change avec le fichier signé. Il vise le nom versionné servi par la publication courante. Après un déploiement, rechargez la page avant de scanner le QR. Les téléphones déjà inscrits n’ont pas à le scanner de nouveau.

Les anciennes versions sans mécanisme de mise à jour nécessitent une première installation supervisée avec la même signature. Un APK de débogage ne peut pas être remplacé directement par la version de diffusion. Testez d’abord sur un appareil dédié. Le retrait du gestionnaire peut nécessiter une réinitialisation.

## Fonctionnement des mises à jour

Le [hook Git de version](../README.md#version-automatique) augmente la version dans `pubspec.yaml` au moment du commit. Coolify reprend le nom visible avant le `+` pour l’APK, la page de téléchargement et `version.json`. Pour les mises à jour Android, la compilation remplace le numéro après le `+` par un `versionCode` calculé en secondes UTC depuis le 1er janvier 2020. Gardez une horloge synchronisée et un seul pipeline de production. Pour annuler une version erronée sur les téléphones, publiez une correction avec un numéro supérieur. Un retour à une ancienne image Coolify ne rétrograde pas les appareils.

Sur les Android du parent et de l’enfant, l’APK de diffusion compilé avec `FAMILLY_UPDATE_ORIGIN` programme une vérification toutes les heures, y compris sur réseau mobile. [Android peut en différer l’exécution](https://developer.android.com/reference/android/app/job/JobInfo.Builder#setPeriodic(long)) pour économiser la batterie ou attendre le réseau. La planification est rétablie au démarrage ou au remplacement de l’application.

Dans **Espace parent → Réglages → Ce téléphone**, le bouton **Vérifier les mises à jour** consulte immédiatement le manifeste sans télécharger l’APK ni modifier la planification. La dernière vérification, automatique ou manuelle, indique la version disponible avec son numéro de compilation, confirme que l’application est à jour ou signale un échec. La vérification reste disponible lorsque **Contrôler les installations** est désactivé.

Le [catalogue des exercices](exercices.md) est publié sous `/exercises/v2/`. Conservez également `/exercises/v1/` pour les anciens téléphones. La mise à jour du catalogue reste active même si **Contrôler les installations** est désactivé. Seule l’installation automatique de l’APK nécessite ce réglage sur un appareil entièrement géré.

Le gestionnaire consulte [version.json](https://mdm.corevault.fr/version.json), ignore les versions égales ou inférieures et refuse les redirections. Il télécharge uniquement l’APK versionné du domaine configuré, puis vérifie la taille, l’empreinte SHA-256, le nom du paquet, la version et le certificat par rapport à celui déjà installé. Le flux des demandes de l’enfant reste séparé. La mise à jour utilise une [session d’installation Android](https://developer.android.com/work/dpc/dedicated-devices/cookbook) réservée au gestionnaire. Si Android demande une confirmation interactive, le gestionnaire annule la session et réessaie lors d’une vérification ultérieure.

## Vérifier un déploiement

Les routes de téléchargement doivent répondre directement en HTTPS sans page de connexion, défi interactif ou mise en cache forcée. Depuis `familly_mdm/`, avec le SDK Android (`ANDROID_HOME`, Build Tools 36.0.0) et Java disponibles, exécutez le contrôle suivant.

```sh
python3 -B tool/verify_release.py
```

Le script vérifie le catalogue d’exercices, la page, l’en-tête du fichier PNG, le manifeste, les deux liens de téléchargement, la taille, l’empreinte, la signature, le paquet et la version de l’APK. Pour contrôler un dossier local avant sa mise en ligne, passez son chemin en argument. L’option `--exercises-only` vérifie uniquement la base d’exercices et ne nécessite aucun SDK. Vérifiez le numéro de version sur l’appareil géré dans **Espace parent → Réglages** après la prochaine vérification. Si l’URL change, maintenez l’ancien domaine pendant le déploiement de la version qui contient la nouvelle origine.
