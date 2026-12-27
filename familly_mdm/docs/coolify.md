# Publier Familly MDM avec Coolify

Le dépôt utilise la branche `main` pour diffuser le gestionnaire Android `org.familly.mdm` et l’application parent `org.familly.mdm.parent`. Coolify compile Flutter, exécute les tests, signe les deux APK et redéploie Caddy et le relais familial dans la même application. Le téléphone de l’enfant vérifie lui-même les mises à jour. Le relais conserve son registre et ses alertes dans le volume SQLite de l’application.

## Publication sur chaque push

L’application `familly-mdm-apk` du projet `mdm`, environnement `production`, utilise l’intégration GitHub App. Une fois la configuration initiale effectuée, un push vers `main` déclenche le déploiement. Dans Coolify, consultez **Deployment Logs** et vérifiez le commit publié, puis [contrôlez les fichiers en ligne](#vérifier-un-déploiement). Aucun jeton Coolify dans GitHub Actions ni second webhook manuel n’est nécessaire.

## Configuration avec GitHub App

1. Dans le projet `mdm`, créez une application via [l’intégration GitHub de Coolify](https://coolify.io/docs/applications/sources/github/app). Sélectionnez le dépôt `williambastard/familly-mdm`, la branche `main` et un serveur de compilation Linux x86-64 compatible avec Docker BuildKit. Le SDK Android, Flutter et les caches Gradle nécessitent de l’espace disque. Une nouvelle compilation doit pouvoir accéder aux dépôts de paquets.
2. Choisissez les paramètres du tableau ci-dessous. Si Coolify détecte les deux Dockerfiles du dépôt, vérifiez que le chemin résolu est exactement `/familly_mdm/Dockerfile`. Désactivez les déploiements de prévisualisation. Limitez les droits de modification de `main` aux personnes autorisées à diffuser des mises à jour sur tous les appareils gérés. Contrôlez les changements du Dockerfile et des scripts de signature avant fusion.
3. Ajoutez les deux secrets de production indiqués plus bas. Configurez les [secrets Docker BuildKit](https://coolify.io/docs/applications/configuration/environment-variables) avant le premier déploiement. Vérifiez la disponibilité de BuildKit sur le serveur. N’utilisez pas les arguments de compilation pour une clé privée.
4. Configurez [le volume SQLite](#relais-et-notifications), puis cliquez sur **Deploy**. Vérifiez les fichiers publics et le relais, puis contrôlez qu’un prochain push déclenche automatiquement un déploiement. Si le tableau de bord est derrière Cloudflare Access, le webhook signé de l’intégration GitHub doit pouvoir atteindre son point d’entrée. Vérifiez les livraisons du webhook en cas d’absence de déploiement. Maintenez la protection du tableau de bord et de l’API.

| Paramètre | Valeur |
| --- | --- |
| Build Pack | Dockerfile |
| Base Directory | `/familly_mdm` |
| Dockerfile Location | `/Dockerfile` |
| Domaine | `https://mdm.corevault.fr` |
| Port interne | `8080` |
| Contrôle de santé | Intégré au Dockerfile, vérifie `/`, `/version.json`, `/version-parent.json` et une route du relais via Caddy |
| Auto deploy | [Deploy on push (webhooks)](https://coolify.io/docs/applications/sources/github/auto-deploy) |
| Preview deployments | Désactivés |
| Build secrets | Docker BuildKit secrets |
| Build arguments | Gérés manuellement par le Dockerfile |

Le Dockerfile utilise un contexte relatif au [répertoire de base Coolify](https://coolify.io/docs/applications/builds/dockerfile). Aucune clé de l’API Coolify ou GitHub n’est nécessaire dans le conteneur.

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

Dans Docker, `deploy/apk/build.sh` compile les deux APK sans clé avec `-PfamillyIsolatedBuild=true`. La compilation de Familly Parent ajoute `-PfamillyParentOnly=true` et utilise son propre manifeste. Une étape sans réseau décode la clé dans un système de fichiers temporaire, signe les deux APK, vérifie leur identité et contrôle les autorisations du manifeste final de Familly Parent avant publication. Pour [signer localement avec Gradle](../README.md#construire-et-vérifier), utilisez le fichier PKCS#12 et son mot de passe hors du dépôt.

## Relais et notifications

Le site conserve son domaine `https://mdm.corevault.fr`. [Caddy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) écoute sur le port 8080 et transmet uniquement `/v1/*` au relais local sur `127.0.0.1:8081`. Le proxy conserve le chemin et l’en-tête d’autorisation. Limitez le débit de ces routes et désactivez leur mise en cache ainsi que la journalisation des chemins et des corps.

1. Dans **familly-mdm-apk**, laissez `FAMILLY_RELAY_UPSTREAM` vide ou absente pour démarrer le relais intégré. Dans la [ressource SQLite de Coolify](https://coolify.io/docs/databases/sqlite), vérifiez que le volume est initialisé. Dans **General → Connect application**, reliez **familly-mdm-apk** au chemin `/var/lib/sqlite`. Réutilisez le même volume à chaque déploiement, sans le partager avec les prévisualisations. Le répertoire doit être inscriptible par l’UID 65534.
2. Conservez `FAMILLY_RELAY_DB=/var/lib/sqlite/push.sqlite3` à l’exécution. Ce fichier contient les familles, les demandes d’association, les messages, les preuves d’accès aux canaux, les inscriptions, les alertes et les décisions Managed Google Play. Les archives chiffrées utilisent le fichier SQLite voisin `push.sqlite3.archives`. Sauvegardez les deux fichiers. Utilisez une seule instance du relais. Les images Docker refusent un stockage temporaire.
3. Redis est facultatif. Pour un relais unique, vous pouvez laisser `FAMILLY_RELAY_REDIS_URL` vide. Si vous conservez [Redis Pub/Sub](../relay/README.md#synchronisation-pubsub), limitez les échanges au réseau privé et aux canaux `familly:sync:*`. Le proxy doit laisser passer les requêtes `GET /v1/{channel}/pub/sub/{direction}` avec un délai supérieur à 30 secondes. Pour les alertes locales sur iPhone, compilez sans `ios/Flutter/Push.xcconfig`. Pour la variante avec push Apple, activez [Push Notifications](https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns) pour `org.familly.mdm.parent`, actualisez le profil de signature puis copiez `ios/Flutter/Push.xcconfig.example` dans `ios/Flutter/Push.xcconfig` avant la compilation. Choisissez `development` pour le profil Apple Development, y compris une IPA de développement, ou `production` pour TestFlight et l’App Store. Utilisez la clé du même environnement sur le relais.
4. Vérifiez le parcours sur deux appareils associés. Android reçoit une alerte lors de la synchronisation, au premier plan ou périodique. Sur iPhone, vérifiez l’alerte locale lors de la synchronisation ou le push Apple selon le profil choisi. Testez le refus puis l’accord sur de nouvelles demandes. En cas d’indisponibilité des alertes, les demandes restent accessibles par synchronisation.

Pour utiliser un **relais séparé**, déployez `/familly_mdm/relay/Dockerfile` avec le contexte `/familly_mdm/relay`. Configurez le volume SQLite et, si nécessaire, les clés APNs sur ce relais. Dans le conteneur du site, une valeur de `FAMILLY_RELAY_UPSTREAM` différente de `127.0.0.1:8081` désactive le relais intégré. Indiquez le nom DNS privé et le port du relais, comme `familly-relay:8080` dans [compose.yaml](../compose.yaml). N’y indiquez ni le domaine public ni l’adresse de Redis.

### Préserver les données de l’ancienne image

**Avant de remplacer le conteneur**, vérifiez où il écrit. Si la base est encore dans `/data/push.sqlite3` et que le volume cible est déjà monté, suspendez les écritures des téléphones. Dans le terminal du conteneur actuel, copiez la base et ses éventuelles archives avec la commande ci-dessous. Elle utilise la sauvegarde en ligne de SQLite, vérifie la copie et refuse de remplacer un fichier existant. Si le montage manque, sauvegardez d’abord les fichiers hors du conteneur sur le serveur. Ajouter le montage en redéployant ferait disparaître les anciens fichiers locaux.

```sh
python - <<'PYTHON'
import os, sqlite3, tempfile
from contextlib import closing
from pathlib import Path
os.umask(0o077)
dest = Path("/var/lib/sqlite")
if not any(line.split()[1] == str(dest) for line in open("/proc/self/mounts")):
    raise SystemExit("Volume SQLite absent")
for name in ("push.sqlite3", "push.sqlite3.archives"):
    src = Path("/data") / name
    if not src.is_file() and name.endswith(".archives"):
        continue
    with tempfile.TemporaryDirectory(dir=dest) as directory:
        tmp = Path(directory) / name
        with closing(sqlite3.connect(src.as_uri() + "?mode=ro", uri=True)) as old, closing(sqlite3.connect(tmp)) as new:
            old.backup(new)
            if new.execute("PRAGMA quick_check").fetchall() != [("ok",)]:
                raise SystemExit("Copie invalide")
        os.link(tmp, dest / name)
        print("Copie vérifiée", dest / name)
PYTHON
```

Après déploiement, vérifiez le chemin de la base dans les journaux du relais et comparez les compteurs avant et après le remplacement. Dans le nouveau conteneur, exécutez la commande suivante.

```sh
python -c 'import sqlite3; db=sqlite3.connect("file:/var/lib/sqlite/push.sqlite3?mode=ro",uri=True); print(db.execute("PRAGMA quick_check").fetchone(), [(t,db.execute("SELECT COUNT(*) FROM "+t).fetchone()[0]) for t in ("families","family_joins","messages","channel_auth","devices","poll_alerts")])'
```

Si le conteneur précédent avait déjà perdu le registre, utilisez [la copie du téléphone parent le plus à jour](../README.md#code-famille-et-groupes-enfants). Les anciennes files Redis ne contenaient que des alertes génériques. Synchronisez les téléphones avant la bascule pour les relever.

### Vérifier le routage du relais

Interrogez une route valide sans jeton, avec un canal fictif.

```sh
curl -sS -o /dev/null -w '%{http_code}\n' https://mdm.corevault.fr/v1/00000000000000000000000000000000/requests
```

Le résultat attendu est `401`. Le chemin incomplet `/v1/` renvoie `404`. En cas de `502`, vérifiez les journaux de démarrage, la valeur de `FAMILLY_RELAY_UPSTREAM` et les droits d’écriture dans `/var/lib/sqlite`. Dans le terminal du conteneur, `python -EBs /app/healthcheck.py` contrôle la page, les deux manifestes Android et le relais. En cas de réponse `503` lors de l’inscription au push Apple, contrôlez la configuration APNs.

## Diffuser Familly MDM sur iPhone

Le serveur Linux construit l’APK. L’IPA de **Familly MDM** est exportée séparément sur un Mac, avec un profil Apple qui inclut les [iPhone enregistrés](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices). Le profil embarqué contient les identifiants de ces appareils. Gardez l’IPA hors de Git et réservez le mot de passe de téléchargement aux parents concernés.

1. Depuis `familly_mdm/` sur le Mac, créez l’archive signée puis [exportez l’IPA du site](../tool/export_parent_ipa.py).

   ```sh
   flutter build ipa --release --export-method development
   python3 -B tool/export_parent_ipa.py
   ```

   Si Flutter crée bien `build/ios/archive/Runner.xcarchive` puis échoue à l’export parce que le Mac ne figure pas dans le profil, lancez uniquement la deuxième commande. Elle réutilise la signature automatique avec les profils disponibles, vérifie la signature de l’application exportée, son identifiant et la validité du profil avant de remplacer `build/ios/parent/familly-parent.ipa`. En cas d’échec de la compilation elle-même, ne republiez pas une archive antérieure.

2. Dans Coolify, montez le dossier contenant uniquement `familly-parent.ipa` en lecture seule sous `/srv/ios` dans le service du site. L’UID 65534 doit pouvoir lire le fichier. Avec Docker Compose, le montage de `./build/ios/parent` est déjà prévu. Ne placez aucun fichier iOS dans `/srv/release`.
3. Créez un mot de passe de téléchargement distinct des comptes de l’application. Lancez `caddy hash-password` en mode interactif et copiez uniquement [l’empreinte bcrypt](https://caddyserver.com/docs/caddyfile/directives/basic_auth) dans `FAMILLY_IOS_PASSWORD_HASH`. Choisissez **Runtime** et **Literal** dans Coolify pour conserver les caractères `$`. Avec Compose, utilisez des guillemets simples dans le fichier `.env`.
4. Redémarrez le service derrière HTTPS. Le site vérifie la structure de l’export et l’identifiant `org.familly.mdm.parent` au démarrage. Il affiche la version de l’IPA indépendamment de celle de l’APK. Sans fichier conforme ou sans empreinte, le bouton propose le projet ZIP à compiler sur Mac et la route IPA renvoie `404`.
5. Vérifiez que `curl -I https://mdm.corevault.fr/familly-parent.ipa` renvoie `401`, puis que `curl -I -u parent https://mdm.corevault.fr/familly-parent.ipa` renvoie `200` après saisie du mot de passe. Testez [l’installation sur Mac](../README.md#utiliser-familly-mdm-sur-iphone) avec un iPhone enregistré. Renouvelez l’export avant l’expiration du profil ou pour ajouter un iPhone, puis redémarrez le service.

## Première installation

Après activation du domaine, ouvrez [la page de téléchargement](https://mdm.corevault.fr/).

- **Parent sur Android** — Téléchargez [Familly Parent](https://mdm.corevault.fr/familly-parent.apk). Cette application vérifie les versions dans `/version-parent.json`. Les mises à jour restent manuelles. Pour mettre à jour une installation existante de [Familly MDM](https://mdm.corevault.fr/familly-mdm.apk), utilisez le même paquet afin de conserver les associations. Le [guide parent](../README.md#installer-familly-parent-sur-android) explique le changement d’application.
- **iPhone** — Sur le Mac, suivez les [instructions de Familly MDM](../README.md#utiliser-familly-mdm-sur-iphone). Choisissez **Parent** ou **Enfant** au premier lancement. Le mode Enfant permet les demandes App Store et ne verrouille pas le système.
- **Android enfant entièrement géré** — Utilisez le [QR d’inscription](https://mdm.corevault.fr/provision.png) de la version courante sur un appareil neuf ou déjà réinitialisé. Suivez le [guide de provisionnement](provisionnement.md). Une réinitialisation efface les données. Sauvegardez-les avant toute opération. Vérifiez **Accord parental requis** après la création du compte.

Le QR vise exclusivement Familly MDM et change avec le fichier signé. Il vise le nom versionné servi par la publication courante. Après un déploiement, rechargez la page avant de scanner le QR. Les téléphones déjà inscrits n’ont pas à le scanner de nouveau.

Les anciennes versions sans mécanisme de mise à jour nécessitent une première installation supervisée avec la même signature. Un APK de débogage ne peut pas être remplacé directement par la version de diffusion. Testez d’abord sur un appareil dédié. Le retrait du gestionnaire peut nécessiter une réinitialisation.

## Fonctionnement des mises à jour

Le [hook Git de version](../README.md#version-automatique) augmente la version dans `pubspec.yaml` au moment du commit. Coolify reprend le nom visible avant le `+` pour les deux APK, la page de téléchargement, `version.json` et `version-parent.json`. Pour les mises à jour Android, la compilation remplace le numéro après le `+` par un `versionCode` calculé en secondes UTC depuis le 1er janvier 2020. Gardez une horloge synchronisée et un seul pipeline de production. Pour annuler une version erronée sur les téléphones, publiez une correction avec un numéro supérieur. Un retour à une ancienne image Coolify ne rétrograde pas les appareils.

Sur les Android du parent et de l’enfant, l’APK de diffusion compilé avec `FAMILLY_UPDATE_ORIGIN` programme une vérification toutes les heures, y compris sur réseau mobile. [Android peut en différer l’exécution](https://developer.android.com/reference/android/app/job/JobInfo.Builder#setPeriodic(long)) pour économiser la batterie ou attendre le réseau. La planification est rétablie au démarrage ou au remplacement de l’application.

Dans **Espace parent → Réglages → Ce téléphone**, **Vérifier les mises à jour** consulte immédiatement le manifeste sur un téléphone parent. Sur le téléphone enfant géré, **Forcer la mise à jour de Familly MDM** vérifie le manifeste et lance immédiatement le téléchargement et l’installation si une version plus récente est publiée. Cette action demande que **Contrôler les installations** soit activé. La vérification automatique reste planifiée toutes les heures.

Le [catalogue des exercices](exercices.md) est publié sous `/exercises/v3/`. Conservez également `/exercises/v1/` et `/exercises/v2/` pour les anciens téléphones. Dans les réglages du téléphone enfant, le bouton d’actualisation de la base lance une vérification immédiate. La mise à jour du catalogue reste active même si **Contrôler les installations** est désactivé. Seule l’installation automatique de l’APK nécessite ce réglage sur un appareil entièrement géré.

Le gestionnaire consulte [version.json](https://mdm.corevault.fr/version.json), ignore les versions égales ou inférieures et refuse les redirections. Il télécharge uniquement l’APK versionné du domaine configuré, puis vérifie la taille, l’empreinte SHA-256, le nom du paquet, la version et le certificat par rapport à celui déjà installé. Le flux des demandes de l’enfant reste séparé. La mise à jour utilise une [session d’installation Android](https://developer.android.com/work/dpc/dedicated-devices/cookbook) réservée au gestionnaire. Si Android demande une confirmation interactive, le gestionnaire annule la session et réessaie lors d’une vérification ultérieure.

## Vérifier un déploiement

Les routes de téléchargement doivent répondre directement en HTTPS sans page de connexion, défi interactif ou mise en cache forcée. Depuis `familly_mdm/`, avec le SDK Android (`ANDROID_HOME`, Build Tools 36.0.0) et Java disponibles, exécutez le contrôle suivant.

```sh
python3 -B tool/verify_release.py
```

Le script vérifie le catalogue d’exercices, la page, l’en-tête du fichier PNG, les deux manifestes, les liens stables et versionnés, la taille, l’empreinte, la signature, le paquet et la version de chaque APK. Pour contrôler un dossier local avant sa mise en ligne, passez son chemin en argument. L’option `--exercises-only` vérifie uniquement la base d’exercices et ne nécessite aucun SDK. Vérifiez le numéro de version sur l’appareil géré dans **Espace parent → Réglages** après la prochaine vérification. Si l’URL change, maintenez l’ancien domaine pendant le déploiement de la version qui contient la nouvelle origine.
