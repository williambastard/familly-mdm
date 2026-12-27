# Installer automatiquement depuis Managed Google Play

L’enfant demande une application en partageant sa fiche Google Play ou en collant son lien dans Familly. Lorsque le parent accepte sur Android ou iPhone, le relais enregistre l’accord et demande immédiatement à Google d’ajouter le paquet à la règle de cet appareil avec `FORCE_INSTALLED`. L’enfant n’a plus à toucher « Installer ». La fin du téléchargement dépend du réseau, de la synchronisation, de la compatibilité et de la disponibilité de l’application dans Managed Google Play.

**Le téléphone télécharge l’application directement depuis Google Play.** Le relais ne reçoit et ne stocke aucun APK pour cette demande. Si Google refuse l’installation, Familly indique l’échec sans essayer une autre source.

Quand un groupe comprend au moins un appareil inscrit à Managed Google Play, Familly ne propose pas de sauvegarde pour cet accord groupé. Sur les appareils du groupe gérés par Familly, l’enfant peut ouvrir une fiche Google Play déjà approuvée et confirmer dans la boutique. Les nouvelles demandes [Aptoide](../README.md#demandes-aptoide-et-notifications) restent réservées aux Android gérés par Familly. Les sauvegardes autorisées auparavant restent inchangées.

L’application reste imposée et l’utilisateur ne peut pas la désinstaller tant que cette règle est en vigueur. L’administrateur contrôle son retrait. Voir la [distribution des applications](https://developers.google.com/android/management/apps) et les [types d’installation](https://developers.google.com/android/management/reference/rest/v1/enterprises.policies#InstallType).

## Avant la première inscription

1. Vérifiez les [conditions d’utilisation de Google](https://developers.google.com/android/management/permissible-usage). Pour ce parcours, il faut une solution de gestion d’entreprise (EMM) éligible et une organisation cliente autorisée. Depuis le 1er novembre 2025, [Android Enterprise exige une inscription et une approbation](https://developers.google.com/android/management/release-notes?hl=fr) pour enregistrer des appareils. Une clé API seule ne permet pas d’inscrire des téléphones familiaux. Obtenez l’accord explicite et éclairé de l’organisation et des utilisateurs avant toute installation automatique, y compris celle de Familly.
2. Activez Android Management API dans le projet Google Cloud autorisé et vérifiez le quota d’appareils. [Associez l’entreprise](https://developers.google.com/android/management/create-enterprise) avec son administrateur et conservez le nom `enterprises/ID`. Le parcours Google utilise une URL d’inscription puis un jeton d’entreprise. Les identifiants de Familly ne créent pas cette association.
3. Configurez les [identifiants Google](https://developers.google.com/android/management/service-account) sur le poste d’administration et sur le relais. Les deux utilisent Application Default Credentials (ADC) avec l’autorisation `androidmanagement.enterprises.manage` du rôle `roles/androidmanagement.user`. Privilégiez une identité de charge de travail. Si vous utilisez un fichier, fournissez son chemin par `GOOGLE_APPLICATION_CREDENTIALS` en dehors du dépôt et des images.
4. Distribuez la version Android signée de Familly (`org.familly.mdm`) dans le catalogue Managed Google Play de l’entreprise. La [publication privée depuis une console EMM](https://support.google.com/googleplay/work/answer/9146439?hl=fr) accepte un APK. Vérifiez le compte de publication et le nom de paquet avant de publier, car Google ne permet pas de transférer une application privée créée dans cette interface ni de la convertir en application publique. Si Familly est déjà publié, utilisez le canal de diffusion du propriétaire.
5. Vérifiez que l’application expose les paramètres `famillyManagedPlay` (booléen) et `famillyManagedPlayTarget` (chaîne). Mettez aussi à jour le relais et les applications des parents. Les anciennes versions ne savent pas lire les demandes de ce mode.

## Inscrire un premier appareil

Utilisez un **Android d’organisation neuf** compatible Google Play, Android 10 ou ultérieur. Ce parcours confie la gestion complète à Android Device Policy. Le QR de `tool/provision.py` donne ce rôle à Familly et ne convient pas à cette inscription. Les fonctions de Familly qui exigent ce rôle, dont le contrôle local des installations et du temps d’écran, restent indisponibles dans ce mode.

Sur un appareil déjà configuré, le parcours QR nécessite de repartir de l’écran initial. Une réinitialisation efface les données. Prévoyez une sauvegarde et l’autorisation de l’administrateur avant toute intervention. L’outil ne réinitialise aucun appareil et ne migre pas une gestion existante.

Depuis la racine du projet, avec les identifiants ADC et le nom de l’entreprise obtenu plus haut, exécutez les commandes suivantes en remplaçant `ID`.

```sh
python3 -m venv "$HOME/.venvs/familly-amapi"
source "$HOME/.venvs/familly-amapi/bin/activate"
python3 -m pip install -r relay/requirements.txt 'qrcode[pil]'
python3 tool/enroll_managed_play.py creer enterprises/ID "$HOME/familly-inscription.png"
```

Cette commande vérifie l’application publiée, crée une **nouvelle règle dédiée** contenant Familly en `FORCE_INSTALLED`, puis enregistre un QR privé à usage unique, valable 15 minutes. Elle active `famillyManagedPlay` et renseigne automatiquement `famillyManagedPlayTarget` avec le SHA-256 du nom complet de la règle (UTF-8 sans saut de ligne, 64 chiffres hexadécimaux minuscules). Android Device Policy fournit cette empreinte au téléphone. Le parent la signe avec sa décision, ce qui permet au relais de détecter une inversion de deux associations.

Conservez le nom complet de la règle affiché. Si la génération échoue après création ou si le jeton expire, la règle reste dans l’entreprise. Examinez les règles inutilisées dans la console avant de les supprimer.

Sur l’écran de bienvenue, touchez six fois le même endroit, scannez ce QR et suivez le [parcours de configuration Google](https://developers.google.com/android/management/provision-device). Le mode choisi, `PERSONAL_USAGE_DISALLOWED`, exige une connexion professionnelle. Supprimez le PNG après usage. Quand l’appareil a synchronisé la règle, récupérez son nom en reprenant le nom exact de la règle affichée.

```sh
python3 tool/enroll_managed_play.py appareil enterprises/ID/policies/familly-IDENTIFIANT
```

## Relier le téléphone et le relais

1. Ouvrez Familly sur cet Android, choisissez **Enfant**, protégez l’espace parent et associez le téléphone au parent. Configurez le même relais HTTPS sur les deux appareils.
2. Sur l’Android de l’enfant, ouvrez **Espace parent → Réglages → Validation à distance → Association Managed Google Play**. Relevez le canal et la clé dérivée `approvalKey` en privé. **Ne placez jamais le code d’association familial sur le relais.**
3. Créez un fichier JSON privé sur le serveur. Remplacez les quatre valeurs de l’exemple avec le canal (32 caractères hexadécimaux minuscules), l’appareil, sa règle et la clé dérivée (64 caractères hexadécimaux minuscules). Vérifiez physiquement la correspondance avant activation.

```json
{
  "CANAL_DU_TELEPHONE": {
    "device": "enterprises/ID/devices/APPAREIL",
    "policy": "enterprises/ID/policies/familly-IDENTIFIANT",
    "approvalKey": "CLE_DERIVEE_DU_TELEPHONE"
  }
}
```

4. Montez le fichier en lecture seule et définissez `FAMILLY_MANAGED_PLAY_FILE` dans le processus du relais. Conservez `FAMILLY_RELAY_DB` sur un volume persistant. Avec Docker Compose, un fichier de surcharge privé peut contenir la configuration ci-dessous. En déploiement à conteneur unique, appliquez ces réglages au conteneur qui héberge le relais. Limitez la lecture des fichiers au compte du service (UID 65534 dans les images fournies).

```yaml
services:
  familly-relay:
    environment:
      FAMILLY_MANAGED_PLAY_FILE: /run/familly/managed-play.json
      GOOGLE_APPLICATION_CREDENTIALS: /run/familly/google-adc.json
    volumes:
      - /etc/familly/managed-play.json:/run/familly/managed-play.json:ro
      - /etc/familly/google-adc.json:/run/familly/google-adc.json:ro
```

5. Redémarrez le relais après modification. Sans `FAMILLY_MANAGED_PLAY_FILE`, le circuit Google reste désactivé. À chaque changement de code d’association, retirez l’ancien canal du fichier et actualisez le canal et la clé ensemble. Retirez aussi l’ancienne association avant de réaffecter un appareil.

## Plusieurs appareils pour un même enfant

Inscrivez chaque appareil avec sa propre règle et sa propre association sur le relais, puis affectez-les au même groupe enfant. Synchronisez chaque appareil et le parent après mise à jour. Même sans demande, la tablette transmet l’empreinte de sa règle dans son état chiffré. Vérifiez que le consentement à l’installation automatique couvre tous les appareils concernés.

Lorsqu’un parent accepte une fiche Google Play pour le groupe, chaque Android inscrit reçoit une commande liée à **sa propre règle**. Pour un appareil qui n’a pas fait de demande, le parent crée un identifiant distinct et signe l’accord avec le préfixe `managed-play/group/v1`. Le relais vérifie cette preuve et refuse de l’appliquer à une demande existante. Les accords classiques conservent le préfixe `managed-play/v1` et exigent une demande sur le canal correspondant. Le relais doit être à jour pour accepter les deux formats.

## Suivi et limites

- **Un appareil par règle, un seul relais rédacteur.** Le relais vérifie l’affectation souhaitée et appliquée dans toute l’entreprise, le mode entièrement géré, l’état actif et l’activation de Familly. Il refuse les règles partagées, par défaut ou de kiosque, ainsi que les applications bloquées ou désactivées. Google remplace le champ `applications` en entier lors du [PATCH](https://developers.google.com/android/management/reference/rest/v1/enterprises.policies/patch). Évitez les écritures concurrentes et ne réutilisez jamais cette règle pour une deuxième inscription.
- **Confidentialité.** L’accord reste chiffré. Le parent transmet aussi au relais le paquet, l’horodatage et une preuve liée au canal, à la demande et à la réponse. Le relais peut donc connaître le paquet autorisé. Il l’enregistre en attente et l’envoie à Google. Protégez les clés, la base, les sauvegardes et les journaux du proxy. Ne journalisez pas les en-têtes `X-Familly-*`. Le refus ne déclenche aucun appel à Google.
- **Accord non transmis.** Sur le parent, utilisez **Synchroniser maintenant** après correction de la configuration. La première décision acceptée l’emporte. Si un accord reste local pendant sept jours sans parvenir au relais, la synchronisation remet la demande en attente d’une nouvelle décision explicite.
- **Accord transmis.** Le relais traite la demande même si Familly est fermé sur l’appareil enfant. Il reprend les erreurs temporaires avec un délai croissant. Dans l’historique du parent, **Vérifier l’envoi à Google** permet de savoir si l’envoi est en attente, accepté par Google ou en échec. Seul Android confirme la présence effective de l’application dans l’historique de l’enfant. Si Google refuse la règle, le téléphone signale l’échec lors de la synchronisation. Après correction, faites une nouvelle demande. Si la règle est acceptée mais que l’application reste absente, vérifiez la connectivité et les éventuels motifs de non-conformité dans Android Management API.
