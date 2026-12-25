# Mettre à jour les exercices sur le MDM

Le MDM diffuse un catalogue commun à tous les téléphones. Le générateur choisit le niveau, prépare les questions et corrige les réponses sur l’Android de l’enfant. Il ne transmet au MDM ni le niveau choisi, ni les réponses, ni le score. Les fiches et leurs corrigés sont publics. N’y inscrivez aucune donnée personnelle.

## Les 93 600 QCM de l’édition 2

Chaque classe dispose de 15 600 nouveaux énoncés, répartis en six séries de 2 600. Le CM2 et la 6ᵉ sont les deux premières classes générées et vérifiées, suivies du CE2, du CM1, de la 5ᵉ et de la 4ᵉ. Les exercices sont produits par des familles de problèmes paramétrés. Un changement d’ordre des réponses ne compte jamais comme une nouvelle question. Certaines notions reviennent d’une classe à l’autre.

Les [générateurs Python](../tool/lessons/) fabriquent les énoncés, les corrigés et les trois propositions incorrectes. Ils couvrent les calculs, la lecture de cartes et de frises, l’interprétation d’observations, les mesures et la compréhension de l’anglais. L’[archive intégrée](../android/app/src/main/assets/exercises.zip) contient aussi les fiches et modèles de calcul de la première édition. Elle est utilisable dès la première ouverture sans Internet.

Le téléphone alterne les matières et mélange les questions de chaque série sans remise. Chaque réponse, juste ou fausse, avance le tirage. Sa position est enregistrée par niveau, séparément des cinq réussites nécessaires au bonus. Les séries se répètent une fois épuisées. Une nouvelle édition peut modifier les séries et l’ordre des questions suivantes.

## Modifier une matière pour la prochaine édition

Pour modifier une série, éditez le fichier de la matière dans `tool/lessons/`. La fonction `exercises(grade)` fournit les triplets `(énoncé, réponse, trois autres choix)`. Vérifiez les accords, les unités et l’absence de seconde réponse valable. Conservez 2 600 énoncés par matière et par classe. L’outil vérifie l’unicité des énoncés dans chaque niveau, après normalisation des espaces, de la casse et des caractères Unicode.

Une série est un fichier TSV UTF-8 de l’archive, par exemple `CM2/maths.tsv` ou `6e/history.tsv`. Sur chaque ligne, la première colonne contient l’énoncé (260 caractères maximum), la deuxième le corrigé, et les trois dernières les choix incorrects (90 caractères maximum par choix). Les réponses sont mélangées sur le téléphone. La limite est de 6 Mio pour l’archive, 24 Mio décompressés et 1,5 Mio par série.

## Modifier les fiches complémentaires et le numéro d’édition

1. Ouvrez [exercises.json](../android/app/src/main/assets/exercises.json). Ce fichier alimente le site et sert aussi de base hors ligne à l’APK.
2. Dans `subjects`, modifiez la matière et le niveau voulus. Conservez les six matières (`maths`, `geography`, `svt`, `physics`, `history`, `english`) et leurs six niveaux (`CE2`, `CM1`, `CM2`, `6e`, `5e`, `4e`).
3. Gardez `schema` à 1 dans le JSON. Augmentez `version` à chaque édition, y compris si seuls les générateurs Python changent. Choisissez un entier supérieur à toutes les versions déjà diffusées. La limite du fichier UTF-8 est de 1 Mio.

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

Depuis `familly_mdm/`, après avoir augmenté le numéro de version, régénérez l’archive de l’APK et les deux formats du site avec Python 3.9 ou plus récent.

```sh
python3 -B tool/publish_exercises.py build/mdm --rebuild
python3 -B tool/verify_release.py --exercises-only build/mdm
```

Conservez ensemble dans le dépôt les générateurs, `exercises.json` et `exercises.zip`. Pour reproduire la vérification du [déploiement Coolify](coolify.md), lancez `python3 -B tool/publish_exercises.py build/mdm --check-sources`. Le contrôle compare chaque série de l’archive avec les lignes produites par son générateur. L’APK et le serveur Caddy utilisent exactement la même archive.

Pour diffuser les données seules, servez le dossier généré `build/mdm/exercises/` à la place du dossier `/srv/release/exercises/` de Caddy, par exemple avec un volume persistant. Avec un volume, actualisez son contenu à chaque publication. Si vous copiez les fichiers séparément, remplacez d’abord `v2/catalog.zip` et `v1/catalog.json`, puis les deux `manifest.json`. L’option `--source chemin/vers/exercises.json` permet de préparer une édition séparée sans modifier les ressources intégrées.

Après publication, `python3 -B tool/verify_release.py --exercises-only` vérifie les deux fichiers sur `https://mdm.corevault.fr`. L’origine du téléphone est fixée par `FAMILLY_UPDATE_ORIGIN` à la compilation. Sans cette variable, l’application utilise les exercices disponibles localement.

## Vérifier sur le téléphone

Sur un Android entièrement géré et configuré, ouvrez **Espace parent → Réglages → Base d’exercices**. L’icône d’actualisation lance une vérification immédiate. La vérification automatique se fait à l’ouverture et environ une fois par heure, sous réserve de réseau et de planification par Android.

Le téléphone consulte `/exercises/v2/manifest.json`. Il télécharge `/exercises/v2/catalog.zip` uniquement si la version est plus récente. Les anciennes applications continuent à lire le JSON sous `/exercises/v1/` et doivent recevoir une première mise à jour de l’APK pour bénéficier des 93 600 QCM. La taille, l’empreinte SHA-256, la version et les 36 séries sont vérifiées avant de remplacer la base locale. En cas d’échec, la dernière édition valide reste utilisable. La nouvelle édition prend effet à la prochaine question, sans interrompre une série de cinq bonnes réponses.
