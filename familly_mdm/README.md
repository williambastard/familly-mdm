# Familly MDM

Cette première version pour Android 10 et versions ultérieures permet de demander une application, de l’autoriser ou de la refuser sur place ou à distance, puis de suspendre son utilisation. Le même APK sert aux deux téléphones. Le compte administrateur et son mot de passe sont locaux à chaque téléphone.

**Essayez d’abord le projet sur un émulateur dédié.** L’application ne récupère pas les tentatives d’achat ou de téléchargement du Play Store. Sur un appareil géré, Android bloque les installations ordinaires, y compris celles des boutiques. L’enfant doit ouvrir Familly MDM et sélectionner un APK complet provenant d’une source vérifiée. Le parent voit le paquet, sa version, sa taille et les empreintes du fichier et du premier certificat de signature. Ces informations ne garantissent pas la fiabilité du logiciel.

## Choisir le mode de gestion

| Téléphone | Installation et possibilités |
| --- | --- |
| Enfant, gestion complète | Enrôlement *Device Owner* à la configuration par QR, ou par ADB sur un appareil de test éligible. Blocage des installations, traitement des APK et suspension des applications utilisateur. |
| Enfant, installation ordinaire | Mode limité indiqué à l’écran. Les demandes et refus fonctionnent. L’application ne peut ni empêcher les autres installations ni lancer l’installation contrôlée. |
| Parent | Installation ordinaire. Choisir **Parent** au premier lancement. Associer les téléphones des enfants et répondre aux demandes. Aucun droit de gestion complète nécessaire sur ce téléphone. |

Suivez [le guide de provisionnement](docs/provisionnement.md). Un téléphone déjà utilisé peut nécessiter une réinitialisation. Sauvegardez vos données avant toute réinitialisation. Seul le parent doit effectuer le premier lancement et définir le mot de passe. Il n’existe pas de récupération du mot de passe par courriel.

## Déployer avec Coolify

Le [guide Coolify](docs/coolify.md) explique la publication de l’APK signé sur chaque push vers `main`, la génération du QR d’inscription et la mise à jour automatique du gestionnaire sur les appareils entièrement gérés. Le téléphone du parent reçoit les mises à jour par installation manuelle.

## Essayer le projet

Depuis le dossier `familly_mdm/`, utilisez un SDK Flutter compatible avec Dart 3.14.4, le SDK Android et un JDK compatible avec Gradle 9.5.0. Les essais ont été réalisés avec Flutter 3.50.4. Les autres cibles du squelette Flutter ne fournissent aucune gestion MDM.

```sh
flutter doctor
flutter pub get
flutter build apk --debug
bash tool/sample_apk.sh
```

La commande de compilation produit `build/app/outputs/flutter-apk/app-debug.apk`. Le script facultatif produit `build/approval-sample.apk`, une application de test sans permission. Chaque exécution du script utilise une nouvelle clé de test.

1. Installez Familly MDM et attribuez le rôle de propriétaire comme indiqué dans [le guide](docs/provisionnement.md#tester-après-installation-sur-un-émulateur). Utilisez uniquement un émulateur de test pour cette manipulation.
2. Créez le compte administrateur, puis verrouillez la session avec le cadenas. Copiez le fichier de test avec `adb -s "$SERIAL" push build/approval-sample.apk /sdcard/Download/`.
3. Touchez **Demander une application** et sélectionnez l’APK dans Téléchargements. Le fichier est copié dans le stockage privé. L’installation ne démarre pas à ce stade.
4. Sur le même appareil, ouvrez **Espace parent**, saisissez le mot de passe et vérifiez les données de l’APK. Refusez la demande. Vérifiez son statut puis refaites une demande et autorisez-la. L’historique distingue le résultat de l’installation de la décision.
5. Ouvrez **Applications** pour suspendre puis rétablir l’accès à l’application de test. Seules les applications utilisateur disposant d’une activité de lancement sont proposées. Certaines applications sont protégées par Android.

## Donner son accord à distance

Sur le téléphone de l’enfant, ouvrez **Espace parent → Réglages → Code d’association**. Sur celui du parent, choisissez **Téléphones → Associer un téléphone**. Attribuez un nom à l’appareil et recopiez le code en privé. C’est une clé secrète qui permet de valider des applications. Ne la communiquez jamais à l’enfant. La révocation doit se faire dans les réglages du téléphone de l’enfant. Supprimer un téléphone dans l’application du parent efface seulement sa copie locale.

Deux moyens permettent ensuite de transférer les messages.

- **Sans serveur**, l’enfant utilise **Transmettre la demande** et envoie le texte copié via sa messagerie. Le parent utilise **Recevoir une demande**, colle le texte, prend sa décision et renvoie le message chiffré. L’enfant le colle dans **Recevoir une réponse**. Une réponse peut être copiée à nouveau depuis l’historique du parent.
- **Avec le [relais familial facultatif](relay/README.md)**, configurez le même serveur HTTPS et le même jeton sur les deux appareils. La synchronisation s’effectue lors des actions principales, toutes les minutes au premier plan et via **Synchroniser maintenant**. L’espace parent doit être déverrouillé pour récupérer les demandes sur son téléphone. Il n’y a pas de notification push en arrière-plan.

Le fichier APK reste sur le téléphone de l’enfant. Les métadonnées et décisions sont chiffrées et authentifiées par AES-GCM. Chaque décision est liée à l’identifiant aléatoire de la demande et au SHA-256 du fichier. Elle expire après sept jours. Les deux appareils doivent être à l’heure. Une décision s’applique une seule fois à une demande encore en attente. En cas de perte du message, le parent peut retransmettre le même texte. Une décision locale déjà appliquée est définitive pour cette demande, même si l’autre téléphone la présente encore comme en attente.

## Protection et limites

- La session administrateur se ferme à la mise en arrière-plan et après deux minutes. Le mot de passe, de 10 à 128 caractères, est vérifié localement avec PBKDF2-HMAC-SHA256, un sel aléatoire et 600 000 itérations. Les échecs répétés déclenchent un délai persistant. Les données privées du téléphone contiennent aussi le secret d’association et, le cas échéant, le jeton du relais.
- Les APK fractionnés, XAPK et AAB ne sont pas pris en charge. La file accepte huit demandes ouvertes, 200 Mio par APK, 500 Mio au total. Les fichiers sont supprimés après traitement. L’historique local conserve jusqu’à 50 entrées terminées.
- La restriction Android [DISALLOW_INSTALL_APPS](https://developer.android.com/reference/android/os/UserManager#DISALLOW_INSTALL_APPS) s’applique au propriétaire lui-même. Après vérification du fichier approuvé, Familly MDM la lève uniquement le temps de [créer une session Android](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/main/services/core/java/com/android/server/pm/PackageInstallerService.java), puis la rétablit dans un bloc `finally` avant la copie et la validation. Le blocage des sources inconnues reste actif. Cette opération n’est pas atomique. Une autre boutique privilégiée pourrait ouvrir une session simultanément. Un arrêt brutal dans cet intervalle peut laisser la restriction levée jusqu’à la prochaine restauration au lancement ou au redémarrage. Vérifiez l’état avant de rendre le téléphone. Les comportements des fabricants peuvent varier.
- Le blocage global peut aussi empêcher les mises à jour des boutiques. Les versions publiées avec Coolify disposent d’un circuit dédié pour la mise à jour du gestionnaire. Pour une maintenance manuelle supervisée, désactivez temporairement **Contrôler les installations**, effectuez les mises à jour de confiance et réactivez-le. Le retrait du rôle de propriétaire peut nécessiter une réinitialisation.
- La version de développement conserve le débogage ADB. Utilisez des appareils de test. Pour une distribution privée, utilisez une clé de signature dédiée et gardez-la en sécurité. Une version de production de ce projet doit encore faire l’objet de tests sur les appareils ciblés.

## Construire et vérifier

Pour signer une version de diffusion, configurez localement le fichier ignoré `android/key.properties` avec les propriétés `storeFile` (chemin absolu du keystore), `storePassword`, `keyAlias` et `keyPassword`, puis lancez `flutter build apk --release`. Sans fichier de signature, la configuration de diffusion ne signe pas avec la clé de débogage. Ne publiez ni le keystore ni le fichier de propriétés.

```sh
flutter analyze
flutter test
(cd android && ./gradlew :app:testDebugUnitTest)
python3 -B -m unittest discover -s relay -v
```

L’interface Flutter se trouve dans `lib/`. Le canal natif et la gestion Android sont dans `android/app/src/main/kotlin/org/familly/mdm/`. Les tests Flutter simulent le canal natif. Les tests JVM couvrent le compte, les fichiers, les décisions et le client HTTPS. Les tests Python vérifient le relais sur l’interface locale.

Code distribué sous [licence MIT](LICENSE).
