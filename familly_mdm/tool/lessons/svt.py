"""Questions de sciences du vivant et de la Terre.

Les données chiffrées sont des relevés fictifs, jamais des valeurs de référence.
Aucune mesure ni manipulation n’est demandée à l’élève.
"""

from itertools import permutations, product
from math import gcd


def _sample(items, level):
    items = list(items)
    step = 151
    while gcd(step, len(items)) != 1:
        step += 1
    for i in range(260):
        yield items[(step * i + 83 * level) % len(items)]


def _choices(items, key):
    return items[key], [item for k, item in enumerate(items) if k != key]


def _pair(a, b):
    return f"{a} puis {b}"


_ANIMALS = {
    "mammifères": ("chat", "cheval", "lapin", "écureuil", "renard", "baleine", "dauphin", "chauve-souris"),
    "oiseaux": ("merle", "poule", "aigle", "pie", "moineau", "manchot", "autruche", "chouette"),
    "insectes": ("fourmi", "mouche", "abeille", "guêpe", "coccinelle", "papillon", "libellule", "criquet"),
    "reptiles": ("tortue", "crocodile", "lézard", "couleuvre", "vipère", "iguane", "gecko", "caméléon"),
    "amphibiens": ("grenouille", "crapaud", "triton", "salamandre", "rainette"),
    "arachnides": ("araignée", "scorpion", "tique", "acarien", "opilion"),
}
_PARTS = {
    "racine": ("carotte", "panais", "salsifis", "manioc", "patate douce", "raifort"),
    "feuille": ("laitue", "épinard", "mâche", "roquette", "cresson", "chou frisé", "basilic", "menthe"),
    "fruit": ("tomate", "concombre", "courgette", "poivron", "aubergine", "pomme", "poire", "citron"),
    "graine": ("pois chiche", "lentille", "haricot sec", "petit pois", "fève écossée", "amande décortiquée"),
}
_MATERIALS = {
    "animale": ("laine de mouton", "soie de ver à soie", "cuir de vache", "plume d’oie",
                "cire d’abeille", "duvet de canard", "crin de cheval", "fourrure de lapin"),
    "végétale": ("bois de pin", "coton", "lin", "liège", "bambou", "paille de blé",
                 "fibres de chanvre", "osier", "bois de chêne", "fibres de coco"),
    "minérale": ("granit", "argile", "ardoise", "quartz", "sel gemme", "marbre",
                 "basalte", "sable de quartz", "cuivre natif", "gypse"),
}


def _classification(level, table, prompts):
    """Associer deux spécimens différents, puis repérer l’intrus à partir du CM2."""
    groups = list(table)
    pairs = [(a, b, x, y) for a, b in permutations(groups, 2)
             for x, y in product(table[a], table[b])]
    for a, b, x, y in _sample(pairs, level):
        c = next(k for k in groups if k not in (a, b))
        if level in (2, 4):
            # Trois éléments dans le groupe de x, un seul dans celui de y.
            idx = table[a].index(x)
            first = table[a][(idx + 1) % len(table[a])]
            second = table[a][(idx + 3) % len(table[a])]
            values = [first, x, second]
            values.insert((idx + table[b].index(y)) % 4, y)
            yield prompts[level] + " · ".join(values) + " ?", y, [x, first, second]
        elif level in (1, 5):
            # Quel couple pourrait bien appartenir à ces groupes, dans cet ordre ?
            # Les énoncés incluent un premier exemple pour chaque groupe.
            x2 = table[a][(table[a].index(x) + 2) % len(table[a])]
            y2 = table[b][(table[b].index(y) + 2) % len(table[b])]
            x3 = table[a][(table[a].index(x) + 1) % len(table[a])]
            y3 = table[b][(table[b].index(y) + 1) % len(table[b])]
            yield (prompts[level].format(x=x, y=y),
                   _pair(x2, y2), [_pair(y2, x2), _pair(x3, x2), _pair(y2, y3)])
        else:
            yield (prompts[level].format(x=x, y=y), _pair(a, b),
                   [_pair(b, a), _pair(c, b), _pair(a, c)])


def _animals(level):
    return _classification(level, _ANIMALS, (
        "Indique les groupes de ces animaux dans l’ordre « {x} » puis « {y} ».",
        "Cherche un animal du même groupe que « {x} », puis un du même groupe que « {y} » (oiseaux, insectes, mammifères, reptiles, amphibiens ou arachnides).",
        "Trois animaux appartiennent au même groupe (oiseaux, mammifères, insectes, reptiles, amphibiens ou arachnides). Quel est l’intrus parmi ",
        "Quel classement est correct pour ces deux fiches du musée, dans l’ordre « {x} » puis « {y} » ?",
        "Un guide sépare oiseaux, mammifères, insectes, reptiles, amphibiens et arachnides. Quel animal faut-il sortir du groupe des trois autres parmi ",
        "Dans la classification en oiseaux, mammifères, insectes, reptiles, amphibiens et arachnides, quel duo suit le même ordre de groupes que « {x} » puis « {y} » ?",
    ))


def _plants(level):
    return _classification((1, 2, 0, 4, 5, 3)[level], _PARTS, (
        "Sur ces deux étiquettes, « {x} » puis « {y} », quelles parties de plantes mange-t-on principalement ?",
        "Quel duo donne les mêmes parties comestibles que « {x} » puis « {y} », dans cet ordre (fruit, feuille, racine ou graine) ?",
        "On classe les aliments selon la partie principalement mangée (racine, feuille, fruit ou graine). Quel est l’intrus parmi ",
        "Selon la botanique, quels organes végétaux mange-t-on principalement dans l’ordre « {x} » puis « {y} » ?",
        "Trois aliments correspondent au même type d’organe végétal consommé (graine, racine, fruit ou feuille). Lequel fait exception parmi ",
        "Un botaniste remplace « {x} » puis « {y} » en gardant les catégories d’organes consommés (fruit, feuille, racine ou graine). Quel duo convient dans cet ordre ?",
    ))


def _materials(level):
    return _classification((2, 0, 1, 5, 3, 4)[level], _MATERIALS, (
        "Quelles sont les origines de ces deux matières dans l’ordre « {x} » puis « {y} » ?",
        "Quel duo a les mêmes origines (animale, végétale ou minérale) que « {x} » puis « {y} », dans cet ordre ?",
        "Trois matières ont la même origine (animale, végétale ou minérale). Quelle est l’intruse parmi ",
        "Classe ces matières selon leur origine animale, végétale ou minérale, dans l’ordre « {x} » puis « {y} ».",
        "Parmi ces échantillons, trois ont la même origine (minérale, animale ou végétale). Lequel se distingue parmi ",
        "Pour remplacer « {x} » puis « {y} », conserve dans l’ordre les origines des ressources (animale, végétale ou minérale). Quelle paire convient ?",
    ))


# Un indice courant et un indice fonctionnel pour chaque organe ou structure.
_BODY = (
    ("yeux", "voir les couleurs", "capter la lumière"),
    ("oreilles", "entendre les sons", "détecter les vibrations sonores"),
    ("nez", "sentir une odeur", "filtrer l’air à hauteur des narines"),
    ("langue", "reconnaître le goût sucré", "pousser les aliments vers la gorge"),
    ("dents", "mâcher les aliments", "broyer les aliments solides"),
    ("cœur", "pomper le sang", "propulser le sang vers les organes"),
    ("poumons", "accueillir l’air dans les alvéoles", "échanger les gaz entre air et sang"),
    ("estomac", "brasser les aliments avec le suc gastrique", "mélanger le repas au suc gastrique"),
    ("muscles", "se contracter pour bouger", "tirer sur les os en se contractant"),
    ("squelette", "soutenir le corps avec ses os", "former la charpente osseuse du corps"),
    ("cerveau", "commander les mouvements volontaires", "interpréter les messages des sens"),
    ("peau", "sentir le contact d’un tissu", "former une barrière autour du corps"),
    ("intestin grêle", "absorber la majorité des nutriments", "absorber les nutriments issus du repas"),
    ("reins", "fabriquer l’urine", "filtrer le sang pour produire l’urine"),
    ("vessie", "stocker l’urine", "retenir l’urine avant son évacuation"),
    ("trachée", "conduire l’air vers les bronches", "acheminer l’air du larynx aux bronches"),
    ("œsophage", "conduire les aliments vers l’estomac", "conduire le bol alimentaire à l’estomac"),
    ("articulations", "relier les os entre eux", "assurer la jonction entre les os"),
    ("glandes salivaires", "produire la salive", "sécréter la salive dans la bouche"),
    ("foie", "produire la bile", "fabriquer la bile pour la digestion"),
)


def _anatomy(level):
    for i, j in _sample(permutations(range(18 if level < 3 else 20), 2), level):
        a, b = _BODY[i], _BODY[j]
        c = _BODY[next(k for k in ((j + d) % len(_BODY) for d in (1, 2)) if k != i)]
        hint = 1 if level < 3 else 2
        if level in (0, 3):
            title = "À quelles parties du corps" if level == 0 else "À quelles structures du corps humain"
            yield (f"{title} correspondent, dans l’ordre, « {a[hint]} » et « {b[hint]} » ?",
                   _pair(a[0], b[0]), [_pair(b[0], a[0]), _pair(a[0], c[0]), _pair(c[0], b[0])])
        else:
            pair = _pair(a[0], b[0])
            question = {
                1: f"Relie les deux étiquettes « {pair} » à leurs rôles dans le même ordre.",
                2: f"Sur le schéma « {pair} », quelles sont les fonctions à placer dans cet ordre ?",
                4: f"Sur une planche d’anatomie, on lit « {pair} ». Quelles fonctions correspondent dans cet ordre ?",
                5: f"Deux flèches indiquent dans l’ordre « {pair} ». Quelles sont leurs fonctions respectives ?",
            }[level]
            yield (question, _pair(a[hint], b[hint]),
                   [_pair(b[hint], a[hint]), _pair(a[hint], c[hint]), _pair(c[hint], b[hint])])


def _chains(level):
    # Modèles simplifiés. La flèche va de la ressource au consommateur.
    chains = [
        (f"grains de {plant}", small, large)
        for plant, small, large in product(
            ("blé", "maïs", "seigle", "millet", "riz", "sarrasin", "sorgho"),
            ("souris", "mulot", "campagnol"),
            ("renard", "chouette", "buse", "fouine", "faucon crécerelle"),
        )
    ] + [
        (f"feuille de {plant}", small, large)
        for plant, small, large in product(
            ("chêne", "saule", "peuplier", "bouleau", "pommier", "poirier", "cerisier", "prunier", "noisetier"),
            ("chenille", "puceron", "petite sauterelle"),
            ("mésange", "rouge-gorge", "moineau", "fauvette"),
        )
    ] + [
        (f"nectar de {plant}", small, large)
        for plant, small, large in product(
            ("lavande", "trèfle", "ronce", "thym", "menthe", "sauge", "luzerne"),
            ("papillon", "mouche", "abeille"),
            ("araignée", "mante religieuse", "libellule", "guêpier"),
        )
    ]
    for plant, herbivore, predator in _sample(chains, level):
        chain = f"{plant} → {herbivore} → {predator}"
        prompt, key = (
            ("Qui mange directement la matière végétale ?", 1),
            ("Quel animal est le dernier mangeur de cette chaîne ?", 2),
            ("Quel maillon est à la fois consommateur et proie dans ce schéma ?", 1),
            ("Quel maillon représente la ressource produite par une plante ?", 0),
            ("Quel est le consommateur secondaire de cette chaîne ?", 2),
            ("Si la ressource végétale disparaît, quel maillon perd directement sa source de nourriture ?", 1),
        )[level]
        yield (f"Modèle « {chain} ». La flèche va de la nourriture au mangeur. {prompt}",
               *_choices([plant, herbivore, predator, "aucun des trois"], key))


def _survey(level):
    species = ("merle", "pie", "moineau", "rouge-gorge", "mésange", "pigeon", "étourneau", "pinson",
               "verdier", "grive", "tourterelle", "chardonneret", "geai", "corneille", "hirondelle")
    for i, j, k in _sample(permutations(range(len(species)), 3), level):
        a, b, c = species[i], species[j], species[k]
        other = next(x for x in species if x not in (a, b, c))
        site_a = [b, a] if j % 2 else [a, b]
        site_b = [c, a] if k % 2 else [a, c]
        sites = f"Parc ({', '.join(site_a)}) et jardin ({', '.join(site_b)})."
        extra = f" Haie ({b}, {c})." if level >= 3 else ""
        question, answer = (
            ("Quel oiseau a été vu dans les deux lieux ?", 0),
            ("Quel oiseau a été vu au parc mais pas au jardin ?", 1),
            ("Quelle espèce figure au jardin et manque au parc ?", 2),
            ("Quelle espèce a été observée à la fois au parc et dans la haie ?", 1),
            ("Quelle espèce figure dans les relevés du jardin et de la haie mais pas dans celui du parc ?", 2),
            ("Quelle espèce manque à la haie tout en étant présente sur les deux autres relevés ?", 0),
        )[level]
        yield f"Relevés d’oiseaux. {sites}{extra} {question}", *_choices([a, b, c, other], answer)


def _amount(value, unit, step=1):
    return f"{value} {unit}", [f"{value + k * step} {unit}" for k in (-1, 1, 2)]


def _growth(level):
    plants = ("un tournesol", "un pied de maïs", "un jeune saule", "un jeune peuplier", "un plant de tomate")
    for start, gain in _sample(product(range(12, 41), range(3, 13)), level):
        plant = plants[(start + gain) % len(plants)]
        middle = start + gain
        last = middle + 2 + start % 7
        if level == 0:
            text = f"Dans le jardin, {plant} mesurait {start} cm et mesure maintenant {middle} cm. De combien a-t-il grandi ?"
            result = gain
        elif level == 1:
            text = f"Un carnet indique pour {plant} une taille finale de {middle} cm après une croissance de {gain} cm. Quelle était sa taille initiale ?"
            result = start
        elif level == 2:
            text = f"Trois tailles successives pour {plant} donnent {start}, {middle} et {last} cm. Quelle est la croissance totale ?"
            result = last - start
        elif level == 3:
            text = f"En deux semaines, {plant} passe de {start} à {start + 2 * gain} cm. Quelle est sa croissance moyenne par semaine ?"
            result = gain
        elif level == 4:
            text = f"Chaque semaine, on mesure {plant}. On lit {start}, {middle} puis {last} cm. Si le gain de la dernière semaine se répète, quelle sera sa prochaine taille ?"
            result = last + last - middle
        else:
            text = f"En trois semaines, {plant} passe de {start} à {start + 3 * gain} cm. Quel est le gain moyen par semaine, exprimé en millimètres ?"
            result = gain * 10
        yield text, *_amount(result, "mm" if level == 5 else "cm", 10 if level == 5 else 1)


def _weather(level):
    months = ("mars", "avril", "mai", "juin")
    for i, j, k in _sample(permutations(range(3, 13), 3), level):
        temps = (i, j + 4, k + 5, max(i, j + 4, k + 5) + 2)
        rain = (5 * j, 5 * k, 5 * i, 5 * (i + j + k))
        # Le mois de pluie maximale varie selon le relevé.
        pivot = (i + 2 * j + k) % len(months)
        rain = rain[pivot:] + rain[:pivot]
        key = (i + j + k) % 4
        rows = [f"{month} {t} °C et {r} mm" for month, t, r in zip(months, temps, rain)]
        table = " · ".join(rows)
        if level == 0:
            task = f"En quel mois lit-on {rain[key]} mm de pluie ?"
        elif level == 1:
            task = f"Quel mois associe {temps[key]} °C à {rain[key]} mm de pluie ?"
        elif level == 2:
            ref = (key + 1) % 4
            delta = rain[key] - rain[ref]
            sense = "de plus" if delta > 0 else "de moins"
            task = f"Quel mois a reçu {abs(delta)} mm de pluie {sense} que {months[ref]} ?"
        elif level == 3:
            task = "De mars à mai inclus, quel est le mois le plus pluvieux ?"
            key = rain[:3].index(max(rain[:3]))
        elif level == 4:
            task = "Quel mois a reçu le moins de précipitations ?"
            key = rain.index(min(rain))
        else:
            task = "Quel mois reçoit autant de pluie que les trois autres réunis ?"
            key = rain.index(max(rain))
        yield f"Relevés du verger en {table}. {task}", *_choices(list(months), key)


def _abundance(level):
    species = ("papillons", "libellules", "abeilles", "bourdons", "coccinelles", "criquets",
               "escargots", "fourmis", "sauterelles", "araignées")
    if level == 5:
        species = tuple(x for x in species if x not in ("escargots", "araignées"))
    for n, gap in _sample(product(range(4, 24), range(2, 16)), level):
        animal = species[(n + gap) % len(species)]
        if level == 0:
            line = f"Un inventaire de deux jardins recense {n} {animal} dans le premier et {gap} dans le second. Combien au total ?"
            value = n + gap
        elif level == 1:
            line = f"On a observé {n + gap} {animal} en juin et {n} en juillet sur la même prairie. Combien de moins en juillet ?"
            value = gap
        elif level == 2:
            line = f"Sur trois parcelles, on compte respectivement {n}, {gap} et {n + gap} {animal}. Combien en tout sur les trois parcelles ?"
            value = 2 * (n + gap)
        elif level == 3:
            line = f"Un parc de {gap} hectares abrite {n * gap} {animal}. Quelle est la densité moyenne en individus par hectare ?"
            value = n
        elif level == 4:
            line = f"Dans une prairie, on recense {n * gap} {animal} sur {gap} hectares. À densité constante, quel effectif attend-on sur {gap + 2} hectares ?"
            value = n * (gap + 2)
        else:
            line = f"Un relevé compte {n * 20} insectes dont {gap * n} {animal}. Quel pourcentage représentent ces {animal} ?"
            value = 5 * gap
        if level == 5:
            yield line, *_amount(value, "%", 5)
        else:
            yield line, str(value), [str(value + delta) for delta in (-1, 1, 2)]


def _seasons(level):
    # Semaine de début des stades successifs dans un carnet d’observation fictif.
    plants = ("cerisier", "pommier", "poirier", "prunier", "abricotier", "pêcher", "cognassier")
    events = ("ouverture des bourgeons", "floraison", "premiers fruits verts", "premiers fruits mûrs")
    for start, delay, span in _sample(product(range(8, 16), range(1, 6), range(10, 18)), level):
        tree = plants[(start + delay + span) % len(plants)]
        weeks = (start, start + delay, start + delay + 2 + span % 4, start + delay + span)
        labels = " · ".join(f"{e} (S{w})" for e, w in zip(events, weeks))
        if level <= 1:
            key = (start + delay + span) % 4
            if level == 0:
                task = f"Quelle étape commence en semaine {weeks[key]} ?"
                choices = _choices(list(events), key)
            else:
                task = f"Quelle semaine correspond à l’étape « {events[key]} » ?"
                choices = _choices([str(w) for w in weeks], key)
        else:
            left, right = ((0, 3), (2, 3), (1, 3), (0, 2))[level - 2]
            days = level == 5
            unit = "jours" if days else "semaines"
            task = f"Quel délai en {unit} sépare le début des stades « {events[left]} » et « {events[right]} » ?"
            choices = _amount((weeks[right] - weeks[left]) * (7 if days else 1), unit, 7 if days else 1)
        yield f"Suivi d’un {tree} par semaine (S) • {labels}. {task}", *choices


def exercises(grade: str):
    level = ("CE2", "CM1", "CM2", "6e", "5e", "4e").index(grade)
    groups = (_animals, _plants, _materials, _anatomy, _chains, _survey, _growth,
              _weather, _abundance, _seasons)
    for batch in zip(*(group(level) for group in groups)):
        yield from batch
