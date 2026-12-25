"""Anglais du CE2 à la 4e. Les choix sont mélangés par l’application."""

from itertools import product
from math import gcd


def _sample(items, level):
    """Parcourir toutes les dimensions sans tronquer le lexique au 260e item."""
    items = list(items)
    step = 137
    while gcd(step, len(items)) != 1:
        step += 1
    for i in range(260):
        yield items[(step * i + 71 * level) % len(items)]


def _card(question, answers):
    correct, *wrong = answers
    return question, correct, wrong


# Noms avec article défini pour conserver genre et élision.
_OBJECTS = (
    ("pencil", "le crayon"), ("pen", "le stylo"), ("ruler", "la règle"),
    ("book", "le livre"), ("notebook", "le cahier"), ("bag", "le sac"),
    ("ball", "le ballon"), ("hat", "le chapeau"), ("coat", "le manteau"),
    ("dress", "la robe"), ("skirt", "la jupe"), ("shirt", "la chemise"),
    ("scarf", "l’écharpe"), ("sock", "la chaussette"), ("glove", "le gant"),
    ("shoe", "la chaussure"), ("jacket", "la veste"), ("cap", "la casquette"),
    ("box", "la boîte"), ("cup", "la tasse"), ("plate", "l’assiette"),
    ("bottle", "la bouteille"), ("key", "la clé"), ("watch", "la montre"),
    ("phone", "le téléphone"), ("towel", "la serviette"), ("brush", "la brosse"),
    ("kite", "le cerf-volant"), ("doll", "la poupée"), ("toy", "le jouet"),
    ("bucket", "le seau"), ("camera", "l’appareil photo"), ("basket", "le panier"),
    ("pillow", "l’oreiller"), ("blanket", "la couverture"), ("guitar", "la guitare"),
)
_COLORS = (
    ("red", "rouge", "rouge"), ("blue", "bleu", "bleue"),
    ("green", "vert", "verte"), ("yellow", "jaune", "jaune"),
    ("white", "blanc", "blanche"), ("black", "noir", "noire"),
    ("pink", "rose", "rose"), ("grey", "gris", "grise"),
    ("purple", "violet", "violette"), ("brown", "marron", "marron"),
)


def _colours(level):
    def phrase(i, j):
        en, fr = _OBJECTS[i % len(_OBJECTS)]
        colour = _COLORS[j % len(_COLORS)]
        feminine = fr.startswith("la ") or fr in ("l’écharpe", "l’assiette")
        thing = f"the {colour[0]} {en}"
        objet = f"{fr} {colour[2 if feminine else 1]}"
        return (
            (thing, objet),
            (f"Je vois {objet}.", f"I see {thing}."),
            (f"Where is {thing}?", f"Où est {objet} ?"),
            (f"Je cherche {objet}.", f"I am looking for {thing}."),
            (f"Did you find {thing}?", f"As-tu trouvé {objet} ?"),
            (f"As-tu déjà vu {objet} ?", f"Have you ever seen {thing}?"),
        )[level]

    for i, j in _sample(product(range(len(_OBJECTS)), range(len(_COLORS))), level):
        pairs = (phrase(i, j), phrase(i + 5, j), phrase(i, j + 1), phrase(i + 5, j + 1))
        yield _card(f"Traduis « {pairs[0][0]} »", [pair[1] for pair in pairs])


def _positions(level):
    places = (
        ("table", "la table"), ("bench", "le banc"), ("chair", "la chaise"),
        ("bed", "le lit"), ("desk", "le bureau"), ("sofa", "le canapé"),
    )
    # Les relations inverses dépendent du même dessin, vu du même côté.
    positions = (
        ("to the left of", "à gauche de", "à gauche", 1),
        ("to the right of", "à droite de", "à droite", 0),
        ("in front of", "devant", "devant", 3),
        ("behind", "derrière", "derrière", 2),
    )
    for (en, fr), (ref, lieu), p in _sample(product(_OBJECTS, places, range(4)), level):
        prep, relation, _, opposite = positions[p]
        where = f"{relation} {lieu}".replace("de le ", "du ")
        line = f"The {en} is {prep} the {ref}."
        question = (
            f"« {line} » Où est {fr} par rapport à {lieu} ?".replace("à le ", "au "),
            f"{_cap(fr)} est {where}. Complète « The {en} is … the {ref}. »",
            f"Que signifie « {prep} » dans « {line} » ?",
            f"{_cap(fr)} est {where}. Complète « The {ref} is … the {en}. »",
            f"« {line} » Où est {lieu} par rapport à {fr} ?".replace("à le ", "au "),
            f"« The {en} used to be {prep} the {ref}. » Quelle était la position du meuble par rapport à l’objet ?",
        )[level]
        column = (2, 0, 1, 0, 2, 2)[level]
        key = p if level < 3 else opposite
        yield _card(question, [positions[(key + n) % 4][column] for n in range(4)])


_FOODS = (
    ("apples", "les pommes"), ("pears", "les poires"), ("bananas", "les bananes"),
    ("carrots", "les carottes"), ("tomatoes", "les tomates"), ("potatoes", "les pommes de terre"),
    ("strawberries", "les fraises"), ("grapes", "le raisin"), ("oranges", "les oranges"),
    ("peaches", "les pêches"), ("cherries", "les cerises"), ("onions", "les oignons"),
    ("peas", "les petits pois"), ("beans", "les haricots"), ("mushrooms", "les champignons"),
    ("rice", "le riz"), ("bread", "le pain"), ("butter", "le beurre"),
    ("cheese", "le fromage"), ("honey", "le miel"), ("jam", "la confiture"),
    ("chocolate", "le chocolat"), ("pasta", "les pâtes"), ("fish", "le poisson"),
    ("chicken", "le poulet"), ("eggs", "les œufs"), ("soup", "la soupe"),
    ("biscuits", "les biscuits"), ("pancakes", "les crêpes"), ("yoghurt", "le yaourt"),
)


def _food(level):
    count = len(_FOODS)
    for i, step in _sample(product(range(count), range(1, count)), level):
        a, b = _FOODS[i][0], _FOODS[(i + step) % count][0]
        question, answer = (
            (f"« I like {a} but I don’t like {b}. » Quel aliment me plaît ?", 0),
            (f"« I eat {a} but I never eat {b}. » Quel aliment est-ce que je ne mange jamais ?", 1),
            (f"« We have some {a} but we need to buy {b}. » Que faut-il acheter ?", 1),
            (f"« I prefer {a} to {b}. » Quel aliment est-ce que je préfère ?", 0),
            (f"« I ordered {a} but they brought me {b}. » Qu’ai-je reçu ?", 1),
            (f"« I’d rather have {a} than {b}. » Quel aliment ai-je envie de choisir ?", 0),
        )[level]
        choices = [_FOODS[(i + d) % count][1] for d in (0, step)]
        choices.extend(_FOODS[(i + d) % count][1] for d in (5, 9, 14) if d != step)
        yield question, choices.pop(answer), choices[:3]


# Infinitif, troisième personne, forme en -ing, prétérit, participe, complément, sens.
_VERBS = (
    ("draw", "draws", "drawing", "drew", "drawn", "a map", "dessiner une carte"),
    ("write", "writes", "writing", "wrote", "written", "a story", "écrire une histoire"),
    ("make", "makes", "making", "made", "made", "a cake", "faire un gâteau"),
    ("buy", "buys", "buying", "bought", "bought", "a present", "acheter un cadeau"),
    ("sing", "sings", "singing", "sang", "sung", "a song", "chanter une chanson"),
    ("drink", "drinks", "drinking", "drank", "drunk", "some water", "boire de l’eau"),
    ("eat", "eats", "eating", "ate", "eaten", "an apple", "manger une pomme"),
    ("take", "takes", "taking", "took", "taken", "a photo", "prendre une photo"),
    ("ride", "rides", "riding", "rode", "ridden", "a bike", "faire du vélo"),
    ("build", "builds", "building", "built", "built", "a cabin", "construire une cabane"),
    ("play", "plays", "playing", "played", "played", "the piano", "jouer du piano"),
    ("wash", "washes", "washing", "washed", "washed", "a car", "laver une voiture"),
    ("carry", "carries", "carrying", "carried", "carried", "a bag", "porter un sac"),
    ("throw", "throws", "throwing", "threw", "thrown", "a ball", "lancer un ballon"),
    ("paint", "paints", "painting", "painted", "painted", "a wall", "peindre un mur"),
    ("watch", "watches", "watching", "watched", "watched", "a film", "regarder un film"),
    ("open", "opens", "opening", "opened", "opened", "a box", "ouvrir une boîte"),
    ("close", "closes", "closing", "closed", "closed", "a window", "fermer une fenêtre"),
    ("send", "sends", "sending", "sent", "sent", "a message", "envoyer un message"),
    ("clean", "cleans", "cleaning", "cleaned", "cleaned", "a room", "nettoyer une pièce"),
    ("feed", "feeds", "feeding", "fed", "fed", "a cat", "nourrir un chat"),
    ("tell", "tells", "telling", "told", "told", "a joke", "raconter une blague"),
    ("pack", "packs", "packing", "packed", "packed", "a suitcase", "faire une valise"),
    ("fly", "flies", "flying", "flew", "flown", "a kite", "faire voler un cerf-volant"),
    ("plant", "plants", "planting", "planted", "planted", "a tree", "planter un arbre"),
    ("bake", "bakes", "baking", "baked", "baked", "some bread", "faire cuire du pain"),
    ("wear", "wears", "wearing", "wore", "worn", "a hat", "porter un chapeau"),
    ("drive", "drives", "driving", "drove", "driven", "a bus", "conduire un bus"),
)
# Sujet, forme de be, possessif adjectival et pronom possessif.
_PEOPLE = (
    ("I", "am", "my", "mine"), ("you", "are", "your", "yours"),
    ("he", "is", "his", "his"), ("she", "is", "her", "hers"),
    ("we", "are", "our", "ours"), ("they", "are", "their", "theirs"),
    ("my sister", "is", "her", "hers"), ("my father", "is", "his", "his"),
    ("our parents", "are", "their", "theirs"), ("the girls", "are", "their", "theirs"),
    ("my mother", "is", "her", "hers"), ("her brother", "is", "his", "his"),
)


def _cap(s):
    return s[0].upper() + s[1:]


def _verb_forms(level, transform):
    for p, index in _sample(product(range(len(_PEOPLE)), range(len(_VERBS))), level + 2 * transform):
        person, be, _, _ = _PEOPLE[p]
        root, third, ing, past, participle, obj, _ = _VERBS[index]
        subject = _cap(person)
        singular = be == "is"
        verb = third if singular else root
        do, other = ("does", "do") if singular else ("do", "does")
        have, alt = ("has", "have") if singular else ("have", "has")
        was, were = ("were", "was") if be == "are" else ("was", "were")
        if transform:
            if level == 0:
                yield _card(
                    f"« {subject} can {root} {obj}. » Quelle action est possible ?",
                    [_VERBS[(index + n) % len(_VERBS)][6] for n in (0, 1, 4, 9)],
                )
                continue
            prompt, line, forms = (
                (),
                ("Pose la question avec can", f"{subject} can {root} {obj}.",
                 (f"Can {person} {root}", f"Does {person} can {root}", f"Can {person} {ing}", f"Can {person} to {root}")),
                ("Donne la forme négative", f"{subject} {verb} {obj}.",
                 (f"{subject} {do} not {root}", f"{subject} {other} not {root}",
                  f"{subject} {do} not {ing}", f"{subject} not {root}")),
                ("Pose la question au présent simple", f"{subject} {verb} {obj}.",
                 (f"{_cap(do)} {person} {root}", f"{_cap(other)} {person} {root}",
                  f"{_cap(do)} {person} {third}", f"Did {person} {root}")),
                ("Pose la question au prétérit", f"{subject} {past} {obj}.",
                 (f"Did {person} {root}", f"Did {person} {past}",
                  f"{_cap(do)} {person} {root}", f"Did {person} {ing}")),
                ("Pose la question au present perfect", f"{subject} {have} {participle} {obj}.",
                 (f"{_cap(have)} {person} {participle}", f"{_cap(alt)} {person} {participle}",
                  f"Did {person} {root}", f"{_cap(have)} {person} {ing}")),
            )[level]
            end = "." if level == 2 else "?"
            yield _card(f"{prompt} pour « {line} »", [f"{form} {obj}{end}" for form in forms])
        else:
            if level == 0:
                modals = ("can", "must", "will", "cannot")
                key = (index + p) % 4
                hint = ("une capacité", "une obligation", "le futur", "une incapacité")[key]
                yield (f"Complète « {subject} … {root} {obj}. » pour exprimer {hint}.",
                       modals[key], [m for m in modals if m != modals[key]])
                continue
            tense, line, forms = (
                (),
                ("au présent en be + -ing", f"{subject} … {ing} {obj}.",
                 (be, *[x for x in ("am", "is", "are", "be") if x != be])),
                ("au présent simple", f"{subject} often … {obj}.", (verb, root if singular else third, ing, past)),
                ("au présent en be + -ing", f"Right now, {person} … {obj}.",
                 (f"{be} {ing}", f"{was} {ing}", f"{be} {root}", f"{be} {third}")),
                ("au prétérit simple", f"Yesterday, {person} … {obj}.", (past, root, third, ing)),
                ("au prétérit en be + -ing", f"At noon yesterday, {person} … {obj}.",
                 (f"{was} {ing}", f"{were} {ing}", f"{be} {ing}", f"{was} {root}")),
            )[level]
            yield _card(f"Complète {tense} « {line} »", forms)


_ANIMALS = (
    ("cats", "chats"), ("dogs", "chiens"), ("horses", "chevaux"), ("birds", "oiseaux"),
    ("ducks", "canards"), ("cows", "vaches"), ("pigs", "cochons"), ("sheep", "moutons"),
    ("goats", "chèvres"), ("mice", "souris"), ("rabbits", "lapins"), ("hens", "poules"),
    ("frogs", "grenouilles"), ("turtles", "tortues"), ("snails", "escargots"),
    ("butterflies", "papillons"), ("bees", "abeilles"), ("ants", "fourmis"),
    ("dolphins", "dauphins"), ("seals", "phoques"), ("whales", "baleines"),
    ("foxes", "renards"), ("bears", "ours"), ("wolves", "loups"), ("lions", "lions"),
    ("tigers", "tigres"), ("elephants", "éléphants"), ("monkeys", "singes"),
    ("penguins", "manchots"), ("snakes", "serpents"),
)


def _number(n):
    if n < 20:
        return ("zero one two three four five six seven eight nine ten eleven twelve thirteen "
                "fourteen fifteen sixteen seventeen eighteen nineteen").split()[n]
    tens, units = divmod(n, 10)
    word = ("", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety")[tens]
    return word + ("-" + _number(units) if units else "")


def _counting(level):
    first, last = ((2, 12), (12, 22), (22, 40), (40, 60), (60, 80), (80, 100))[level]
    for i, n in _sample(product(range(len(_ANIMALS)), range(first, last)), level):
        other = n + 1 if n < 12 else n - 10
        second = (i + 7) % len(_ANIMALS)
        en, fr = _ANIMALS[i]
        if level % 2:
            question = f"Comment écrit-on « {n} {fr} » en toutes lettres en anglais ?"
            choices = [f"{_number(k)} {_ANIMALS[j][0]}" for k in (n, other) for j in (i, second)]
        else:
            question = f"« I counted {_number(n)} {en}. » Quel est le bon relevé en français ?"
            choices = [f"{k} {_ANIMALS[j][1]}" for k in (n, other) for j in (i, second)]
        yield _card(question, choices)


def _calendar(level):
    days = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
    jours = ("lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche")
    events = ("swimming", "tennis", "football", "basketball", "dance", "music", "painting",
              "piano", "guitar", "chess", "drama", "judo", "cooking", "English", "drawing")
    for d, j, h in _sample(product(range(7), range(len(events)), (2, 3, 4, 5, 6)), level):
        day, event, hour = days[d], events[j], _number(h)
        later = days[(d + 2) % 7]
        next_event = events[(j + 3) % len(events)]
        text, task, key = (
            (f"My {event} lesson is on {day} at {hour}.", "Quand a lieu le cours ?", d),
            (f"On {day}, I have a lesson at {hour}. My {event} lesson is the next day at the same time.", "Quand a lieu le second cours ?", d + 1),
            (f"My {event} lesson is at {hour} on {day}. My {next_event} lesson is on {later} at the same time.", "Quand a lieu le deuxième cours cité ?", d + 2),
            (f"Our {event} lesson starts at {hour} on {day}. We meet the day before at the same time.", "Quand nous retrouvons-nous ?", d - 1),
            (f"My {event} lesson was moved from {day} at {hour} to {later} at seven.", "Quand le cours était-il prévu au départ ?", d),
            (f"Our {event} lesson was due on {day} at {hour}, but it was postponed by exactly two days.", "Quel est le nouvel horaire ?", d + 2),
        )[level]
        options = [f"{jours[day_id % 7]} à {t} h" for day_id in (key, key + 1) for t in (h, h + 1)]
        yield _card(f"« {text} » {task}", options)


def _ownership(level):
    for (owner, be, det, pronoun), (en, _) in _sample(product(_PEOPLE, _OBJECTS), level):
        subject = _cap(owner)
        have = "has" if be == "is" else "have"
        owns = "owns" if be == "is" else "own"
        text = (
            f"{subject} {have} a {en}. This is … {en}.",
            f"{subject} {owns} this {en}. It is … {en}.",
            f"{subject} cannot find … {en}.",
            f"{subject} {owns} the {en}. This {en} is …",
            f"{subject} forgot … {en} at home yesterday.",
            f"{subject} used to own this {en}. It used to be …",
        )[level]
        use_pronoun = level in (3, 5)
        index = 3 if use_pronoun else 2
        expected = pronoun if use_pronoun else det
        alternatives = [row[index] for row in _PEOPLE[:6] if row[index] != expected]
        task = "pronom possessif" if use_pronoun else "déterminant possessif"
        yield (f"Choisis le {task} correspondant à « {owner} » pour compléter « {text} »",
               expected, alternatives[:3])


def _comparison(level):
    # Des personnages dessinés permettent de comparer des tailles fictives.
    animals = ("cat", "dog", "bird", "duck", "horse", "pig", "mouse", "hen", "frog", "fox",
               "bear", "tiger", "monkey", "elephant", "goat", "cow", "rabbit", "wolf")
    for a, distance in _sample(product(range(len(animals)), range(1, len(animals))), level):
        ids = [(a + d) % len(animals) for d in (0, distance, 3, 8, 11)]
        first, second, third, fourth = [animals[k] for k in dict.fromkeys(ids)][:4]
        lines = (
            (f"The {first} is big. The {second} is small.", "Quel animal est petit ?", second),
            (f"The {first} is faster than the {second}.", "Quel animal est le plus rapide des deux ?", first),
            (f"The {first} is younger than the {second}.", "Quel est l’animal le plus âgé des deux ?", second),
            (f"The {first} is taller than the {second}, but shorter than the {third}.", "Quel animal est le plus grand ?", third),
            (f"The {first} is not as heavy as the {second}. The {third} is lighter than the {first}.", "Quel animal est le plus léger ?", third),
            (f"The {first} is slower than the {second}. Only the {third} is slower than the {first}.", "Quel animal arrive en deuxième position par vitesse décroissante ?", first),
        )
        line, task, expected = lines[level]
        yield (f"Dans ce dessin animé, « {line} » {task}",
               expected, [animal for animal in (first, second, third, fourth) if animal != expected])


def _order(level):
    actions = [(_cap(f"{row[0]} {row[5]}"), row[6]) for row in _VERBS if row[0] not in ("wear", "drive")]
    for i, step in _sample(product(range(len(actions)), range(1, len(actions))), level):
        seq = list(dict.fromkeys((i + d) % len(actions) for d in (0, step, 6, 12, 19)))[:4]
        a, b, c, _ = [actions[j][0] for j in seq]
        text, position = (
            (f"{a}. Then {b.lower()}.", 0),
            (f"First, {a.lower()}. Next, {b.lower()}.", 1),
            (f"{a} and then {b.lower()}. Finally, {c.lower()}.", 1),
            (f"{a} before you {b.lower()}.", 0),
            (f"After you {a.lower()}, {b.lower()} before you {c.lower()}.", 2),
            (f"Don’t {a.lower()} until you {b.lower()}. Then {c.lower()}.", 1),
        )[level]
        question = ("Quelle est la première consigne ?", "Quelle action vient ensuite ?",
                    "Quelle action vient en deuxième ?", "Quelle action vient en premier ?",
                    "Quelle action vient en dernier ?", "Quelle action faut-il accomplir en premier ?")[level]
        correct = seq.pop(position)
        yield f"« {text} » {question}", actions[correct][1], [actions[j][1] for j in seq]


def exercises(grade: str):
    level = ("CE2", "CM1", "CM2", "6e", "5e", "4e").index(grade)
    groups = (_colours(level), _positions(level), _food(level), _verb_forms(level, False),
              _verb_forms(level, True), _counting(level), _calendar(level), _ownership(level),
              _comparison(level), _order(level))
    for batch in zip(*groups):
        yield from batch
