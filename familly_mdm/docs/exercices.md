# Mettre à jour les exercices sur le MDM

Le MDM diffuse un catalogue commun à tous les téléphones. Le générateur choisit le niveau, prépare les questions et corrige les réponses sur l’Android de l’enfant. Il ne transmet au MDM ni le niveau choisi, ni les réponses, ni le score. Les fiches et leurs corrigés sont publics. N’y inscrivez aucune donnée personnelle.

## Les 124 830 exercices de l’édition 3

Les six niveaux sont le CE2, le CM1, le CM2, la 6ᵉ, la 5ᵉ et la 4ᵉ. Chaque classe dispose de 20 805 activités dans l’[archive intégrée](../android/app/src/main/assets/exercises.zip).

| Activité | Par niveau | Ensemble |
| --- | ---: | ---: |
| QCM de maths, géographie, SVT, sciences physiques, histoire et anglais | 15 600 | 93 600 |
| Français écrit | 2 600 | 15 600 |
| Équations à solution entière | 2 600 | 15 600 |
| Histoires à lire et questions de compréhension | 5 | 30 |
| Total | 20 805 | 124 830 |

Les [générateurs Python](../tool/lessons/) déclinent des familles de problèmes et de phrases. Chaque niveau comporte 1 200 conjugaisons, 400 accords et mises au pluriel, 680 exercices de grammaire, 300 homophones et 20 mots à compléter à partir d’une définition. Les 31 200 nouveaux énoncés écrits sont distincts entre les six classes. Des notions et certains anciens QCM reviennent d’un niveau à l’autre. Les fiches et les modèles du JSON restent disponibles en complément, hors décompte.

### Régler les séries bonus

Dans **Temps d’écran → Gagner du temps**, choisissez le niveau et le nombre de minutes gagnées à chaque série réussie. **Questions par série** fixe le nombre de bonnes réponses à obtenir (20 par défaut). **Séries bonus par jour** fixe le nombre de bonus accessibles avant le prochain renouvellement du temps d’écran (1 par défaut). Les deux champs acceptent de 1 à 999. L’ancien réglage **Répéter le bonus** devient **Séries illimitées**. Désactivez-le pour fixer un plafond.

Par exemple, avec trois séries de 20 questions et dix minutes par série, l’enfant peut gagner jusqu’à 30 minutes par jour. La première série commence une fois le temps d’écran épuisé. Chaque série suivante devient disponible à la fin du bonus précédent. Les séries inutilisées ne se reportent pas au lendemain.

Avec un **planning partagé**, seuls les appareils sur lesquels les exercices sont activés proposent des séries. Le temps de départ est commun. Chaque appareil conserve ses réponses, son plafond de séries et les minutes gagnées. Un bonus de dix minutes sur le téléphone laisse la tablette en pause. Pour y gagner du temps, l’enfant doit y réussir une série. Sur une tablette à codes, chaque profil a ses propres bonus. Le compteur de séries du planning repart à zéro à minuit, heure de Paris.

Changer le niveau ou le nombre de questions, ou désactiver les exercices, réinitialise la série en cours. Modifier le plafond quotidien ou la durée d’un bonus conserve la progression. Les bonus déjà gagnés restent comptabilisés dans tous les cas.

### Gagner une étoile

L’enfant peut ouvrir **Un coup de pouce** pour obtenir une astuce et un moyen de la retenir. Le téléphone compare les réponses écrites en conservant les accents et en acceptant les variations de casse, d’espaces et d’apostrophe. Pour une équation, il faut saisir uniquement la valeur de X.

Après une erreur, l’application passe automatiquement à la question suivante. La bonne réponse reste visible au-dessus de cette question jusqu’à la prochaine réponse. Chaque erreur ajoute une question à la série et l’enfant conserve ses étoiles. Avec le réglage par défaut et deux erreurs, la série compte 22 questions et le bonus arrive à la vingtième réussite. Une lecture passée est remplacée sans compter comme une erreur.

Le téléphone mélange les huit séries de questions sans remise dans chaque série. Une histoire s’insère à la quatrième position puis toutes les deux rotations, soit tous les 17 tours. Les cinq histoires se succèdent dans un ordre mélangé. La position du tirage est enregistrée par niveau après chaque réponse ou passage, indépendamment du quota journalier. Une nouvelle édition peut modifier l’ordre des prochaines questions.

### Lire une histoire à voix haute

Au premier appui sur **Lire à voix haute**, Android demande l’accès au micro. Cette fenêtre s’ouvre pendant **Time Out !** sans déverrouiller le téléphone. Si l’enfant refuse, il peut passer à l’exercice suivant ou réessayer tant qu’Android permet la demande. L’application enfant intègre le [modèle français de Vosk](https://alphacephei.com/vosk/models) et reconnaît la voix hors ligne dès Android 10. À la première lecture, le téléphone décompresse le modèle dans son stockage privé (environ 65 Mio). Attendez le message **Je t’écoute** avant de commencer. Familly ne conserve ni enregistrement ni transcription. L’écoute s’arrête en quittant l’écran ou en appuyant sur **Pause**.

Les mots reconnus dans l’ordre passent en vert. Le prochain mot est souligné. Le moteur peut fournir les résultats par groupes de mots. Si le suivi s’arrête, reprenez au mot souligné. Le compteur de lecture est conservé pendant la question en mémoire et peut être perdu si Android ferme le processus. La question de compréhension apparaît après le dernier mot reconnu. Seule une bonne réponse après la lecture donne une étoile. Sans micro ou en cas de difficulté, **Passer sans gagner d’étoile** donne accès à l’exercice suivant.

La compilation Android enfant télécharge `vosk-model-small-fr-0.22.zip`, vérifie son empreinte SHA-256 et l’intègre à l’APK. Le modèle et les bibliothèques de reconnaissance ne font pas partie de l’application parent.

## Modifier une matière pour la prochaine édition

Les fichiers TSV sont encodés en UTF-8 avec une ligne par question. Le premier champ est l’énoncé (260 caractères maximum). Le deuxième est la réponse attendue. Les réponses et choix sont limités à 90 caractères chacun.

| Fichier par niveau | Champs après la réponse correcte |
| --- | --- |
| `geography.tsv`, `svt.tsv`, `physics.tsv`, `history.tsv`, `english.tsv` | Trois autres choix. Les aides communes à chaque matière sont dans `Exercises.kt`. |
| `maths.tsv` | Trois autres choix, astuce, moyen mnémotechnique. Garder les familles de `maths_help.py` dans le même ordre que `maths.py`. |
| `french.tsv`, `equations.tsv` | Astuce, moyen mnémotechnique. Pour les équations, la réponse est un entier signé sur huit chiffres maximum. |
| `reading.tsv` | Trois autres choix, astuce, moyen mnémotechnique, histoire avec une espace entre les mots. |

Conservez 2 600 lignes par série, sauf les cinq lignes de lecture. Les aides sont limitées à 220 caractères chacune et les histoires à 800 caractères. Vérifiez les accords et l’absence de seconde réponse valable. Le contrôle automatique vérifie les tailles et l’unicité des énoncés normalisés dans chaque classe. Les limites sont de 6 Mio pour l’archive, de 32 Mio après décompression et de 1,5 Mio par série.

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

Depuis `familly_mdm/`, après avoir augmenté le numéro de version, régénérez l’archive de l’APK et les trois formats du site avec Python 3.9 ou plus récent.

```sh
python3 -B tool/publish_exercises.py build/mdm --rebuild
python3 -B tool/verify_release.py --exercises-only build/mdm
```

Conservez ensemble dans le dépôt les générateurs, `exercises.json` et `exercises.zip`. Pour reproduire la vérification du [déploiement Coolify](coolify.md), lancez `python3 -B tool/publish_exercises.py build/mdm --check-sources`. Le contrôle compare chaque série de l’archive avec les lignes produites par son générateur. L’APK et le serveur Caddy utilisent exactement la même archive.

Pour diffuser les données seules, servez le dossier généré `build/mdm/exercises/` à la place du dossier `/srv/release/exercises/` de Caddy, par exemple avec un volume persistant. Avec un volume, actualisez son contenu à chaque publication. Si vous copiez les fichiers séparément, remplacez d’abord `v3/catalog.zip`, `v2/catalog.zip` et `v1/catalog.json`, puis les trois `manifest.json`. L’option `--source chemin/vers/exercises.json` permet de préparer une édition séparée sans modifier les ressources intégrées.

Après publication, `python3 -B tool/verify_release.py --exercises-only` vérifie les trois formats sur `https://mdm.corevault.fr`. L’origine du téléphone est fixée par `FAMILLY_UPDATE_ORIGIN` à la compilation. Sans cette variable, l’application utilise les exercices disponibles localement.

## Vérifier sur le téléphone

Sur un Android entièrement géré et configuré, ouvrez **Espace parent → Séries → Base d’exercices**. L’icône d’actualisation lance une vérification immédiate. La vérification automatique se fait à l’ouverture et environ une fois par heure, sous réserve de réseau et de planification par Android.

Le téléphone consulte `/exercises/v3/manifest.json`. Il télécharge `/exercises/v3/catalog.zip` uniquement si la version est plus récente. La taille, l’empreinte SHA-256, la version et les 54 séries sont vérifiées avant de remplacer la base locale. En cas d’échec, la dernière édition valide reste utilisable. La nouvelle édition prend effet à la prochaine question, sans interrompre la série en cours.

Les anciens téléphones conservent le JSON sous `/exercises/v1/` ou les 36 séries de QCM à cinq colonnes sous `/exercises/v2/`. Une mise à jour de l’application enfant est nécessaire pour afficher les aides, les réponses écrites et les histoires.
