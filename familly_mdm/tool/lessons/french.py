"""Français écrit. L’élève saisit la réponse complète, accents compris."""

from itertools import product

GRADES = ("CE2", "CM1", "CM2", "6e", "5e", "4e")
# Each column gives a new sentence for the corresponding grade.
VERBS = """chanter|une chanson|un refrain|dans le bus|un air joyeux|en canon|dans une chorale
dessiner|un chat|un paysage|une étoile|un portrait|un plan détaillé|une perspective
jouer|au ballon|aux cartes|de la flûte|au théâtre|aux échecs|un rôle difficile
regarder|la lune|un match|le ciel|un documentaire|les constellations|le soleil se coucher
porter|un sac|des bottes|une casquette|un colis|un costume ancien|un message urgent
préparer|le goûter|la soupe|une fête|une randonnée|un exposé|une expérience
trouver|une clé|un indice|le chemin|un refuge|la solution|une explication
parler|à maman|à voix basse|à la classe|plus lentement|en public|avec conviction
marcher|dans la rue|sur le sable|vers le lac|sans bruit|à travers champs|le long de la crête
danser|en rond|sur la scène|avec le groupe|une valse|sur la place|au rythme du tambour
sauter|à la corde|dans les flaques|sur un tapis|par-dessus la haie|de joie|à pieds joints
laver|les bols|la voiture|le linge|les vitres|les pinceaux|les éprouvettes
visiter|la ferme|un château|un musée|une grotte|une cité antique|un observatoire
fermer|la porte|la boîte|le robinet|les volets|la marche|la parenthèse
chercher|le chat|un trésor|une adresse|un synonyme|une preuve|un compromis
donner|la main|un conseil|du pain aux poules|une réponse|un exemple précis|une conférence
montrer|le livre|le chemin|la carte|le résultat|une photographie|les limites du projet
tourner|la page|à gauche|la clé|autour du lac|un court métrage|le dos au vent
couper|le pain|une pomme|du papier|la ficelle|le son|le courant
laisser|un mot|la fenêtre ouverte|une part de gâteau|un message|une trace|la parole au groupe
planter|un arbre|des graines|des tulipes|un drapeau|une haie|le décor
monter|la tente|les marches|un escalier|un meuble|un spectacle|un dossier
pousser|la porte|le chariot|la balançoire|un cri|un soupir|le raisonnement plus loin
réparer|le vélo|la roue|le filet|une maquette|le mécanisme|une erreur
fabriquer|un bateau|une cabane|un cerf-volant|un instrument|une boussole|un prototype
raconter|une histoire|un rêve|une blague|une aventure|une légende|un souvenir marquant
noter|la date|le score|les devoirs|les horaires|les observations|les références
réciter|une comptine|une poésie|les tables|un dialogue|une fable|une tirade
compter|les billes|les points|les étoiles|les syllabes|les visiteurs|les suffrages
ramasser|les feuilles|les jouets|les coquillages|les déchets|les copies|les fragments
décorer|le sapin|une carte|la salle|les murs|la scène|la façade
retrouver|le doudou|le sentier|la sortie|une piste|un document|la chronologie
réviser|la leçon|les mots|les fractions|les accords|une démonstration|un argument
quitter|la cour|la maison|la plage|le village|la bibliothèque|le territoire
terminer|le dessin|le repas|le puzzle|le chapitre|la course|la rédaction
saluer|le voisin|la classe|le public|le capitaine|les adversaires|le jury
préserver|la forêt|la nature|le calme|le jardin|la biodiversité|le patrimoine
respecter|la règle|la file|les consignes|les distances|les engagements|la confidentialité
traverser|la rue|un pont|le parc|la rivière|un tunnel|une période difficile
gagner|un jeu|la partie|une médaille|un tournoi|du temps|la confiance du public
finir|le gâteau|le dessin|le livre|le parcours|le montage|le compte rendu
choisir|un fruit|une couleur|un cadeau|une équipe|un itinéraire|une hypothèse
remplir|le seau|un verre|la bouteille|le panier|le formulaire|une mission
réussir|un saut|un gâteau|un exercice|un défi|une expérience|une négociation
nourrir|le chat|les lapins|les oiseaux|les poissons|les animaux du refuge|un espoir
faire|un gâteau|un tour|une pause|un détour|une découverte|une suggestion
prendre|le bus|une photo|le train|des notes|une décision|la parole
voir|un chien|un arc-en-ciel|un phare|une comète|le sommet|une ressemblance
dire|merci|la vérité|bonjour|un poème|quelques mots|quelque chose de précis
lire|un album|un conte|un roman|un article|une biographie|une critique"""

# Present, imperfect stem, future stem, past participle, present subjunctive.
IRREGULAR = {
    "faire": ("fais fais fait faisons faites font", "fais", "fer", "fait", "fasse fasses fasse fassions fassiez fassent"),
    "prendre": ("prends prends prend prenons prenez prennent", "pren", "prendr", "pris", "prenne prennes prenne prenions preniez prennent"),
    "voir": ("vois vois voit voyons voyez voient", "voy", "verr", "vu", "voie voies voie voyions voyiez voient"),
    "dire": ("dis dis dit disons dites disent", "dis", "dir", "dit", "dise dises dise disions disiez disent"),
    "lire": ("lis lis lit lisons lisez lisent", "lis", "lir", "lu", "lise lises lise lisions lisiez lisent"),
}
IMPERFECT = "ais ais ait ions iez aient".split()
FUTURE = "ai as a ons ez ont".split()
PRESENT = "e es e ons ez ent".split()
SUBJUNCTIVE = "e es e ions iez ent".split()
TENSES = {
    "présent": ("Repère le sujet et le groupe du verbe. Essaie la même personne avec un verbe modèle.",
                "Pour le premier groupe, chante les finales e, es, e, ons, ez, ent."),
    "imparfait": ("Pars de « nous » au présent, enlève -ons et ajoute la terminaison.",
                  "Les trois premières personnes se chantent ais, ais, ait. Puis ions, iez, aient."),
    "futur simple": ("Trouve le radical du futur et ajoute la terminaison qui convient au sujet.",
                     "Le futur garde un r avant ai, as, a, ons, ez, ont."),
    "passé composé": ("Écris deux mots. Conjugue avoir au présent puis ajoute le participe passé.",
                      "Le temps est composé comme un vélo à deux roues, auxiliaire et participe."),
    "conditionnel présent": ("Garde le radical du futur et ajoute les terminaisons de l’imparfait.",
                             "Futur pour le début, imparfait pour la fin. Pense à « je voudrais » au lieu de « je voudrai »."),
    "plus-que-parfait": ("Écris avoir à l’imparfait suivi du participe passé.",
                         "Le passé avant le passé se raconte avec « j’avais déjà fini »."),
    "subjonctif présent": ("Imagine « il faut que » devant la proposition. Regarde ensuite le sujet.",
                           "Pour ces verbes, chante e, es, e, ions, iez, ent."),
}
PROGRAM = (
    ("présent", "imparfait", "futur simple", "passé composé"),
    ("présent", "imparfait", "futur simple", "passé composé"),
    ("présent", "futur simple", "imparfait", "plus-que-parfait"),
    ("présent", "passé composé", "futur simple", "conditionnel présent"),
    ("imparfait", "plus-que-parfait", "conditionnel présent", "subjonctif présent"),
    ("passé composé", "plus-que-parfait", "conditionnel présent", "subjonctif présent"),
)


def _forms(verb, person):
    stem = verb[:-2]
    future = verb
    if verb in IRREGULAR:
        now, stem, future, past, subjunctive = IRREGULAR[verb]
        now = now.split()[person]
        subjunctive = subjunctive.split()[person]
    elif verb.endswith("ir"):
        now = stem + "is is it issons issez issent".split()[person]
        past = stem + "i"
        stem += "iss"
        subjunctive = stem + SUBJUNCTIVE[person]
    else:
        now = stem + PRESENT[person]
        past = stem + "é"
        subjunctive = stem + SUBJUNCTIVE[person]
    return {
        "présent": now,
        "imparfait": stem + IMPERFECT[person],
        "futur simple": future + FUTURE[person],
        "passé composé": "ai as a avons avez ont".split()[person] + " " + past,
        "plus-que-parfait": "av" + IMPERFECT[person] + " " + past,
        "conditionnel présent": future + IMPERFECT[person],
        "subjonctif présent": subjunctive,
    }


def _conjugation(level):
    for line in VERBS.splitlines():
        verb, *contexts = line.split("|")
        for person, subject in enumerate(("je", "tu", "elle", "nous", "vous", "ils")):
            forms = _forms(verb, person)
            for tense in PROGRAM[level]:
                answer = forms[tense]
                prefix = "J’" if subject == "je" and answer[0] == "a" else subject.capitalize() + " "
                if tense == "subjonctif présent":
                    prefix = "Il faut " + ("qu’" if subject[0] in "ei" else "que ") + subject + " "
                question = f"Conjugaison · {tense} de « {verb} ». {prefix}___ {contexts[level]}."
                tip, memory = TENSES[tense]
                if tense == "présent" and verb.endswith("ir"):
                    memory = "Comme finir, ces verbes chantent is, is, it, issons, issez, issent."
                if tense == "présent" and verb in IRREGULAR:
                    memory = "Pour ce verbe irrégulier, récite les six personnes dans l’ordre en tapant le rythme."
                yield question, answer, tip, memory


# Ten masculine and ten feminine nouns per grade. Regular plurals unless specified.
NOUNS = (
    ("ballon bouton crayon livre ruban panier cartable vélo sac jouet",
     "pomme bille trousse lampe botte veste tasse poupée valise chaussure"),
    ("cahier coussin tapis foulard manteau pinceau rideau tambour drap tableau",
     "bouteille assiette serviette horloge écharpe montre clé boîte guitare chemise"),
    ("drapeau collier appareil miroir fauteuil casque billet paquet dessin calendrier",
     "boussole enveloppe affiche ardoise médaille raquette casquette couronne ceinture étiquette"),
    ("coffre portrait bouclier manuscrit rouleau masque parchemin vase sceptre monument",
     "statue mosaïque fresque sculpture amphore épée tunique maquette figurine colonne"),
    ("paysage bâtiment palais véhicule élément personnage château navire refuge immeuble",
     "façade prairie forêt île falaise rivière vallée colline forteresse cathédrale"),
    ("vitrail fragment cristal vestige récipient échantillon instrument mécanisme spécimen fossile",
     "silhouette relique photographie esquisse gravure œuvre reproduction illustration miniature structure"),
)
ADJECTIVES = (
    "petit/petite grand/grande joli/jolie rond/ronde vert/verte bleu/bleue noir/noire blanc/blanche gris/grise neuf/neuve",
    "léger/légère lourd/lourde ancien/ancienne neuf/neuve usé/usée coloré/colorée blanc/blanche original/originale précieux/précieuse sale/sale",
    "abîmé/abîmée étonnant/étonnante mystérieux/mystérieuse neuf/neuve original/originale précieux/précieuse ancien/ancienne coloré/colorée cassé/cassée curieux/curieuse",
    "ancien/ancienne mystérieux/mystérieuse original/originale intact/intacte royal/royale précieux/précieuse décoré/décorée doré/dorée imposant/imposante célèbre/célèbre",
    "lointain/lointaine familier/familière impressionnant/impressionnante mystérieux/mystérieuse silencieux/silencieuse étonnant/étonnante magnifique/magnifique singulier/singulière étrange/étrange exceptionnel/exceptionnelle",
    "exceptionnel/exceptionnelle original/originale précieux/précieuse mystérieux/mystérieuse singulier/singulière étonnant/étonnante particulier/particulière fragile/fragile ancien/ancienne rare/rare",
)


def _plural(word):
    if word.endswith(("s", "x")):
        return word
    if word == "vitrail":
        return "vitraux"
    if word.endswith("eau"):
        return word + "x"
    if word.endswith("al"):
        return word[:-2] + "aux"
    return word + "s"


def _accords(level):
    for gender, group in enumerate(NOUNS[level]):
        for noun, pair, plural in product(group.split(), ADJECTIVES[level].split(), (False, True)):
            forms = pair.split("/")
            answer = forms[gender]
            article = "une" if gender else "un"
            if plural:
                target = _plural(noun)
                prefix = noun[:max(1, len(noun) // 2)]
                yield (f"Orthographe · Mets « {article} {noun} {answer} » au pluriel. "
                       f"Complète « des {prefix}… ___ » en écrivant le nom et l’adjectif entiers.",
                       f"{target} {_plural(answer)}",
                       "Fais passer les deux mots au pluriel. Vérifie les finales en -al, -eau, -s et -x.",
                       "« Des » annonce plusieurs objets. Pense au pluriel du nom et à celui de l’adjectif, même si la forme ne change pas.")
            else:
                prefix = "L’" if noun[0] in "aeiouéîœh" else ("La " if gender else "Le ")
                yield (f"Accord · Écris la bonne forme de « {forms[0]} ». {prefix}{noun} semble ___.", answer,
                       f"Dis « {article} {noun} » pour repérer le genre. Vérifie ensuite le nombre.",
                       "L’adjectif suit le nom comme son ombre, même quand un verbe les sépare.")


# Word families and sound patterns. Underscores hide just the tricky part.
WORDS = (
    ("m|ai|son p|ai|n s|ai|son l|ai|t ch|ai|se tr|ai|n b|ai|gnoire b|ai|n fr|ai|se l|ai|ne",
     "b|ou|che l|ou|pe r|ou|te p|ou|le s|ou|ris m|ou|che p|ou|sse r|ou|e s|ou|pe b|ou|le"),
    ("cha|m|bre ti|m|bre la|m|pe ja|m|be ta|m|bour po|m|pe co|m|pote bo|m|be o|m|bre te|m|pête",
     "po|mm|e cla|ss|e ba|ll|on go|mm|e te|rr|e na|pp|e cha|ss|e ve|rr|e vi|ll|e gro|tt|e"),
    ("rât|eau| bat|eau| cad|eau| chap|eau| mart|eau| cout|eau| morc|eau| tabl|eau| ois|eau| bur|eau|",
     "gla|ç|on le|ç|on gar|ç|on fa|ç|ade ma|ç|on re|ç|u balan|ç|oire cale|ç|on fran|ç|ais hame|ç|on"),
    ("b|ouill|on f|euill|e sol|eil| somm|eil| trav|ail| méd|aill|e épouvant|ail| dét|ail| bat|aill|e port|ail|",
     "di|ff|érence a|ff|iche o|ff|re e|ff|et e|ff|ort sou|ff|le co|ff|re chi|ff|re gri|ff|e éto|ff|e"),
    ("bibliot|h|èque t|h|éâtre ryt|h|me t|h|ème at|h|lète mét|h|ode synt|h|èse myt|h|e t|h|éorie ort|h|ographe",
     "pa|ss|ion pre|ss|ion expre|ss|ion discu|ss|ion profe|ss|ion admi|ss|ion po|ss|ession émi|ss|ion impre|ss|ion mi|ss|ion"),
    ("dévelo|pp|ement e|nn|emi a|cc|ueil co|nn|aissance a|pp|arence di|ff|iculté re|ss|ource o|cc|asion a|tt|ention co|ll|ection",
     "|ph|ilosophie |ph|énomène |ph|otographie méta|ph|ore atmos|ph|ère géogra|ph|ie al|ph|abet paragra|ph|e biogra|ph|ie |ph|rase"),
)
CLUES = (
    "habitation|aliment du boulanger|été ou hiver|boisson du veau|siège à dossier|véhicule sur rails|grand bac pour se laver|moment dans la baignoire|fruit rouge à petits grains|matière du pull de mouton|partie du visage|verre qui grossit|chemin pour les voitures|mère du poussin|petit animal qui couine|insecte qui bourdonne|jeune tige|partie ronde du vélo|plat de légumes liquide|objet en forme de sphère",
    "pièce où dormir|vignette sur une lettre|objet qui éclaire|partie du corps avec le genou|instrument à frapper|outil pour gonfler|dessert de fruits cuits|objet explosif|zone sans lumière|vent violent|fruit du pommier|groupe d’élèves|objet que l’on gonfle|outil pour effacer|sol du jardin|tissu sur la table|poursuite du gibier|récipient pour boire|grande agglomération|cavité dans le rocher",
    "outil du jardinier à dents|véhicule qui flotte|surprise à offrir|accessoire sur la tête|outil pour les clous|ustensile pour couper|partie d’un tout|surface où écrit le maître|animal à plumes|meuble pour travailler|petit cube de glace|texte à apprendre|jeune personne masculine|devant d’une maison|artisan qui bâtit les murs|preuve de paiement|jeu suspendu|sous-vêtement|langue de Paris|crochet pour la pêche",
    "liquide de cuisson|partie verte d’un arbre|étoile de notre système|état de celui qui dort|activité professionnelle|récompense sportive|mannequin qui éloigne les oiseaux|petit élément|affrontement|grande porte|ce qui distingue deux choses|annonce murale|proposition|conséquence|énergie fournie|air expiré|malle|symbole de zéro à neuf|ongle du chat|tissu",
    "lieu où emprunter des livres|lieu de spectacle|cadence musicale|sujet principal|personne sportive|manière de procéder|résumé organisé|récit légendaire|ensemble d’idées explicatives|art de bien écrire les mots|enthousiasme intense|force exercée sur une surface par unité d’aire|manière de dire|échange de points de vue|métier|autorisation d’entrer|fait de posséder|programme diffusé|sensation ou action d’imprimer|tâche confiée",
    "action de développer|adversaire|action de recevoir quelqu’un|savoir|aspect extérieur|obstacle|moyen disponible|circonstance favorable|concentration|ensemble d’objets réunis|réflexion sur le monde|fait observable|image obtenue avec un appareil|comparaison implicite|enveloppe gazeuse de la Terre|étude des territoires|ensemble ordonné de lettres|partie d’un texte|récit d’une vie|suite de mots formant un énoncé",
)
MEMORY = (
    ("Pense au son que partagent « mai » et « paix ».", "Le son de « chou » s’écrit avec deux voyelles qui se suivent."),
    ("Devant m, b ou p, le n se transforme souvent en m. Pense à « lampe ».", "Imagine des jumelles au milieu du mot. Elles représentent la consonne double."),
    ("Pour ce son final, pense aux trois voyelles du mot « eau ».", "Devant a, o et u, la cédille fait siffler le c."),
    ("Compare la fin avec « soleil », « paille », « feuille » ou « fouille ».", "Fais souffler le mot « souffle » pour te rappeler ses deux f."),
    ("Pense à la paire de lettres de « théâtre ». Après le t se cache une lettre muette.", "Entre deux voyelles, deux s gardent le son de « serpent »."),
    ("Repère la consonne qui se dédouble et imagine son reflet dans un miroir.", "Comme dans « phare », deux lettres peuvent faire le son f."),
)


def _spelling(level):
    words = " ".join(WORDS[level]).split()
    clues = CLUES[level].split("|")
    assert len(words) == len(clues) == 20
    for i, (word, clue) in enumerate(zip(words, clues)):
        start, missing, end = word.split("|")
        mask = start + "_" * len(missing) + end
        yield (f"Orthographe · Complète « {mask} » ({clue}). Écris le mot entier.", start + missing + end,
               "Lis la définition et prononce le mot. Chaque trait remplace une lettre.",
               MEMORY[level][i // 10])


# Subjects progress from short noun phrases to groups with a complement.
PEOPLE = (
    ("Le garçon|Le voisin|Le maître|Le papa|Le frère", "La fille|La voisine|La sœur|La maîtresse|La maman"),
    ("Le jeune sportif|Le petit prince|Le grand frère|Le nouveau voisin|Le gentil facteur",
     "La jeune sportive|La petite princesse|La grande sœur|La nouvelle voisine|La gentille factrice"),
    ("Le gardien du parc|Le capitaine du bateau|Le jardinier du château|Le médecin du village|Le joueur de tennis",
     "La gardienne du parc|La navigatrice du port|La jardinière du château|La boulangère du village|La joueuse de tennis"),
    ("Le gardien du musée|Le directeur du collège|Le voisin de ma tante|Le marchand du quartier|Le héros du récit",
     "La musicienne du groupe|La directrice du collège|La voisine de ma tante|La lectrice du quartier|La narratrice du récit"),
    ("Le responsable des archives|Le cousin de mes amis|Le professeur de lettres|Le président du jury|Le pilote de course",
     "La chercheuse du laboratoire|La cousine de mes amis|La professeure de lettres|La présidente du jury|La gagnante de la course"),
    ("Le délégué des élèves|Le conservateur du musée|Le traducteur du roman|Le témoin de la scène|Le chef de mission",
     "La déléguée des élèves|La conservatrice du musée|La traductrice du roman|La spectatrice du premier rang|La responsable de mission"),
)
ACTIONS = (
    ("regarde", "le ciel"), ("cherche", "une clé"), ("dessine", "un arbre"),
    ("prépare", "le repas"), ("ferme", "la porte"), ("ouvre", "la fenêtre"),
    ("range", "les livres"), ("raconte", "une histoire"), ("traverse", "la rue"),
    ("emporte", "un parapluie"), ("observe", "les nuages"), ("examine", "la carte"),
    ("découvre", "un indice"), ("termine", "la lecture"), ("retrouve", "le chemin"),
    ("apporte", "une chaise"), ("recopie", "la phrase"),
)


def _subjects(level):
    for gender, group in enumerate(PEOPLE[level]):
        for singular in group.split("|"):
            # Pluralize only the head group. Complements keep their own number.
            words = singular.split()[1:]
            count = 2 if level == 1 else 1
            plural = "Les " + " ".join(_plural(w) for w in words[:count]) + " " + " ".join(words[count:])
            yield singular, False, ("il", "elle")[gender]
            yield plural.strip(), True, ("ils", "elles")[gender]


def _grammar(level):
    for (subject, plural, pronoun), (verb, obj) in product(_subjects(level), ACTIONS):
        if plural:
            verb += "nt"
        sentence = f"« {subject} {verb} {obj}. »"
        yield (f"Grammaire · {sentence} Recopie le groupe sujet entier.", subject,
               "Trouve le verbe puis demande-toi qui fait cette action.",
               "Encadre le sujet avec « c’est … qui » ou « ce sont … qui ».")
        if level == 0:
            yield (f"Grammaire · {sentence} Recopie le verbe conjugué.", verb,
                   "Commence la phrase par « hier » et cherche le mot qui change.",
                   "Le verbe voyage dans le temps. Il change entre hier, aujourd’hui et demain.")
        elif level in (1, 3):
            yield (f"Grammaire · {sentence} Quel pronom personnel remplace le groupe sujet ?", pronoun,
                   "Repère le nom principal du sujet et cherche son genre et son nombre.",
                   "Un garçon devient « il », une fille devient « elle ». Au pluriel, ajoute un s à ces pronoms.")
        else:
            yield (f"Grammaire · {sentence} Recopie le complément d’objet direct entier.", obj,
                   "Pose la question « qui ? » ou « quoi ? » juste après le verbe et garde le déterminant.",
                   "Direct signifie sans détour. Ici, aucun « à » ou « de » ne relie le verbe à son objet.")


def _homophones(level):
    for subject, plural, _ in _subjects(level):
        have = "ont" if plural else "a"
        be = "sont" if plural else "est"
        for pair, text, answer, tip, memory in (
            ("a / à", f"{subject} {have} rendez-vous ___ midi", "à", "Essaie de lire la phrase avec « avait ».", "Si « avait » convient, écris « a » sans accent."),
            ("a / à", f"{subject} commence{'nt' if plural else ''} ___ lire", "à", "Repère le verbe à l’infinitif après le trou.", "Devant cet infinitif, garde l’accent grave du « à »."),
            ("et / est", f"{subject} regarde{'nt' if plural else ''} le ciel ___ la mer", "et", "Essaie de dire « et puis ».", "« Et » relie deux idées comme un pont."),
            ("ou / où", f"{subject} prendr{'ont' if plural else 'a'} le bus ___ le train", "ou", "Cherche si la phrase propose un choix.", "Si « ou bien » convient, écris « ou » sans accent."),
            ("ou / où", f"{subject} sait ___ aller" if not plural else f"{subject} savent ___ aller", "où", "Demande-toi si le mot indique un lieu.", "L’accent de « où » pointe vers un endroit."),
            ("ce / se", f"{subject} ___ prépare{'nt' if plural else ''} pour la fête", "se", "Imagine le sujet « je ». Le mot devient-il « me » ?", "Je me, tu te, il se. Le pronom accompagne le verbe."),
            ("ce / se", f"{subject} regarde{'nt' if plural else ''} ___ film", "ce", "Cherche le nom qui suit le trou.", "Pour montrer un objet, le c de ce dessine une main ouverte."),
            ("mais / mes", f"{subject} {be} ici, ___ le bus est parti", "mais", "Cherche une opposition entre deux idées.", "« Mais » peut annoncer un obstacle. « Mes » indique ce qui est à moi."),
            ("mais / mes", f"{subject} retrouve{'nt' if plural else ''} ___ clés dans mon sac", "mes", "Mets le nom au singulier et essaie « ma ».", "Mon, ma, mes sont de la même famille."),
            ("la / là", f"{subject} {be} juste ___, près du banc", "là", "Essaie de remplacer le mot par « ici ».", "Comme dans « où », l’accent peut montrer le lieu."),
            ("la / là", f"{subject} ferme{'nt' if plural else ''} ___ fenêtre", "la", "Repère le nom féminin qui suit.", "« Le », « la » et « les » sont des articles sans accent."),
            ("ces / ses", f"{subject} observe{'nt' if plural else ''} ___ oiseaux-là", "ces", "Le petit mot « là » montre les oiseaux.", "Ce, cet, cette, ces commencent tous par le c qui montre."),
            ("on / ont" if plural else "a / à", f"{subject} ___ un plan", have, "Mets la phrase à l’imparfait.", "« Avait » et « avaient » indiquent le verbe avoir."),
            ("son / sont" if plural else "et / est", f"{subject} ___ en avance", be, "Mets la phrase à l’imparfait.", "« Était » et « étaient » indiquent le verbe être."),
            ("on / ont" if plural else "a / à", f"{subject} ___ fini de lire", have, "Repère le participe passé et cherche son auxiliaire.", "Au présent, « avait » devient « a » et « avaient » devient « ont »."),
        ):
            yield f"Orthographe · {pair} ? {text}.", answer, tip, memory


def exercises(grade):
    level = GRADES.index(grade)
    for generator in (_conjugation, _accords, _spelling, _grammar, _homophones):
        yield from generator(level)
