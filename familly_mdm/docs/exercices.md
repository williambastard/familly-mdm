# Mettre à jour les exercices sur le MDM

Le MDM diffuse un catalogue commun à tous les téléphones. Le générateur choisit le niveau, prépare les questions et corrige les réponses sur l’Android de l’enfant. Il ne transmet au MDM ni le niveau choisi, ni les réponses, ni le score. Les fiches et leurs corrigés sont publics. N’y inscrivez aucune donnée personnelle.

## Modifier une matière

1. Ouvrez [exercises.json](../android/app/src/main/assets/exercises.json). Ce fichier alimente le site et sert aussi de base hors ligne à l’APK.
2. Dans `subjects`, modifiez la matière et le niveau voulus. Conservez les six matières (`maths`, `geography`, `svt`, `physics`, `history`, `english`) et leurs six niveaux (`CE2`, `CM1`, `CM2`, `6e`, `5e`, `4e`).
3. Gardez `schema` à 1. Augmentez `version` à chaque édition, même pour rétablir un contenu antérieur ou changer la mise en forme du JSON. Choisissez un entier supérieur à toutes les versions déjà diffusées. La limite du fichier UTF-8 est de 1 Mio.

Chaque niveau contient des fiches dans `cards`, des modèles dans `templates` ou les deux. Voici une fiche à ajouter au tableau `cards` d’un niveau en géographie.

```json
{"question":"Quelle est la capitale de la Finlande ?","answer":"Helsinki"}
```

Prévoyez 4 à 256 fiches par tableau, avec des questions et des réponses distinctes. Les trois mauvaises réponses sont tirées des autres fiches du même tableau. Vérifiez qu’une seule réponse convient. Limitez les questions à 300 caractères et les réponses à 120. En anglais, placez le terme anglais dans `question` et sa traduction française dans `answer`. Les deux sens sont proposés et les deux champs sont limités à 120 caractères.

Un tableau `templates` contient 1 à 16 modèles. Par exemple, `{"type":"multiply","a":[2,9],"b":[2,10]}` produit une multiplication de deux nombres tirés dans les intervalles indiqués, bornes incluses. Les bornes vont de 2 à 1 000. Le téléphone connaît les opérations suivantes.

| Matière | Valeurs de `type` |
| --- | --- |
| Mathématiques | `add`, `subtract`, `multiply`, `divide`, `fraction`, `percent`, `priority`, `equation` |
| Sciences physiques | `conversion`, `mass`, `speed`, `voltage` |

## Valider et diffuser

Depuis `familly_mdm/`, préparez et contrôlez les fichiers du site avec Python 3.

```sh
python3 -B tool/publish_exercises.py build/mdm
python3 -B tool/verify_release.py --exercises-only build/mdm
```

Le [déploiement Coolify](coolify.md) prépare automatiquement les mêmes fichiers et les inclut dans l’image Caddy avec l’APK. Pour diffuser les données seules, servez le dossier généré `build/mdm/exercises/` à la place du dossier `/srv/release/exercises/` de Caddy, par exemple avec un volume persistant. Avec un volume, actualisez son contenu à chaque publication. Si vous copiez les fichiers séparément, remplacez d’abord `v1/catalog.json`, puis `v1/manifest.json`. Le script de publication accepte aussi `--source chemin/vers/exercises.json`.

Après publication, `python3 -B tool/verify_release.py --exercises-only` vérifie les deux fichiers sur `https://mdm.corevault.fr`. L’origine du téléphone est fixée par `FAMILLY_UPDATE_ORIGIN` à la compilation. Sans cette variable, l’application utilise les exercices disponibles localement.

## Vérifier sur le téléphone

Sur un Android entièrement géré et configuré, ouvrez **Espace parent → Réglages → Base d’exercices**. L’icône d’actualisation lance une vérification immédiate. La vérification automatique se fait à l’ouverture et environ une fois par heure, sous réserve de réseau et de planification par Android.

Le téléphone consulte `/exercises/v1/manifest.json`. Il télécharge `/exercises/v1/catalog.json` uniquement si la version est plus récente. La mise à jour porte sur l’ensemble des matières. La taille, l’empreinte SHA-256, la version et la structure sont vérifiées avant de remplacer la base locale. En cas d’échec, la dernière édition valide reste utilisable. La nouvelle édition prend effet à la prochaine question, sans interrompre une série de cinq bonnes réponses.
