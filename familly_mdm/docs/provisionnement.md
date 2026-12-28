# Configurer le téléphone de l’enfant

Familly MDM a besoin du rôle Android *Device Owner* pour administrer tout le téléphone. Une installation classique de l’APK permet d’ouvrir l’application mais ne confère pas ce rôle. Un profil professionnel ne couvrirait que les applications de ce profil.

**Commencez sur un appareil de test Android 10 ou ultérieur.** Gardez le téléphone en main jusqu’à la création du mot de passe administrateur. Celui qui effectue cette étape initiale contrôle les réglages. Conservez le mot de passe en lieu sûr. Retirer un gestionnaire de l’appareil ou reprendre une configuration interrompue peut nécessiter un retour aux paramètres d’usine, qui efface les données. Sauvegardez-les au préalable.

**Avant l’inscription ou la mise à jour**, vérifiez que les données mobiles sont actives. La gestion complète verrouille les réglages du réseau mobile même si les données sont déjà coupées.

**Attention à la création du compte.** Le nettoyage initial est activé par défaut sur un appareil entièrement géré. Il désinstalle les applications utilisateur non indispensables avec leurs données et masque certaines applications système. Le Play Store, les galeries et les appareils photo reconnus restent installés. Décochez **Nettoyer ce téléphone** avant de créer le compte pour conserver les applications. Consultez les [réglages du téléphone de l’enfant](../README.md#préparer-le-téléphone-de-lenfant).

Avant de configurer l’enfant, créez la famille sur le premier téléphone parent et préparez le [code Famille](../README.md#code-famille-et-profils-enfants). Le QR d’inscription Android installe le gestionnaire. Le code Famille sert ensuite à associer l’appareil aux profils des enfants qui l’utilisent.

## Utiliser un QR au premier démarrage

Si la [publication Coolify](coolify.md) est active, ouvrez la page de téléchargement et affichez le QR de la version courante sur un autre écran. Passez directement à l’étape 4. Les étapes 1 à 3 servent à préparer manuellement un QR.

1. Préparez [l’APK de diffusion signé avec le certificat de Familly MDM](../README.md#construire-et-vérifier). Écartez les versions de débogage pour un appareil familial.
2. Hébergez ce fichier à une URL HTTPS accessible depuis le téléphone sans connexion à un compte. Utilisez une URL stable qui renvoie directement les octets de l’APK.
3. Depuis la racine du projet, remplacez les deux paramètres ci-dessous par le chemin local et l’URL de ce même APK. Python 3 génère le JSON hors ligne. L’utilitaire local `qrencode` produit le PNG.

   ```sh
   python3 tool/provision.py build/app/outputs/flutter-apk/app-release.apk \
     https://exemple.org/familly-mdm-v1.apk > build/familly-mdm.json &&
   qrencode -s 8 -o build/familly-mdm.png < build/familly-mdm.json
   ```

   Le JSON contient le composant Android, l’URL et [l’empreinte SHA-256 de l’APK en base64 URL](https://developer.android.com/reference/android/app/admin/DevicePolicyManager#EXTRA_PROVISIONING_DEVICE_ADMIN_PACKAGE_CHECKSUM). Le script ne télécharge rien et ne vérifie ni la signature ni le contenu de l’URL. Régénérez le QR à chaque modification du fichier. Gardez tout secret hors de l’URL et du QR.

4. Affichez le QR sur un autre écran. Sur un téléphone neuf ou déjà réinitialisé dont l’assistant prend en charge [l’inscription par QR](https://developers.google.com/android/management/provision-device#qr_code_method), touchez six fois le même endroit de l’écran d’accueil initial. Suivez les indications pour la connexion Wi-Fi et scannez le QR.
5. Vérifiez le nom du gestionnaire avant d’accepter la gestion complète. Créez vous-même le mot de passe administrateur quand Familly MDM s’ouvre. Nommez le téléphone et saisissez le code Famille. Dans **Téléphones** sur le téléphone parent, comparez le numéro de vérification et cochez les profils concernés. Si le fabricant termine l’assistant sans cette étape, ouvrez immédiatement Familly MDM. Vérifiez le statut de gestion et réalisez les essais ci-dessous avant de confier l’appareil à l’enfant.

Android appelle [les activités de sélection du mode et de conformité](https://developer.android.com/reference/android/app/admin/DevicePolicyManager#ACTION_GET_PROVISIONING_MODE). Familly MDM refuse un mode limité au profil professionnel. L’activité de conformité vérifie le rôle de propriétaire, la présence du compte et l’application des restrictions avant de confirmer l’inscription à Android.

## Tester après installation sur un émulateur

Utilisez un émulateur dédié sans compte, sans autre utilisateur, sans profil professionnel et sans gestionnaire existant. Ce chemin de [test via ADB](https://developer.android.com/work/guide#provision_a_fully_managed_device) dépend de la configuration Android. Il ne garantit pas la conversion d’un téléphone déjà utilisé.

```sh
flutter build apk --debug
adb devices
# Remplacez cette valeur par le numéro de série de votre émulateur de test.
SERIAL=emulator-5554
adb -s "$SERIAL" install build/app/outputs/flutter-apk/app-debug.apk
adb -s "$SERIAL" shell dpm set-device-owner org.familly.mdm/.FamilyAdminReceiver
adb -s "$SERIAL" shell am start -n org.familly.mdm/.MainActivity
```

Si Android refuse le rôle, interrompez ce test et utilisez un émulateur vierge. L’inscription ADB ne teste ni le téléchargement par QR ni les écrans de l’assistant Android. Choisissez le rôle enfant si l’application vous le demande, puis créez le mot de passe parent et rejoignez la famille avec son code. Cette version de développement conserve l’accès ADB.

## Vérifier la protection

- Si l’enfant utilise Family Link, [connectez son compte Google](../README.md#connecter-un-compte-google-enfant) après l’inscription. Vérifiez la supervision dans Family Link et l’absence de demande Familly pour le composant enfant. Après le retour dans Familly, vérifiez qu’une autre application nécessite toujours votre accord.
- Dans les paramètres Android, vérifiez que la réinitialisation d’usine et la remise à zéro du réseau sont indisponibles. Ne confirmez aucun effacement.
- Avec une SIM active, vérifiez que le mode avion et les réglages du réseau mobile sont bloqués. Testez les raccourcis écran verrouillé puis déverrouillé, et après redémarrage. Sur les émulateurs Android 11 et 17, le raccourci des données mobiles permet encore de les couper. Si cela se produit, vérifiez l’avertissement dans **Espace parent → Réglages** puis réactivez les données avec le même raccourci.
- Prenez une photo de test et ouvrez-la depuis Photos ou Galerie. Vérifiez que la désinstallation est bloquée et que l’application ne figure pas parmi les applications à suspendre. Sur un téléphone mis à jour, vérifiez aussi qu’une galerie précédemment masquée par Familly est de nouveau visible.
- Dans **Espace parent → Téléphone → Accès aux applications**, vérifiez le bilan du nettoyage. Contrôlez aussi la présence du Play Store, de l’application Téléphone et du clavier.
- Pour un essai court, choisissez une minute dans **Enfants → Temps d’écran**. Ajoutez un numéro de test autorisé. Accordez le rôle de redirection dans **Enfants → Activer les appels autorisés**. Choisissez un niveau et un bonus dans **Séries → Niveau et bonus**.
- Quittez la session parent. Laissez une autre application ouverte, éteignez l’écran quelques instants, puis rallumez-le. Vérifiez le décompte et l’apparition de **Time Out !** une fois la minute utilisée. Les touches Accueil, Retour et Applications récentes doivent laisser le téléphone bloqué. Vérifiez les appels avec un correspondant consentant, sans appeler de numéro d’urgence.
- Vérifiez les valeurs par défaut de 20 questions et une série par jour. Pour l’essai, choisissez deux questions par série, deux séries par jour et une minute gagnée par série. Donnez une bonne réponse, faites une erreur puis réussissez la troisième question. Vérifiez la sortie du verrouillage et le retour à **Time Out !** une minute plus tard. Réussissez la seconde série puis vérifiez qu’aucune autre série n’apparaît à la fin du second bonus. Remettez ensuite les réglages souhaités.
- Lors de la première histoire, touchez **Lire à voix haute**. Refusez une fois le micro et vérifiez que le texte reste disponible. Réessayez et autorisez le micro. Après **Je t’écoute**, lisez les mots dans l’ordre et vérifiez qu’ils deviennent verts. Testez **Pause** puis la reprise. Le téléphone doit rester verrouillé pendant cette séquence.
- Depuis l’espace enfant, essayez de modifier un réglage protégé. Vérifiez qu’un mot de passe incorrect bloque l’accès.
- Ouvrez un APK de test directement depuis le gestionnaire de fichiers. Vérifiez qu’Android empêche l’installation. Faites le même essai depuis une boutique si elle est disponible.
- Testez une [demande Google Play](../README.md#demandes-google-play-et-notifications). Vérifiez que l’application reste absente avant la validation et après un refus. Après un accord, vérifiez qu’elle apparaît dans **Applications autorisées** sur les Android de cet enfant et que l’installation attend la confirmation manuelle dans le Play Store.
- Redémarrez le téléphone. Vérifiez que la session parent est verrouillée et que la tentative d’installation directe reste bloquée.
