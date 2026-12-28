# Familly MDM

Sur Android 10 et versions ultérieures, Familly MDM limite le temps d’écran, propose des exercices et contrôle les installations. Le parent peut répondre aux demandes d’installation depuis un Android ou un [iPhone avec Familly MDM](#utiliser-familly-mdm-sur-iphone). Le compte administrateur et son mot de passe sont locaux à chaque téléphone.

**Sauvegardez vos données avant la création du compte sur un téléphone entièrement géré.** L’option **Nettoyer ce téléphone** est cochée par défaut. Elle désinstalle les applications utilisateur avec leurs données. Décochez-la avant de créer le compte si vous souhaitez les garder.

**[Demander une application sur Google Play](#demandes-google-play-et-notifications).** Avec le raccourci activé, l’enfant touche **Installer** dans le Play Store pour prévenir son parent. Si le clic ne précise pas l’application, l’enfant peut partager la fiche avec Familly MDM. Après accord et installation sur un premier Android, [les autres appareils entièrement gérés du même enfant récupèrent automatiquement l’application](#synchronisation-des-applications-android).

## Choisir le mode de gestion

**Pour les organisations éligibles**, [Managed Google Play](docs/managed-google-play.md) permet au relais de rendre l’application disponible dans le catalogue de chaque appareil concerné. Ce mode utilise Android Device Policy et un QR d’inscription distinct. Le relais reçoit l’identifiant du paquet approuvé.

| Téléphone | Installation et possibilités |
| --- | --- |
| Android d’organisation, Managed Google Play | Installation manuelle après accord à distance. Android Device Policy assure la gestion. Les fonctions qui exigent que Familly soit propriétaire de l’appareil restent indisponibles. |
| Enfant, gestion complète | Enrôlement *Device Owner* à la configuration par QR, ou par ADB sur un appareil de test éligible. Nettoyage initial, temps d’écran, appels autorisés pendant la pause, exercices, installation contrôlée et suspension des applications. |
| Enfant, installation ordinaire | Mode limité aux messages, aux demandes et aux refus. Aucun nettoyage, verrouillage du téléphone ou contrôle des installations. |
| Parent sur Android | Sur la [page de téléchargement](https://mdm.corevault.fr/), choisissez **APK Parent** pour une première installation. Familly Parent ouvre directement l’espace parent. |
| Parent sur iPhone | Sur un Mac, [télécharger Familly MDM](https://mdm.corevault.fr/#iphone) pour un iPhone enregistré ou compiler le projet avec Xcode. Choisir **Parent** au premier lancement. |
| Enfant sur iPhone | Installer la même application, puis choisir **Enfant**. Les messages, les demandes App Store et les décisions du parent sont disponibles en mode limité. |

Pour l’Android de l’enfant, suivez [le guide de provisionnement](docs/provisionnement.md). Un téléphone déjà utilisé peut nécessiter une réinitialisation. Sauvegardez vos données avant toute réinitialisation. Seul le parent doit effectuer le premier lancement et définir le mot de passe. Il n’existe pas de récupération du mot de passe par courriel.

## Installer Familly Parent sur Android

Ouvrez `familly-parent.apk` sur le téléphone du parent. Vérifiez le nom **Familly Parent**, créez votre mot de passe puis choisissez **Créer un code Famille** ou **J’ai déjà un code**. Le QR d’inscription Android reste réservé au téléphone de l’enfant.

Si Google Play Protect affiche **Appli bloquée pour protéger votre appareil**, gardez la protection activée et interrompez l’installation. [Google explique ce blocage](https://developers.google.com/android/play-protect/warning-dev-guidance?hl=fr) pour certaines applications téléchargées sur Internet qui déclarent un service d’accessibilité. L’APK Familly MDM inclut ce service pour signaler les tentatives d’installation de l’enfant. Familly Parent n’inclut dans son manifeste ni ce service ni les composants d’administration de l’appareil.

**Vous utilisez déjà Familly MDM en mode Parent ?** Pour une mise à jour qui conserve le compte local, gardez le même APK `familly-mdm.apk`. Familly Parent est une application distincte. Pour passer à celle-ci, rejoignez la famille avec le code existant et validez le nouveau parent depuis l’ancien espace parent. Vérifiez que vous retrouvez les appareils avant de retirer l’ancienne application.

## Où trouver les réglages

| Onglet | Actions |
| --- | --- |
| **Demandes** | Valider les installations, consulter l’historique et envoyer un message. |
| **Enfants** | Ouvrir **Prénom, code et appareils** pour gérer le profil et ses appareils. Choisir le planning et les applications de l’enfant. |
| **Téléphones** | Associer un appareil, régler sa durée locale et ses appels, bloquer l’accès ou gérer les applications installées. |
| **Séries** | Choisir le niveau, le nombre de questions, la limite de séries et les minutes gagnées. |
| **Réglages** | Gérer le relais, les notifications et la sécurité de l’espace parent. |

Les onglets dépendent des appareils associés et du rôle. Sur l’Android géré, ouvrez **Espace parent → Enfants** pour le temps d’écran, les appels et les profils locaux. **Téléphone** regroupe les paramètres Android, le compte Google et les installations. **Séries** donne aussi accès à la base d’exercices.

## Déverrouiller le téléphone parent

Par défaut, en mode **Parent**, la session se verrouille après **30 secondes sans interaction**, y compris en arrière-plan. Toucher l’écran, faire défiler la page ou saisir du texte relance le compteur. Une synchronisation, une notification ou un changement d’application ne le relance pas. Si vous revenez avant la fin des 30 secondes, vous retrouvez l’écran ouvert. Le bouton cadenas verrouille immédiatement la session.

Pour garder la session ouverte sans limite de temps, désactivez **Réglages → Administration → Verrouillage automatique**. Le choix reste enregistré sur ce téléphone. La session se termine quand vous touchez le cadenas ou quand le système ferme complètement l’application. Toute personne ayant accès à l’application ouverte peut alors agir en tant que parent.

Pour utiliser le verrouillage du téléphone, ouvrez d’abord l’espace parent avec le mot de passe administrateur puis activez **Réglages → Administration → Déverrouillage du téléphone**. Sur l’écran de connexion, touchez **Déverrouiller avec le téléphone**. Sur iPhone, utilisez Face ID, Touch ID ou le code. Sur Android, utilisez la biométrie compatible, le code, le schéma ou le mot de passe du téléphone. Le mot de passe administrateur reste disponible.

Toute personne pouvant déverrouiller ce téléphone pourra alors ouvrir l’espace parent. Réservez cette option à votre téléphone personnel. Un changement de mot de passe administrateur ou le passage en mode Enfant désactive cette option. Sur un appareil en mode Enfant, l’administration reste protégée par le mot de passe du parent.

## Administrer la famille depuis l’appareil d’un enfant

1. Sur l’Android ou l’iPhone de l’enfant, ouvrez **Espace parent**, saisissez le mot de passe administrateur de cet appareil et choisissez **Ma famille**.
2. Si cet appareil est déjà associé comme enfant, touchez **Accéder à la famille de cet appareil** puis **Envoyer la demande**. Sinon, utilisez **Rejoindre une famille** avec le code du parent.
3. Sur l’iPhone ou l’Android du parent déjà autorisé, ouvrez **Téléphones**. Comparez le numéro affiché sur les deux écrans et validez la demande de parent. Désormais, toute personne qui connaît le mot de passe administrateur de cet appareil peut gérer toute la famille.

**Ma famille** ouvre les mêmes onglets **Demandes**, **Téléphones** et **Réglages** que sur le téléphone parent. **Cet appareil** donne accès aux commandes locales, même sans réseau. Le passage entre les deux conserve la supervision et les demandes de l’enfant. La session sur son appareil se verrouille après deux minutes ou en quittant l’application. Les notifications parentales en arrière-plan et le déverrouillage par le code ou la biométrie du téléphone restent réservés au téléphone personnel du parent.

Si **Accéder à la famille de cet appareil** ne retrouve plus le code mémorisé et que le parent voit toujours l’appareil, utilisez **Retrouver ma famille**. Scannez le QR actuel du parent dans **Téléphones → Code Famille**, vérifiez l’adresse du relais dans **Options avancées**, puis faites valider la demande par ce parent. L’application met à jour le code mémorisé par l’enfant uniquement si la famille validée contient déjà la même clé d’association. Les profils et la clé de l’appareil sont conservés. Sur une ancienne version, **Ma famille → Rejoindre une famille** permet de demander l’accès parent directement.

Pour supprimer les données parentales de cet appareil tout en gardant la supervision, ouvrez **Ma famille → Réglages → Retirer cet accès parent**. Cette action efface la copie locale. Les autres téléphones conservent leurs accès.

Dans **Téléphones → Maintenance de l’appareil**, chaque parent peut consulter la version d’un Android entièrement géré et compatible, actualiser les exercices et effacer l’historique terminé sur cet Android. Les versions prenant en charge les mises à jour signées permettent aussi de les vérifier et, si la protection est active, de demander leur installation. L’Android doit recevoir la commande dans les quinze minutes. Les autorisations système, le compte Google et l’accessibilité se règlent directement sur l’Android.

## Code Famille et profils enfants

Mettez à jour le relais et tous les téléphones. Utilisez la même adresse HTTPS partout. Le mot de passe administrateur de chaque appareil reste local et doit être choisi par un parent.

1. Sur le premier téléphone, choisissez **Parent**, définissez le mot de passe et touchez **Créer un code Famille**. Si le parent est déjà configuré sans famille, ouvrez **Téléphones → Créer un code Famille**. Nommez le téléphone. Pour un code précis, touchez **Choisir un code Famille personnalisé** et saisissez ses 20 caractères ; sinon laissez ce champ fermé pour en générer un. Le QR code et le code apparaissent ensemble. Chaque parent validé peut les retrouver dans **Téléphones → Code Famille**, y compris après une mise à jour.
2. Sur un autre téléphone parent, choisissez **J’ai déjà un code**. Sur un téléphone enfant, choisissez **Continuer vers le code Famille**. Pour un appareil déjà configuré, choisissez **Rejoindre une famille** dans **Téléphones** sur le parent ou dans **Réglages** sur l’enfant. Nommez l’appareil, touchez **Scanner le QR code** et cadrez le code Famille du parent. Sans caméra, saisissez les 20 caractères avec ou sans tirets. Vérifiez l’adresse du relais puis touchez **Rejoindre** pour envoyer la demande.
3. Depuis un parent déjà associé, ouvrez **Téléphones**. Comparez le numéro de vérification avec celui du nouvel appareil. Un nouveau parent a accès à tous les appareils de la famille et peut approuver d’autres parents. Acceptez uniquement une personne de confiance. Pour un appareil enfant, cochez les profils qui pourront l’utiliser ou créez un profil. L’appareil termine ensuite sa configuration. Laissez les deux espaces parent ouverts pour la synchronisation. Les demandes d’association et les réponses expirent après sept jours.
4. Dans **Enfants → Prénom, code et appareils**, modifiez les appareils de chaque profil. Une tablette peut être partagée entre plusieurs enfants, chacun avec son propre code. Supprimer un profil conserve les associations des appareils avec la famille. La famille accepte jusqu’à dix appareils enfants. Les appareils encore locaux d’un second parent peuvent être ajoutés avec **Partager les appareils locaux avec la famille**.

Le QR code Famille contient uniquement le code d’invitation. Il est distinct du QR d’inscription Android et du QR d’association individuelle. Si le message **Famille introuvable** apparaît, scannez à nouveau le code depuis **Téléphones → Code Famille** sur un parent validé. Comparez l’adresse du relais affichée sur les deux appareils et corrigez-la au besoin dans **Options avancées**.

Si un parent déjà validé voit **Ancien code Famille**, actualisez la famille. Si le relais a perdu sa copie, utilisez **Téléphones → Restaurer le code Famille** sur le téléphone parent le plus à jour. Confirmez la restauration. Le même code, les clés des parents, les appareils et les profils sont conservés. Les demandes d’association encore en attente devront être renvoyées. Une famille déjà présente sur le relais ne peut pas être écrasée. Si aucun parent ne dispose d’une copie locale complète, la création d’un nouveau code reste possible et les autres parents doivent alors demander une nouvelle validation.

Dans **Demandes**, vérifiez les noms des appareils avant de confirmer. Une modification des profils pendant la confirmation annule l’envoi. **Refuser** clôt uniquement les demandes en attente.

- Un accord Google Play peut inclure les autres Android associés exclusivement au même enfant. Pour une demande venant d’une tablette partagée, l’accord reste limité à cette tablette. Utilisez **Installer à distance** depuis la fiche de l’enfant pour inclure ses appareils partagés. Un accord donné localement reste local.
- Sur [Managed Google Play](docs/managed-google-play.md), chaque appareil a sa propre règle. Mettez le relais à jour avant les applications pour que les autorisations manuelles soient reconnues.
- Une demande App Store ne concerne que les appareils iOS associés exclusivement au même enfant. Le téléchargement reste manuel.

Mettez à jour le parent, chaque appareil enfant et le relais. Les appareils synchronisent l’accord pendant sept jours. Chaque nouvelle demande nécessite un nouvel accord. Si deux parents répondent en même temps, la première réponse reçue par le relais pour chaque demande est conservée. Vérifiez l’historique si un appareil signale un conflit.

L’association utilise un registre chiffré. Le code Famille permet de présenter une demande. Seule la validation d’un parent existant transmet les clés parentales à un autre parent. Révoquer le code d’association depuis les réglages de l’appareil enfant invalide son ancienne clé. Retirez aussi l’appareil dans **Téléphones** pour mettre à jour les profils sur tous les appareils parents.

### Le téléphone du parent affiche « Demander une application »

Familly MDM propose les deux rôles sur Android et iPhone. Familly Parent sur Android est réservé au parent. Une mise à jour conserve le rôle déjà enregistré. Si l’écran indique **Mode limité** sur votre propre téléphone, ouvrez **Espace parent**, saisissez le mot de passe local, puis choisissez **Réglages → Passer en mode Parent → Confirmer**. Vous conservez le mot de passe et voyez **Associer un téléphone**. Les anciennes demandes locales restent sur l’appareil et ne sont plus affichées.

Si l’application signale des demandes en cours, terminez-les avant de changer de rôle. Si vous avez généré un code d’association sur ce téléphone par erreur, utilisez **Réglages → Révoquer le code** sur ce téléphone uniquement. Ne révoquez pas le code de l’enfant.

**Accord parental requis** ou **Contrôle désactivé** indique que Familly MDM gère entièrement ce téléphone. Il reste en mode Enfant. Installez l’APK normalement sur le téléphone du parent, sans scanner le QR d’inscription Android.

## Utiliser Familly MDM sur iPhone

Sur un Mac, ouvrez la [rubrique iPhone](https://mdm.corevault.fr/#iphone). Deux cas sont possibles.

- **IPA disponible** — Si votre iPhone figure dans le profil Apple de cette version, téléchargez l’IPA avec l’identifiant `parent` et le mot de passe de téléchargement fourni par la personne qui gère le site. Connectez l’iPhone au Mac et ajoutez l’IPA avec [Apple Configurator ou Device Hub](https://developer.apple.com/documentation/xcode/managing-apps-on-devices). Le fichier téléchargé dans Safari ne s’installe pas directement sur l’iPhone. Pour mettre l’IPA à disposition, consultez le [guide Coolify](docs/coolify.md#diffuser-familly-mdm-sur-iphone).
- **Projet ZIP** — Décompressez l’archive et ouvrez un terminal dans `familly-mdm-main/familly_mdm`. Sur un Mac avec Flutter et Xcode, lancez `flutter pub get` puis `open ios/Runner.xcworkspace`. Dans **Runner → Signing & Capabilities**, sélectionnez votre équipe Apple et un identifiant d’application disponible pour votre équipe. Sélectionnez l’iPhone jumelé puis lancez `flutter run --release -d <identifiant>` avec son identifiant fourni par `flutter devices`. Suivez [le guide Flutter pour iOS](https://docs.flutter.dev/platform-integration/ios/setup) si l’iPhone demande une autorisation.

1. Ouvrez **Familly MDM**. Pour une version de développement, iOS peut demander d’activer le [mode développeur](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device).
2. Choisissez **Parent** et créez le mot de passe de l’iPhone. Créez ou rejoignez la famille en suivant les [étapes d’association](#code-famille-et-profils-enfants).
3. Pour [répondre à une demande](#donner-son-accord-à-distance), utilisez la messagerie ou configurez le même relais familial sur les deux appareils. En mode manuel, copiez le message avant de déverrouiller Familly MDM. Un changement d’application conserve la session tant que le délai d’inactivité choisi dans **Réglages** le permet.
4. Pour recevoir les alertes locales, activez **Réglages → Notifications des demandes** puis touchez **Autoriser** dans la fenêtre iOS. Si vous avez déjà refusé, ouvrez **Réglages iOS → Notifications → Familly MDM**.

Les demandes, les associations, les réglages reçus et la configuration du relais sont chiffrés localement et exclus des sauvegardes de l’iPhone. Conservez votre mot de passe. L’Android de l’enfant conserve les APK, décompte le temps d’écran, propose les exercices et filtre les appels. L’iPhone ne demande aucun profil de gestion MDM.

### Utiliser l’iPhone en mode Enfant

1. Au premier lancement de **Familly MDM**, choisissez **Enfant** et définissez le mot de passe administrateur. Les comptes des versions précédentes restent en mode Parent. Sur un téléphone sans enfant associé, **Réglages → Passer en mode Enfant** conserve le compte et son mot de passe.
2. Scannez ou saisissez le **Code Famille** et choisissez ses profils depuis un parent déjà associé.
3. Verrouillez l’espace parent sur l’iPhone enfant. Copiez le lien de la fiche dans l’App Store et collez-le dans **Demander une application**. Gardez Familly MDM ouverte pour synchroniser la réponse. Le parent peut aussi transmettre la réponse chiffrée par messagerie.
4. Le parent vérifie la fiche dans **Demandes**, puis autorise ou refuse. Après accord, l’enfant peut ouvrir l’App Store depuis l’historique. Le téléchargement reste manuel et les règles d’Apple continuent de s’appliquer.

Cette version ne bloque pas les installations externes et ne verrouille pas le système de l’iPhone enfant. Elle ne contient pas la capacité [Family Controls](https://developer.apple.com/documentation/xcode/configuring-family-controls). Le code d’association, les décisions et les demandes restent protégés sur l’iPhone. Le mode Enfant utilise un accès local distinct du mot de passe administrateur.

### Charger les réglages d’un téléphone enfant

Dans **Téléphones**, touchez **Temps d’écran** ou **Contrôler les installations**. Si les réglages manquent, l’iPhone les demande à l’Android sélectionné avant d’ouvrir le formulaire ou de proposer le changement. Seuls les Android entièrement gérés transmettent ces réglages.

Si l’Android ne répond pas, ouvrez **Espace parent → Réglages → Relais familial** sur cet appareil. Vérifiez que l’adresse correspond à celle de l’iPhone et touchez **Valider**, même si l’adresse est déjà préremplie. Vous pouvez aussi choisir **Configurer le relais** sous le QR d’association. Dans **Demandes**, touchez **Synchroniser maintenant**, puis **Réessayer** sur l’iPhone. Vous pouvez conserver l’association existante.

## Afficher un message sur le téléphone de l’enfant

1. Mettez à jour Familly sur les deux appareils. Associez-les et configurez le même **Relais familial**.
2. Sur l’accueil enfant, touchez **Activer les notifications** pour recevoir les alertes du système. Sur Android, la fenêtre des messages fonctionne aussi sans ces alertes. Si **Afficher les messages pendant les jeux** apparaît, touchez ce bouton, choisissez **Familly MDM** dans les réglages Android et autorisez l’affichage par-dessus les autres applications.
3. Sur le téléphone parent déverrouillé, touchez **Envoyer un message** dans **Demandes**. Si plusieurs appareils sont associés, la bulle dans **Téléphones** permet de présélectionner le destinataire. Vérifiez le destinataire, écrivez jusqu’à 280 caractères ou adaptez une suggestion, puis touchez **Envoyer**. La confirmation indique que le relais a reçu le message. Elle ne confirme pas sa lecture.
4. L’enfant peut toucher **J’ai lu**, puis retrouver le texte dans **Mes notifications**. Les réponses aux demandes d’application s’affichent aussi ici. La liste présente les 32 dernières notifications des dernières 24 heures. Les messages sont chiffrés et un message de plus de 24 heures n’est plus présenté.

Sur **Android entièrement géré par Familly**, dès réception, le texte s’affiche par-dessus l’application en cours, même pendant un jeu en plein écran. **J’ai lu** ramène à l’application précédente. Le mode **Ne pas déranger** et les réglages des notifications continuent à contrôler le son et les alertes Android. La fenêtre reste indépendante de ces réglages. Familly attend le déverrouillage ou la fin d’un appel pour présenter les messages en attente. Pendant une pause, ils s’affichent dans Familly sans lever le blocage. Les décisions d’installation seules n’interrompent pas le jeu.

Sur **Android en mode limité** ou lorsque **Android Device Policy** gère le téléphone, la fenêtre nécessite l’autorisation d’affichage par-dessus les autres applications. [Android peut limiter l’ouverture d’une fenêtre en arrière-plan](https://developer.android.com/guide/components/activities/secure-bal) ou retarder la réception si le système suspend Familly. Les messages restent disponibles dans **Mes notifications**.

Sur **iPhone enfant**, autorisez les notifications, les bannières et l’actualisation en arrière-plan. Dans les réglages de notifications de Familly, sélectionnez **Afficher les aperçus → Si déverrouillé**. La bannière peut alors montrer le dernier nouveau message pendant un jeu. Avec les autres réglages d’aperçu, Familly conserve une alerte générique pour protéger le texte sur l’écran verrouillé. [iOS contrôle la présentation des alertes](https://developer.apple.com/documentation/usernotifications/unnotificationsettings/alertstyle) et choisit quand actualiser les messages. Ouvrez Familly pour les relever immédiatement.

## Bloquer l’accès à distance

1. Mettez à jour les applications du parent et des enfants. [Associez les téléphones](#donner-son-accord-à-distance) et configurez le même **Relais familial** dans **Réglages** sur chacun. Seuls les Android entièrement gérés (*Device Owner*) peuvent appliquer le blocage.
2. Dans **Téléphones**, touchez **Bloquer le téléphone** ou **Débloquer le téléphone** sous le nom de l’enfant. La commande part immédiatement, même si les réglages de l’enfant ne sont pas encore chargés.
3. Le téléphone applique automatiquement la commande dès réception, sans demander d’accord. **Blocage en cours** et **Déblocage en cours** indiquent que le parent n’a pas encore reçu le retour automatique de l’appareil. Si l’Android est hors ligne, il appliquera la dernière commande à sa reconnexion.
4. Pour agir sur plusieurs appareils, choisissez **Bloquer l’accès** ou **Rétablir l’accès**, cochez les téléphones concernés puis touchez **Bloquer** ou **Rétablir**. Sans réseau, un parent peut aussi ouvrir **Espace parent** sur l’appareil bloqué avec son mot de passe local et choisir **Rétablir l’accès à ce téléphone**.

Le blocage interrompt le partage d’écran et met le compteur en pause. Les appels autorisés et d’urgence restent accessibles. Ni les exercices, ni le renouvellement du quota, ni un redémarrage ne lèvent le blocage. Après déblocage, le temps d’écran restant s’applique. Si le quota est épuisé, l’écran **Time Out !** reste actif.

## Réinitialiser le téléphone de l’enfant

**Sauvegardez les photos et fichiers avant de continuer.** Le retour aux paramètres d’usine efface définitivement les données locales de tous les utilisateurs, y compris les applications et leurs réglages. Le téléphone devra être configuré et associé de nouveau. Pour lever un blocage sans effacer les données, utilisez **Débloquer le téléphone**.

Seul un Android entièrement géré par Familly (*Device Owner*) et disposant du [droit de réinitialisation](https://developer.android.com/reference/android/app/admin/DeviceAdminInfo#USES_POLICY_WIPE_DATA) peut être effacé. Le blocage dans les paramètres système reste actif. Cette fonction est indisponible sur un iPhone enfant, en mode limité et avec Android Device Policy.

**Si le droit manque après une mise à jour**, ouvrez **Espace parent → Réglages → Administration** sur l’Android de l’enfant. Touchez **Autoriser la réinitialisation** puis vérifiez la [demande d’Android](https://developer.android.com/reference/android/app/admin/DevicePolicyManager#ACTION_ADD_DEVICE_ADMIN) pour Familly MDM. L’accord seul n’efface aucune donnée. Rouvrez l’espace parent pour vérifier le droit. Si Android n’affiche aucune demande ou si vous voyez encore l’ancien message, redémarrez le téléphone et revenez dans ces réglages.

- **Sur l’Android de l’enfant**, ouvrez **Espace parent → Réglages → Administration → Réinitialiser le téléphone**. Ce parcours fonctionne sans réseau.
- **Depuis le téléphone parent Android ou iPhone**, mettez à jour les deux applications, configurez le même relais familial et synchronisez les réglages. Dans **Téléphones**, touchez **Réinitialiser le téléphone** sur la fiche de l’appareil choisi. Le bouton apparaît quand celui-ci a signalé qu’il accepte la commande. L’action concerne un seul appareil, même si plusieurs enfants l’utilisent.

Vérifiez le nom du téléphone, saisissez le mot de passe administrateur de l’appareil que vous avez en main, puis tapez **EFFACER** et touchez **Tout effacer**. L’action est irréversible. Familly ne demande pas l’effacement supplémentaire de l’eSIM, du stockage externe ni des données de [protection contre la réinitialisation](https://developer.android.com/reference/android/app/admin/DevicePolicyManager#WIPE_RESET_PROTECTION_DATA).

À distance, le mot de passe reste sur le téléphone parent. Chaque parent associé peut envoyer la commande. Gardez les codes d’association privés. La commande chiffrée est à usage unique et expire après **5 minutes**. Vérifiez l’heure des deux téléphones. Le relais confirme uniquement la transmission. Si le réseau se coupe pendant l’envoi, vérifiez l’état du téléphone avant toute nouvelle tentative.

## Consulter l’écran d’un téléphone associé

1. Mettez à jour Familly sur les deux téléphones et le [relais](relay/README.md#contrat-http). [Associez les téléphones](#donner-son-accord-à-distance) et configurez le même relais familial.
2. Sur l’iPhone ou l’Android du parent, ouvrez **Téléphones → Voir l’écran** sous le nom de l’enfant. Si aucun partage n’est actif, touchez **Demander le partage**. La demande expire au bout de deux minutes. Le parent peut rouvrir la vue pour vérifier la réponse.
3. Sur l’Android de l’enfant, ouvrez la notification ou l’accueil de Familly. La demande propose **Refuser** ou **Accepter**. En cas d’accord, choisissez **Jusqu’au verrouillage** ou **Pendant 2 minutes**, autorisez les notifications si nécessaire et confirmez dans Android. L’enfant peut aussi commencer de lui-même avec **Partager mon écran**.
4. Choisissez une seule application si possible, puis ouvrez le contenu à montrer. Le direct s’affiche chez le parent en lecture seule, sans son. Les écrans protégés peuvent apparaître en noir. Pendant le même partage, les parents associés peuvent fermer et rouvrir la vue sans nouvelle confirmation. Le direct ne prolonge pas le délai de verrouillage automatique du parent.

La demande et la réponse nécessitent une connexion au relais. Si la notification tarde à arriver, ouvrez Familly sur le téléphone de l’enfant. Une demande sans réponse ne déclenche aucun partage.

Le direct vise jusqu’à **20 images par seconde** sur un écran en mouvement. Si le réseau ralentit, Familly adapte la compression et privilégie l’image la plus récente. La fluidité dépend du téléphone et des deux connexions. Les données mobiles et la batterie sont davantage sollicitées pendant la consultation.

En mode **Jusqu’au verrouillage**, l’envoi des images se suspend quelques secondes après la fermeture de la dernière vue. La notification reste visible et permet d’arrêter le partage. Pour y mettre fin, touchez **Arrêter** dans la notification, **Arrêter le partage** dans Familly ou éteignez l’écran de l’enfant. Le verrouillage, une perte de connexion ou la fin du temps d’écran peuvent aussi interrompre le partage. [Android demande un nouvel accord à chaque nouvelle session](https://developer.android.com/media/grow/media-projection#user_consent). Le déverrouillage ne relance jamais une capture.

## Rétablir l’accès ou modifier un réglage Android

Sur l’Android entièrement géré de l’enfant, ouvrez **Espace parent** et saisissez le mot de passe local.

- Si un parent a bloqué le téléphone, touchez **Rétablir l’accès à ce téléphone**. La limite de temps reste en vigueur.
- Pour rendre le quota du jour, touchez **Réinitialiser le compteur** et confirmez. Sur une tablette à codes, choisissez le profil concerné. Si le temps est partagé entre plusieurs appareils, utilisez la fiche de l’enfant sur le téléphone parent.
- Pour modifier durablement la limite locale, touchez **Modifier le temps d’écran**. Ajustez **Durée par jour**, puis touchez **Enregistrer**. Le temps déjà utilisé reste décompté et la nouvelle limite s’applique aussi aux jours suivants.
- Pour changer un réglage du téléphone, choisissez **Téléphone → Paramètres Android → Ouvrir les paramètres**. Cherchez le réglage voulu, par exemple **Wi-Fi** pour choisir un réseau. Familly ne demande aucune confirmation dans Android.

Les paramètres Android s’ouvrent pour **cinq minutes maximum**. L’espace parent se verrouille et le compteur de l’enfant reste en pause. Le contrôle des installations, les suspensions d’applications et les règles d’appel restent en vigueur. Gardez le téléphone en main pendant la configuration.

Pour terminer, revenez dans Familly, touchez la notification de configuration si elle est visible ou éteignez l’écran. Un nouveau blocage à distance interrompt aussi la configuration. Les règles de l’enfant s’appliquent à nouveau, y compris si son quota est épuisé ou si l’accès est toujours bloqué.

## Connecter un compte Google enfant

Sur l’Android entièrement géré, Familly autorise automatiquement [Family Link pour les enfants](https://play.google.com/store/apps/details?id=com.google.android.apps.kids.familylinkhelper) et [le contrôle parental du système Google](https://play.google.com/store/apps/details?id=com.google.android.gms.supervision). Si le compte est déjà connecté, aucune nouvelle demande Familly n’est nécessaire. Google reste responsable de [la connexion et de la confirmation parentale](https://support.google.com/families/answer/7158477?hl=fr). La présence du composant système ne prouve pas que le compte est supervisé.

Sur le téléphone enfant, ouvrez **Espace parent → Téléphone → Compte Google enfant**. Pour ajouter un compte, choisissez **Continuer avec Google**.

Si **Family Link Supervision** reste sur **Suivant** après la saisie du compte, gardez le téléphone déverrouillé et connecté à Internet.

1. Dans **Compte Google enfant**, touchez **Vérifier les services Google Play**. Si le Play Store propose **Mettre à jour**, lancez la mise à jour et attendez la fin du téléchargement. [Google recommande de vérifier les services Google Play](https://support.google.com/families/answer/7158477?hl=fr-FR) en cas de problème de connexion.
2. Revenez dans Familly, déverrouillez à nouveau l’espace parent et choisissez **Compte Google enfant → Reprendre la supervision**. Si Android ouvre ses paramètres, suivez [le parcours de Google pour un compte existant](https://support.google.com/families/answer/9055704?hl=fr) dans **Google → Tous les services → Enfants et famille → Contrôle parental**.
3. Sélectionnez le compte enfant s’il apparaît. Si la connexion initiale n’a pas enregistré le compte, utilisez **Continuer avec Google**. Terminez les confirmations demandées par Google.

**Gardez le téléphone en main.** Pendant chaque session, Familly autorise les installations depuis les boutiques pendant cinq minutes au maximum. [Cette restriction Android est globale](https://developer.android.com/reference/android/os/UserManager#DISALLOW_INSTALL_APPS). Les sources inconnues restent bloquées si le contrôle des installations est actif. Les nouvelles applications utilisateur non approuvées restent soumises aux contrôles de Familly. Les installations approuvées en parallèle sont différées pendant cette session.

Revenez dans Familly ou éteignez l’écran pour terminer, puis vérifiez **Accord parental requis** avant de rendre le téléphone. Si Google refuse la supervision sur un appareil déjà géré, Familly ne peut pas imposer cette association. Vérifiez le résultat dans Family Link sur le téléphone du parent.

Familly conserve les deux composants système ou fournis par Google Play lors du nettoyage et les exclut des commandes de suspension et de suppression. Il les vérifie au démarrage, à l’installation et lorsque Android lui signale une modification des comptes Google, sans enregistrer d’adresse. Une fiche Play reconnue est autorisée localement. Un APK importé, une application au nom similaire ou un clic sans identifiant suivent les règles habituelles.

## Préparer le téléphone de l’enfant

**Activez les données mobiles avant l’inscription ou la mise à jour.** Sur un appareil entièrement géré, Familly MDM interdit le [mode avion](https://developer.android.com/reference/android/os/UserManager#DISALLOW_AIRPLANE_MODE), les [modifications du réseau mobile](https://developer.android.com/reference/android/os/UserManager#DISALLOW_CONFIG_MOBILE_NETWORKS) et la [réinitialisation du réseau](https://developer.android.com/reference/android/os/UserManager#DISALLOW_NETWORK_RESET). Ces règles restent actives même lorsque le parent désactive le contrôle des installations. Elles ne rallument pas les données déjà coupées. Vérifiez les raccourcis du fabricant et les éventuels avertissements dans **Espace parent → Réglages**.

Le volet de notifications reste accessible, notamment pour arrêter un partage d’écran. **Le raccourci peut encore couper les données mobiles**, même lorsque les paramètres de la SIM sont verrouillés. Les essais sur les émulateurs Android 11 et 17 l’ont confirmé. Ce risque existe aussi sur [Android 10](https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android10-release/packages/SystemUI/src/com/android/systemui/qs/tiles/CellularTile.java). Vérifiez le comportement sur chaque modèle.

Android bloque le [retour aux paramètres d’usine depuis les réglages](https://developer.android.com/reference/android/os/UserManager#DISALLOW_FACTORY_RESET). Cette protection ne garantit pas le blocage d’un effacement par le menu de récupération matériel.

**Photos et appareil photo.** Le nettoyage conserve Google Photos, les galeries et les appareils photo reconnus. Familly MDM les protège contre la désinstallation et les exclut des commandes de suspension et de suppression à distance. Une mise à jour réaffiche la galerie masquée par un ancien nettoyage. Si l’application a été entièrement supprimée et ne figure plus dans l’image système, le parent doit la réinstaller. L’enfant peut consulter ses photos pendant le temps autorisé.

1. **Vérifiez le nettoyage dans Espace parent → Téléphone → Accès aux applications.** Il s’exécute une seule fois à la création du compte sur un appareil déjà géré. Il épargne le Play Store, Familly MDM, la téléphonie, l’accueil, les claviers actifs et les services indispensables. Android protège certains paquets. Les applications préinstallées facultatives reconnues sont [masquées](https://developer.android.com/reference/android/app/admin/DevicePolicyManager#setApplicationHidden(android.content.ComponentName,%20java.lang.String,%20boolean)). Les autres composants système restent en place. Les applications approuvées ensuite sont conservées. Aucun nettoyage n’est lancé par une mise à jour ou un redémarrage.
2. **Ouvrez Espace parent → Enfants → Temps d’écran sur ce même téléphone.** La durée par défaut est de 30 minutes. Le compteur additionne les périodes d’utilisation de tout le téléphone, écran allumé et déverrouillé, hors session administrateur. Après une première utilisation à 9 h, la réserve se renouvelle à 9 h le lendemain, même si les 30 minutes ont été réparties sur plusieurs sessions. Si le téléphone reste en veille jusqu’à 11 h, le cycle suivant commence à 11 h. Le temps inutilisé et les bonus ne se cumulent pas d’une journée à l’autre. Changer la durée conserve le temps déjà consommé. Le suivi est indépendant du contrôle des installations. Le gestionnaire restreint les modifications manuelles de la date, de l’heure et du fuseau horaire.
3. **Configurez les appels.** Entrez un numéro par ligne, puis choisissez **Activer les appels autorisés** dans **Enfants** et acceptez le rôle Android de redirection des appels. Cette opération ferme la session administrateur. Gardez le composeur Téléphone préinstallé par défaut. En l’absence du rôle ou si la liste est vide, seuls les appels d’urgence sont prévus pendant la pause. Le parent peut aussi accorder ce rôle quand le quota est épuisé. L’app ne lance pas de composeur libre. Le [filtre Android](https://developer.android.com/reference/android/telecom/CallRedirectionService) concerne les nouveaux appels sortants classiques. Il ne couvre ni les appels entrants, ni ceux déjà en cours, ni les appels avec passerelle. Les urgences restent gérées par Android. Si le fabricant ne propose pas l’interface d’urgence depuis l’application, utilisez le bouton d’urgence sur l’écran de verrouillage Android.
4. Dans **Séries → Niveau et bonus**, activez **Gagner du temps** si vous le souhaitez. Choisissez le niveau du CE2 à la 4ᵉ, le nombre de **Questions par série**, le nombre de **Séries bonus par jour** et le **Temps gagné par série**. Par défaut, l’enfant peut gagner un bonus par jour en donnant 20 bonnes réponses. Chaque erreur ajoute une question et affiche la correction sans retirer d’étoile. Avec plusieurs séries, la suivante s’ouvre quand le temps gagné est épuisé. Le compteur de séries se renouvelle avec le temps d’écran. L’option **Séries illimitées** conserve le fonctionnement de l’ancien réglage **Répéter le bonus**.
5. **Consultez la base d’exercices dans Espace parent → Séries.** Chaque niveau propose 20 805 exercices dont 2 600 exercices écrits de français, 2 600 équations, cinq histoires à lire à voix haute et les 15 600 QCM des six matières précédentes. **Un coup de pouce** donne une astuce et un moyen de la retenir. Pour la lecture, les mots reconnus passent en vert et la question de compréhension apparaît à la fin. Après autorisation du micro, le [moteur français intégré](docs/exercices.md#lire-une-histoire-à-voix-haute) reconnaît les mots hors ligne. Passer la lecture conserve les étoiles acquises sans en accorder une nouvelle. Le téléphone mémorise la position dans le tirage pour chaque niveau, même après le renouvellement du quota. Le MDM fournit les mises à jour. Vous pouvez consulter la version et lancer une actualisation sans perdre la question affichée ni les réussites. Sans connexion, le générateur utilise la dernière base valide ou celle fournie avec l’application.

Le [service Android de premier plan](https://developer.android.com/develop/background-work/services/fgs/service-types#system-exempted) conserve le compteur localement. À l’expiration, l’écran **Time Out !** s’ouvre en [mode kiosque Android](https://developer.android.com/work/dpc/dedicated-devices/lock-task-mode). L’espace parent reste protégé par le mot de passe. Vérifiez le comportement du téléphone et des appels après l’inscription et après redémarrage. Un arrêt brutal peut faire perdre les dernières secondes entre deux sauvegardes. Pour modifier ces réglages à distance, mettez à jour les deux applications puis ouvrez **Téléphones → Temps d’écran** pour la durée et les appels ou **Séries** pour les exercices. Choisissez les appareils concernés. Chacun conserve ses autres réglages.

Le déverrouillage d’Android et la saisie du code enfant ou du mot de passe parent ne consomment ni temps d’écran ni bonus, même après une erreur. Le décompte démarre quand l’enfant a accès à l’appareil. Si vous annulez la connexion à **Espace parent**, le profil en cours reprend avec le temps qu’il lui restait. Les autres appareils actifs continuent à utiliser le temps partagé.

## Planning et applications par enfant

[Aperçu de la fiche enfant, des deux plannings et du choix des applications avec des données d’exemple](docs/apercu-enfant.png)

Mettez à jour le relais, Familly Parent et chaque Android géré. Les fonctions de temps partagé et de gestion des applications nécessitent que Familly MDM soit propriétaire de l’appareil enfant. Le parent peut utiliser un iPhone ou un Android. Le mode limité, les iPhone enfants et les appareils administrés par Android Device Policy gardent leurs fonctions habituelles.

1. Dans **Enfants**, touchez **Créer un enfant**. Si la famille n’existe pas encore, créez d’abord son code. Saisissez le prénom et confirmez un code personnel de 4 à 8 chiffres, différent pour chaque enfant. Un ancien profil sans code doit recevoir un code avant de partager un Android avec d’autres enfants.
2. Cochez les appareils de l’enfant. Vous pouvez aussi ouvrir **Téléphones → Profils enfants** pour choisir plusieurs profils sur une tablette. Pour un nouvel appareil, scannez le code Famille depuis celui-ci, puis choisissez les profils en validant la demande sur le parent.
3. Touchez **Planning**. Indiquez de 0 à 1 440 minutes pour chacun des sept jours de la semaine d’école et de la semaine de vacances. **Copier lundi sur les 7 jours** remplit la semaine affichée. Sélectionnez **École**, **Vacances** ou **Dates** pour basculer automatiquement pendant une période de vacances, premier et dernier jours inclus. Touchez **Enregistrer**.
4. Dans **Applications**, cochez les applications accessibles à cet enfant ou ajoutez le lien Google Play d’une future installation. Au départ, **Limiter à ma sélection** est activé et la liste est vide. Un blocage sur un appareil reste prioritaire. Les applications compatibles déjà sauvegardées peuvent se synchroniser automatiquement.
5. Pour une action sur un seul équipement, ouvrez **Téléphones → Applications installées** sur sa fiche. Recherchez le nom ou le paquet. L’interrupteur suspend ou réactive l’application sur cet appareil. La corbeille demande sa désinstallation avec ses données après confirmation. Les applications préinstallées compatibles proposent seulement le blocage. Les composants essentiels, la galerie, l’appareil photo et la supervision restent protégés.

Sur l’Android de l’enfant, ouvrez **Espace parent → Téléphone → Accès aux applications** pour utiliser les mêmes commandes de blocage et de désinstallation sur place. Une désinstallation supprime les données de l’application pour tous les profils de cet appareil.

### Décompte commun

Chaque nouveau profil dispose de 30 min par jour, partagées entre ses Android. Après le déverrouillage d’Android, l’enfant saisit son code dans Familly. Seul son temps est décompté. Verrouiller l’écran, toucher **Fermer mon profil** ou ouvrir l’espace parent ferme la session. Les bonus et le nombre de séries restent propres à chaque enfant sur chaque appareil.

Les anciens groupes conservent leur nom, leurs appareils, leur planning et leur sélection. Ouvrez la fiche de chaque enfant pour lui attribuer un code avant de partager un Android. Sans planning existant, choisissez **Configurer le planning** pour démarrer le décompte commun. Les compteurs locaux antérieurs ne sont pas importés.

Une heure sur le téléphone et la tablette permet par exemple 20 min sur le téléphone puis 40 min sur la tablette. Dix minutes simultanées coûtent 20 min. Le renouvellement a lieu à minuit, heure de Paris. Changer de période ou de durée conserve la consommation du jour. Le relais réserve au maximum 30 secondes par appareil actif et récupère le temps inutilisé à la pause. Une fois le planning reçu, si le relais est inaccessible, chaque Android peut terminer sa réserve puis attend la reconnexion. Une interruption brutale peut coûter le reliquat de la réservation. Les appels d’urgence et l’espace parent restent accessibles.

### Mode punition

Sur l’iPhone ou l’Android du parent, ouvrez **Enfants → Mode punition** sur la fiche concernée. Choisissez les heures et les minutes, puis touchez **Lancer la punition**. La durée initiale va de 1 minute à 24 heures. Par défaut, 15 minutes donnent 15 questions. Pour 5 heures, l’enfant commence avec 300 questions.

- Chaque réponse compte. Une bonne réponse retire une minute, sans descendre sous zéro. Une erreur ajoute une minute, même si le compteur était à zéro.
- Toutes les 15 minutes écoulées depuis le lancement, 10 questions s’ajoutent tant que le questionnaire est en cours. Les intervalles continuent pendant les pauses, y compris si l’écran est éteint. Les réponses modifient le temps restant, jamais la durée déjà écoulée.
- Après la dernière réponse, les ajouts cessent. La punition prend fin quand toutes les questions sont faites **et** que le compteur est à zéro. Un parent peut aussi toucher **Punition en cours → Arrêter la punition**.

Le relais et les applications doivent être à jour. Le profil doit avoir un planning et au moins un Android entièrement géré. Les appareils synchronisent la progression à la connexion, y compris après un redémarrage ou le passage à minuit. Il faut une connexion au relais pour valider chaque réponse et confirmer la fin. Les règles figurent sur l’écran de l’enfant. Les questions utilisent le niveau choisi dans **Séries**, même si les bonus sont désactivés.

Le temps d’écran et les bonus sont en pause pendant la punition. Les appels autorisés et d’urgence restent accessibles. Réinitialiser le temps d’écran ne met pas fin à la punition. Une fois celle-ci terminée, le planning et les éventuels blocages continuent de s’appliquer.

### Suivre le temps restant en direct

Mettez à jour le relais, les Android gérés et l’application parent. Sur l’iPhone ou l’Android du parent, gardez l’espace parent ouvert et déverrouillé.

- Dans **Enfants**, le solde partagé s’actualise chaque seconde. Deux appareils actifs consomment deux secondes par seconde. La fiche inclut la part encore inutilisée des réservations. Le relais signale les démarrages, les pauses et les changements du planning. En cas de coupure, l’estimation s’arrête à la fin de chaque réservation. Sur un ancien relais, la fiche conserve son actualisation périodique.
- Pour un Android sans planning partagé, ouvrez **Téléphones → Temps d’écran**. La fiche indique le temps restant sur l’appareil, bonus compris. L’Android envoie un relevé chiffré au démarrage et à la pause du compteur. Après une minute sans nouvelle mesure, le parent cesse d’afficher un décompte en direct.

Le temps partagé et le mode punition suivent l’heure du relais. Les écrans recalculent la durée à chaque changement de seconde et se recalent à la réception des mesures. Les ajouts de questions, les réponses et la fin de la punition restent validés par le relais. Une connexion lente ou la mise en veille peuvent retarder une mise à jour. Les limites restent appliquées sur l’Android de l’enfant.

### Réinitialiser le compteur

Après confirmation, **Temps utilisé** repart de zéro et l’enfant retrouve la durée prévue pour aujourd’hui, avec ses bonus restants. Par exemple, pour une limite de 30 min et un bonus de 10 min déjà utilisé pendant 4 min, il reste 36 min après la remise à zéro. Le planning, l’heure de renouvellement, la progression des exercices et les blocages restent inchangés. Le compteur reprend dès que l’enfant utilise son appareil.

- **Temps partagé** — Dans **Enfants**, touchez **Réinitialiser le compteur** sous le planning de l’enfant, puis confirmez. Le bouton apparaît après une première consommation ou réservation. Si la durée prévue est passée à 0 min, vous pouvez effacer la consommation sans accorder de minutes supplémentaires. Les appareils récupèrent le même solde partagé à la prochaine synchronisation. Chaque appareil conserve ses propres bonus.
- **Temps local** — Sur l’Android géré, ouvrez **Espace parent → Enfants**. À distance, sur iPhone ou Android, ouvrez **Téléphones** et repérez l’appareil concerné. Touchez **Réinitialiser le compteur** puis confirmez. Mettez à jour et synchronisez l’Android géré pour afficher ce bouton à distance.
- **Tablette à codes** — Pour un profil familial synchronisé, utilisez **Enfants** sur le téléphone parent. Pour un profil local, touchez **Réinitialiser le compteur d’un profil**, sélectionnez le prénom et confirmez. Les autres profils conservent leur temps. Si la tablette utilise aussi un planning partagé, son solde commun et le plafond du profil local se réinitialisent séparément.

### Installer à distance

Sur la fiche enfant, touchez **Installer à distance**, puis choisissez un Android ou cochez **Installer sur tous ses appareils**. Les Android compatibles du profil où l’application est déjà installée sont ignorés. Activez **Contrôler les installations** et synchronisez les appareils. Si la sélection d’applications est active, ajoutez d’abord le paquet à la sélection. Vérifiez le résultat dans l’inventaire après synchronisation.

- Sélectionnez une application d’un autre appareil ou collez son lien Google Play. Une [copie compatible déjà sauvegardée](#synchronisation-des-applications-android) peut être installée automatiquement. Sinon l’enfant termine l’installation depuis la fiche approuvée sur Google Play. Traitez les demandes en cours avant de renvoyer une autorisation.
- Pour un APK autonome, activez **Utiliser un APK vérifié**. Indiquez son nom de paquet, un lien HTTPS direct sans redirection et le SHA-256 du fichier obtenu auprès de l’éditeur. Le téléphone contrôle le contenu, le paquet, la signature et la compatibilité avant de demander l’installation à Android. Cette commande ne met pas à jour une application existante. Les fichiers de test, de débogage et les lots fractionnés ne sont pas acceptés par cette option. En cas d’échec, vérifiez l’adresse, l’empreinte et la connexion avant de renvoyer la commande.

## Partager une tablette entre plusieurs enfants

### Profils synchronisés de la famille

Depuis Familly Parent sur iPhone ou Android, ouvrez **Téléphones → Profils enfants** sur la fiche de la tablette. Cochez les enfants qui l’utilisent et enregistrez. Par exemple, si Léa utilise son téléphone et partage la tablette avec Zoé, sélectionnez Léa seule sur le téléphone et les deux enfants sur la tablette.

Modifiez le prénom, le code ou les applications dans **Enfants**. Chaque Android entièrement géré reçoit uniquement les profils qui lui sont associés. Sa fiche indique **En attente de confirmation de l’appareil** jusqu’à réception de la version attendue, puis **Synchronisation confirmée**. Un appareil hors ligne récupère les modifications à sa prochaine synchronisation. Une modification des profils ferme la session en cours sur les appareils concernés.

Pour retirer l’accès de Zoé à la tablette, décochez son profil sur la fiche de cet appareil. Si vous décochez tous les profils en laissant la tablette associée à la famille, elle retrouve ses anciens profils locaux et leurs compteurs à la prochaine synchronisation.

### Profils locaux

Sur un Android entièrement géré sans profil synchronisé, ouvrez **Espace parent → Enfants → Profils enfants**. Les profils créés ici restent sur cet appareil.

1. Touchez **Ajouter un enfant**, saisissez le prénom et confirmez un code personnel de 4 à 8 chiffres. Chaque code doit être unique sur cette tablette.
2. Choisissez une durée quotidienne ou laissez le champ vide pour suivre la durée de l’appareil. Cochez les **Applications autorisées** pour cet enfant. Touchez **Valider**, ajoutez les autres enfants puis **Enregistrer**. Vous pouvez créer jusqu’à dix profils par appareil.
3. Après le déverrouillage Android éventuel, l’enfant saisit son code dans Familly. Le décompte démarre à la validation du code, dès que l’accès est autorisé. Les profils locaux fonctionnent hors connexion. Éteindre l’écran, toucher **Fermer mon profil**, ouvrir l’espace parent ou bloquer la tablette à distance ferme la session. Le prochain enfant doit saisir son propre code.
4. Pour changer le code ou les applications, touchez le prénom puis enregistrez. Les changements ferment la session en cours et conservent le temps déjà utilisé. Supprimer un profil efface son compteur. Sans profil, le compteur commun de l’appareil reprend.

Les quotas, les heures de renouvellement, les exercices en cours et les bonus sont propres à chaque profil. Le niveau scolaire, les règles de bonus, les numéros autorisés et le blocage à distance restent communs à la tablette. Un enfant à court de temps peut accéder aux exercices prévus ou fermer son profil pour passer la tablette.

Les applications gérables sont celles de l’onglet **Applications**. Une nouvelle application reste à cocher pour chaque enfant après son installation. Un blocage général prime sur une autorisation individuelle. Les composants essentiels, la galerie, l’appareil photo et les composants de supervision protégés restent communs. Les profils Familly partagent le même utilisateur Android, donc aussi les fichiers, les comptes, les données des applications et les messages adressés à la tablette.

## Mises à jour des applications installées

**Mises à jour automatiques** est activé par défaut pour chaque Android entièrement géré. Les applications Google déjà installées sont incluses, même si elles ne figurent pas dans la liste des applications que vous pouvez suspendre.

- Depuis Familly MDM sur iPhone ou Android, ouvrez **Téléphones** et utilisez l’interrupteur de l’enfant. Gardez le relais familial configuré sur les deux appareils. La mention **En attente de confirmation du téléphone** reste affichée jusqu’à la synchronisation du choix par l’enfant. Utilisez une version compatible sur les deux appareils.
- Sur l’Android de l’enfant, ouvrez **Espace parent → Téléphone** pour modifier ce choix localement. Gardez **Contrôler les installations** actif pour que le téléphone puisse le faire respecter.
- Pendant la charge, écran éteint, Familly MDM autorise les boutiques à lancer des mises à jour. Google Play reste responsable du téléchargement selon ses réglages et ses conditions réseau. Au réveil, au débranchement ou en cas de refus du parent, le blocage est rétabli. Une installation déjà engagée peut se terminer. Ce réglage ne pilote pas les mises à jour du système Android.

**Limite Android.** Le [blocage des sessions d’installation](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/main/services/core/java/com/android/server/pm/PackageInstallerService.java) s’applique aussi aux mises à jour. Pendant la charge écran éteint, une boutique privilégiée peut donc installer une nouvelle application. Les sources inconnues restent bloquées. Familly MDM surveille les ajouts et compare les applications installées avant et après cette période pour suspendre les nouveaux paquets utilisateur non approuvés. Cette vérification intervient après l’installation et Android peut refuser la suspension. Pour conserver le blocage global pendant la charge, désactivez **Mises à jour automatiques**.

## Vérifier les mises à jour de Familly MDM

Sur Android, la version de diffusion configurée avec le serveur MDM vérifie les mises à jour toutes les heures. Android peut reporter le contrôle pour économiser la batterie ou attendre une connexion.

Dans **Espace parent → Réglages → Ce téléphone**, le bouton **Forcer la mise à jour de Familly MDM** permet au parent de lancer une installation signée sur le téléphone protégé, même si les mises à jour automatiques sont désactivées. Sur les autres téléphones, **Vérifier les mises à jour** affiche la date et le résultat du contrôle sans télécharger l’APK.

La mise à jour automatique de Familly MDM reste réservée aux appareils entièrement gérés avec **Contrôler les installations** et **Mises à jour automatiques** activés. Sur l’Android du parent ou en mode limité, installez manuellement [le nouvel APK](https://mdm.corevault.fr/familly-mdm.apk).

## Déployer avec Coolify

Le [guide Coolify](docs/coolify.md) explique la publication de l’APK signé sur chaque push vers `main`, la génération du QR d’inscription et la mise à jour automatique du gestionnaire sur les appareils entièrement gérés. Le téléphone du parent reçoit les mises à jour par installation manuelle. Le [guide des exercices](docs/exercices.md) explique comment modifier une matière et diffuser le catalogue indépendamment de l’APK.

## Essayer le projet

Depuis le dossier `familly_mdm/`, utilisez un SDK Flutter compatible avec Dart 3.14.4, le SDK Android et un JDK compatible avec Gradle 9.5.0. Les essais ont été réalisés avec Flutter 3.50.4. Les autres cibles du squelette Flutter ne fournissent aucune gestion MDM.

```sh
flutter doctor
flutter pub get
flutter build apk --debug
```

La commande de compilation produit `build/app/outputs/flutter-apk/app-debug.apk`.

1. Installez Familly MDM et attribuez le rôle de propriétaire comme indiqué dans [le guide](docs/provisionnement.md#tester-après-installation-sur-un-émulateur). Utilisez uniquement un émulateur de test pour cette manipulation.
2. Créez le compte administrateur et vérifiez que le Play Store est visible et que le contrôle des installations est actif. Verrouillez la session avec le cadenas.
3. Activez le [raccourci Play Store](#demandes-google-play-et-notifications). Dans le Play Store, touchez **Installer** sur une application gratuite. Vérifiez que Familly enregistre la demande sans ouvrir de navigateur et que l’application reste absente. Si l’identifiant manque, utilisez **Partager → Familly MDM → Demander à mon parent** sur la même fiche.
4. Dans **Espace parent**, refusez la demande. Vérifiez son statut puis refaites une demande et autorisez-la. Vérifiez qu’aucun téléchargement ne démarre avant la confirmation dans le Play Store.
5. Pour tester la synchronisation, associez deux Android au même profil enfant et un troisième à un autre enfant. Demandez une autre application sur le premier appareil. Acceptez depuis Familly Parent après avoir vérifié les deux noms. Vérifiez qu’elle est proposée sur les deux premiers appareils uniquement. Installez-la sur l’un des deux. Vérifiez son installation automatique sur le second puis sur une tablette ajoutée plus tard au profil. Désinstallez-la sur la tablette et vérifiez qu’elle reste absente après synchronisation.

## Donner son accord à distance

Avec un [profil enfant](#code-famille-et-profils-enfants), l’association et le relais sont déjà configurés. Consultez directement **Demandes** sur le téléphone parent.

Pour conserver une association individuelle sur des téléphones déjà configurés hors famille, ouvrez **Espace parent → Réglages → Code d’association** sur l’appareil enfant. Sur le téléphone parent, choisissez **Téléphones → Associer un téléphone** et attribuez un nom à l’appareil.

- **Avec la caméra**, touchez **Scanner le QR code**, autorisez la caméra et cadrez le QR affiché sur le téléphone de l’enfant. Utilisez le QR de l’espace parent. Le QR d’inscription disponible sur le site sert uniquement à configurer Android.
- **Sans caméra**, saisissez le code affiché sous le QR, avec ou sans tirets. Cette méthode fonctionne aussi avec les anciennes versions qui affichent uniquement le code.

Touchez l’œil pour afficher ou masquer le code saisi ou scanné, puis **Associer** pour confirmer. Le QR et le code contiennent la même clé secrète. Toute personne qui la connaît peut valider des applications. Gardez-la hors de portée de l’enfant. Pour la révoquer, ouvrez les réglages du téléphone de l’enfant. Hors famille, la suppression d’une association sur le téléphone parent efface seulement sa copie locale.

Deux moyens permettent ensuite de transférer les messages.

- **Sans serveur**, pour les demandes compatibles avec le transfert manuel, l’enfant utilise **Transmettre la demande** et envoie le texte copié via sa messagerie. Le parent utilise **Recevoir une demande**, colle le texte, prend sa décision et renvoie le message chiffré. L’enfant le colle dans **Recevoir une réponse**. Une réponse peut être copiée à nouveau depuis l’historique du parent.
- **Avec le relais familial**, vérifiez l’adresse HTTPS dans **Réglages → Relais familial** sur chaque appareil. L’association autorise le canal sans saisie de jeton. Après confirmation, le parent envoie la décision immédiatement. Si l’envoi échoue, l’historique conserve la réponse pour la prochaine synchronisation. L’Android entièrement géré écoute les commandes en arrière-plan. Pour autoriser une installation, gardez **Contrôler les installations** actif. Le délai dépend du réseau et de la mise en veille par Android. Une tâche système reprend les échanges interrompus. L’espace parent doit être déverrouillé pour consulter les demandes. Pour être alerté en arrière-plan, activez les alertes sur le téléphone du parent.

Le [Dockerfile principal sur Coolify](docs/coolify.md#relais-et-notifications) lance le site et le relais dans le même conteneur. Reliez le volume SQLite à `/var/lib/sqlite` pour conserver les familles, les appareils, les messages, les alertes et les archives des applications après chaque déploiement. Pour lancer le site et le relais dans des conteneurs distincts, utilisez `docker compose up -d --build` depuis le dossier `familly_mdm`. Fournissez `FAMILLY_KEYSTORE_B64` et `FAMILLY_STORE_PASSWORD` dans l’environnement de construction. Le déploiement doit faire pointer le domaine HTTPS vers le service `familly-mdm`. Pour la variante avec push Apple, consultez [la configuration du relais](relay/README.md).

Les demandes Google Play et les réponses sont chiffrées et authentifiées par AES-GCM. Chaque décision est liée à un identifiant unique et à l’empreinte SHA-256 de `play:` suivi du nom de paquet. Elle doit parvenir à l’appareil dans les sept jours. Gardez les horloges à l’heure. Une décision locale déjà appliquée est définitive pour cette demande, même si l’autre téléphone la présente encore comme en attente.

## Synchronisation en temps réel

Enregistrez le même relais sur les deux appareils. Dans **Réglages → Vérification du relais**, choisissez **2, 5, 10, 20 ou 30 secondes** sur chaque téléphone. Le délai par défaut est de **5 secondes**. Dès qu’une demande, une commande ou une confirmation arrive, le relais avertit le téléphone concerné. Sans changement, le téléphone renouvelle son écoute à la fin du délai sans télécharger de nouveau les messages. Un intervalle court augmente le trafic réseau et la consommation de batterie.

L’Android entièrement géré écoute aussi en arrière-plan, même sans demande d’installation. En mode limité, gardez l’application ouverte. Sur Android et iPhone, le parent reçoit les changements tant que son espace reste ouvert et déverrouillé. Les notifications en arrière-plan restent indépendantes de ce réglage. La veille et une perte de réseau peuvent retarder les échanges. Le contrôle reprend à la reconnexion.

Mettez à jour le [relais familial](relay/README.md#synchronisation-pubsub) et les applications. Avec un ancien relais, les téléphones relisent les messages à l’intervalle choisi. Une synchronisation complète reste prévue chaque minute lorsque l’application est ouverte pour reprendre les envois en attente. **Synchroniser maintenant** reste disponible.

Sur l’iPhone, touchez **Demandes** pour relire la liste de tous les téléphones associés. Si une demande manque, touchez **Synchroniser maintenant**. L’iPhone invite aussi chaque Android connecté au relais à renvoyer ses demandes en attente. Laissez l’espace parent ouvert le temps de recevoir la réponse. Si le suivi en direct échoue, l’application vérifie directement les demandes à l’intervalle choisi. Une erreur sur un téléphone laisse les demandes des autres téléphones visibles.

## Synchronisation des applications Android

Pour ajouter une tablette, inscrivez-la en gestion complète, puis cochez **le même profil enfant** que sur le téléphone dans Familly Parent. Avec **Contrôler les installations** activé sur les deux appareils, la tablette télécharge et installe les applications compatibles depuis le relais familial. Les nouvelles installations autorisées pour chaque profil sont ensuite partagées dans les deux sens. Sur une tablette commune, une application installée pour Léa reste bloquée pour Zoé si elle ne figure pas dans sa sélection.

- Mettez à jour le relais, Familly Parent et les Android enfants. Pour une famille existante, ouvrez Familly Parent et actualisez la famille une fois. Le téléphone doit être connecté pour sa première sauvegarde. Une fois celle-ci terminée, la tablette peut récupérer les applications même si le téléphone est hors ligne ou si l’accord initial a plus de sept jours.
- Le premier appareil envoie les applications utilisateur installées depuis le Play Store système, y compris celles présentes avant l’association. Le [relais conserve une copie chiffrée](relay/README.md#archives-android) des APK. Les comptes, données, permissions et achats restent locaux. Prévoyez du trafic réseau et de l’espace libre sur le relais comme sur la tablette.
- Familly ignore les applications système, protégées, suspendues ou déjà présentes sur la cible. Un refus, une demande en attente ou une désinstallation sur cet appareil empêche la copie automatique jusqu’à un nouvel accord. Une désinstallation ne supprime pas l’application des autres appareils.
- Une application de plus de 512 Mio, un APK inaccessible ou une version incompatible avec la tablette peut nécessiter une installation depuis Google Play. Android vérifie la signature et la compatibilité des fichiers. Les appareils en mode limité, iOS et Managed Google Play gardent leur fonctionnement manuel.

## Demandes Google Play et notifications

1. **Sur l’Android géré par Familly**, ouvrez **Espace parent → Téléphone → Demandes depuis le Play Store**. Pour activer ce raccourci facultatif, confirmez puis autorisez **Familly MDM · Demandes Play Store** dans les réglages d’accessibilité d’Android. Familly examine les libellés et les liens associés au clic, sans lire le contenu des fenêtres.
2. **L’enfant touche Installer dans le Play Store.** Familly enregistre la demande et lance la synchronisation avec le parent associé. L’enfant reste dans le Play Store. Si le clic ne fournit aucune fiche précise, le parent reçoit une alerte qu’il peut seulement refuser. Pour demander l’autorisation d’une application précise, l’enfant touche **Partager → Familly MDM → Demander à mon parent** sur la même fiche. Cette demande est distincte de l’alerte. Le partage fonctionne aussi quand Android ne transmet pas le clic ou que le raccourci est désactivé. Dans Familly, **Demander sur Google Play** ouvre le Play Store et **J’ai déjà le lien Google Play** permet de coller une fiche.
3. **Dans Familly Parent → Demandes**, vérifiez la fiche Google Play et les appareils destinataires. Choisissez **Autoriser** ou **Refuser**. L’autorisation ne déclenche aucun téléchargement.
4. **Sur le premier Android**, l’enfant ouvre **Applications autorisées → Installer** dans Familly, puis confirme **Installer** dans le Play Store. Selon le compte et l’appareil, Google peut demander une validation supplémentaire. Les appareils hors ligne reçoivent l’accord à leur prochaine synchronisation dans le délai de sept jours.

Sur un appareil géré par Familly, les cinq minutes pour lancer l’installation commencent à la première ouverture de la fiche autorisée sur cet appareil. Si le délai expire ou si l’enfant désinstalle l’application, il peut demander un nouvel accord. Une mise à jour de Familly réaffiche le Play Store système si une ancienne version l’avait masqué. Elle ne désinstalle aucune boutique déjà présente. Les anciennes demandes de fichiers ne permettent plus de lancer d’installation.

### Association et réponses

1. **Sur les deux téléphones**, installez les versions compatibles, associez les appareils et gardez l’adresse `https://mdm.corevault.fr` dans **Réglages → Relais familial**. L’association remplit automatiquement l’authentification du canal sans saisie de jeton partagé. Il faut d’abord [déployer le relais avec son volume SQLite](docs/coolify.md#relais-et-notifications).
2. **Sur le téléphone du parent**, activez **Réglages → Notifications des demandes**. Acceptez les notifications Android ou iOS et vérifiez le message d’inscription. Sur Android, le relais conserve une alerte générique dans SQLite jusqu’à sa prochaine synchronisation, au premier plan ou lors du passage périodique du système (au moins 15 minutes). Le relais ne peut pas réveiller un téléphone endormi. Sur iPhone, la version standard affiche une alerte locale à la synchronisation. Activez aussi **Réglages iOS → Général → Actualisation en arrière-plan** pour permettre les relevés quand l’app est masquée. iOS choisit quand effectuer ces relevés. La version signée avec APNs utilise les notifications push Apple. Le nom de l’enfant et celui de l’application restent dans le message chiffré. Une alerte seule ne peut jamais autoriser une installation.
3. **Pour répondre**, touchez la notification et déverrouillez l’espace parent. Vérifiez chaque demande avant de confirmer **Autoriser** ou **Refuser**. Une alerte seule n’autorise aucune installation.

## Protection et limites

- En mode Parent, la session se ferme par défaut après 30 secondes d’inactivité. Le verrouillage manuel est disponible dans les réglages. Sur un appareil enfant, la session administrateur se ferme à la mise en arrière-plan et après deux minutes. Le mot de passe, de 10 à 128 caractères, est vérifié localement avec PBKDF2-HMAC-SHA256, un sel aléatoire et 600 000 itérations. Les échecs répétés déclenchent un délai persistant. Les données privées du téléphone contiennent aussi le secret d’association et, le cas échéant, le jeton du relais.
- Chaque demande Android porte sur une seule fiche Google Play. Familly accepte huit demandes ouvertes et conserve jusqu’à 50 entrées terminées. Aucun fichier d’installation n’est transmis aux appareils.
- Sur un appareil géré directement par Familly, la [restriction Android sur les installations](https://developer.android.com/reference/android/os/UserManager#DISALLOW_INSTALL_APPS) est globale. À l’ouverture d’une fiche autorisée, Familly la lève temporairement et surveille les installations. Familly rétablit le blocage dès qu’Android lui signale une nouvelle session d’installation identifiable ou l’ajout d’une application. Il le rétablit aussi au retour dans Familly, au verrouillage ou au bout de cinq minutes. Les sources inconnues restent bloquées. Une autre boutique privilégiée ou une autre fiche pourrait permettre une installation pendant cet intervalle. Familly tente de suspendre tout nouveau paquet utilisateur non autorisé après son installation. Android peut refuser la suspension. Vérifiez les avertissements dans **Réglages**.
- Le retrait du rôle de propriétaire peut nécessiter une réinitialisation.
- La version de développement conserve le débogage ADB et utilise une clé de test. Testez la version de diffusion sur les appareils ciblés avant de l’utiliser en famille.

## Version automatique

Après chaque nouveau clonage, activez les hooks Git du projet avec Python 3 disponible. La commande s’exécute depuis la racine du dépôt ou depuis `familly_mdm/`.

```sh
git config --local core.hooksPath familly_mdm/.githooks
```

À chaque commit qui modifie le code, les ressources, les dépendances ou les scripts de publication, Git augmente une fois le correctif et le numéro de compilation dans [pubspec.yaml](pubspec.yaml). Par exemple, `0.1.1+2` devient `0.1.2+3`. Les changements limités à la documentation ou aux tests conservent la version. Une version supérieure déjà indexée est conservée. Les modifications non indexées restent hors du commit.

Si deux branches ont la même version, le hook prépare la nouvelle version lors de la fusion et indique quand terminer avec `git merge --continue`. Pour annuler un changement tout en augmentant la version, utilisez `git revert --no-commit <commit>` puis `git commit`. Les commits créés directement sur GitHub ou avec `--no-verify` échappent à cet incrément automatique.

## Construire et vérifier

Pour Android, `flutter build apk --release` signe l’APK avec la clé `familly-mdm` de `~/.config/familly-mdm/release/release.p12`. Le fichier privé `FAMILLY_STORE_PASSWORD` du même dossier contient le mot de passe. Si `android/key.properties` existe, Gradle utilise en priorité ses propriétés `storeFile`, `storePassword`, `keyAlias` et `keyPassword`. Dans les deux cas, la compilation échoue si la clé manque ou si le certificat diffère de [l’empreinte de Familly MDM](android/mdm-certificate.sha256). Gardez les clés et mots de passe hors du dépôt.

Pour préparer localement une mise à jour compatible avec [la diffusion Coolify](docs/coolify.md), utilisez la même origine et un numéro supérieur à celui de la version installée. Le fichier signé se trouve dans `build/app/outputs/flutter-apk/app-release.apk`.

```sh
FAMILLY_UPDATE_ORIGIN=https://mdm.corevault.fr \
  flutter build apk --release --build-number="$(($(date +%s) - 1577836800))"
```

Pour **Familly Parent sur Android**, préparez les fichiers Flutter puis compilez le paquet `org.familly.mdm.parent`. Le résultat signé est `build/app-parent/outputs/apk/release/app-release.apk`. Pour proposer la vérification des mises à jour, définissez `FAMILLY_UPDATE_ORIGIN` pour Gradle sur une origine qui publie `/version-parent.json`.

```sh
flutter build apk --release --config-only --build-number="$(($(date +%s) - 1577836800))"
(cd android && ./gradlew :app:assembleRelease -PfamillyParentOnly=true \
  -Ptarget-platform=android-arm,android-arm64,android-x64 -Ptree-shake-icons=true)
```

Pour **Familly MDM sur iPhone**, Xcode utilise la signature automatique avec une identité **Apple Development** de l’équipe configurée pour `org.familly.mdm.parent`. Sur le Mac connecté au compte développeur, lancez la commande suivante pour générer l’IPA dans `build/ios/ipa/`. Seuls les appareils enregistrés dans le [profil de développement Apple](https://developer.apple.com/help/account/provisioning-profiles/create-a-development-provisioning-profile/) peuvent installer cette version.

```sh
flutter build ipa --release --export-method development
```

Pour exécuter les contrôles du projet, lancez les commandes suivantes.

```sh
flutter analyze
flutter test
(cd android && ./gradlew :app:testDebugUnitTest)
python3 -B -m unittest discover -s tool -v
python3 -B -m unittest discover -s relay -v
```

L’interface Flutter se trouve dans `lib/`. Le canal natif et la gestion Android sont dans `android/app/src/main/kotlin/org/familly/mdm/`. Les deux modes iOS se trouvent dans `ios/Runner/`. Les tests Flutter simulent le canal natif. Dans Xcode, ouvrez `ios/Runner.xcworkspace`, sélectionnez un simulateur iPhone et utilisez **Product → Test** pour tester le compte, les messages Android et le client HTTPS. Les tests JVM couvrent le compte, les fichiers, les décisions et le client HTTPS. Les tests Python vérifient le relais sur l’interface locale.

Code distribué sous [licence MIT](LICENSE).
