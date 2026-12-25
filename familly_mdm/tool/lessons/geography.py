"""Lecture de cartes, territoires, mobilités, climats et vocabulaire de géographie."""

from itertools import combinations, product
from math import gcd

_GRADES = ("CM2", "6e", "CE2", "CM1", "5e", "4e")

# Positions schématiques au degré près pour comparer les points d’une carte.
# Natural Earth, ne_110m_populated_places, domaine public.
# https://www.naturalearthdata.com/downloads/110m-cultural-vectors/110m-populated-places/
_PLACES = (
    ("Paris", "France", "Europe", 49, 2),
    ("Madrid", "Espagne", "Europe", 40, -4),
    ("Rome", "Italie", "Europe", 42, 12),
    ("Berlin", "Allemagne", "Europe", 53, 13),
    ("Lisbonne", "Portugal", "Europe", 39, -9),
    ("Bruxelles", "Belgique", "Europe", 51, 4),
    ("Londres", "Royaume-Uni", "Europe", 52, 0),
    ("Athènes", "Grèce", "Europe", 38, 24),
    ("Dublin", "Irlande", "Europe", 53, -6),
    ("Vienne", "Autriche", "Europe", 48, 16),
    ("Varsovie", "Pologne", "Europe", 52, 21),
    ("Stockholm", "Suède", "Europe", 59, 18),
    ("Oslo", "Norvège", "Europe", 60, 11),
    ("Helsinki", "Finlande", "Europe", 60, 25),
    ("Prague", "Tchéquie", "Europe", 50, 14),
    ("Budapest", "Hongrie", "Europe", 48, 19),
    ("Copenhague", "Danemark", "Europe", 56, 13),
    ("Bucarest", "Roumanie", "Europe", 44, 26),
    ("Reykjavik", "Islande", "Europe", 64, -22),
    ("Zagreb", "Croatie", "Europe", 46, 16),
    ("Rabat", "Maroc", "Afrique", 34, -7),
    ("Alger", "Algérie", "Afrique", 37, 3),
    ("Tunis", "Tunisie", "Afrique", 37, 10),
    ("Le Caire", "Égypte", "Afrique", 30, 31),
    ("Dakar", "Sénégal", "Afrique", 15, -17),
    ("Bamako", "Mali", "Afrique", 13, -8),
    ("Nairobi", "Kenya", "Afrique", -1, 37),
    ("Antananarivo", "Madagascar", "Afrique", -19, 48),
    ("Abuja", "Nigeria", "Afrique", 9, 8),
    ("Addis-Abeba", "Éthiopie", "Afrique", 9, 39),
    ("Yaoundé", "Cameroun", "Afrique", 4, 12),
    ("Luanda", "Angola", "Afrique", -9, 13),
    ("Lusaka", "Zambie", "Afrique", -15, 28),
    ("Tokyo", "Japon", "Asie", 36, 140),
    ("Pékin", "Chine", "Asie", 40, 116),
    ("New Delhi", "Inde", "Asie", 29, 77),
    ("Séoul", "Corée du Sud", "Asie", 38, 127),
    ("Bangkok", "Thaïlande", "Asie", 14, 101),
    ("Hanoï", "Viêt Nam", "Asie", 21, 106),
    ("Manille", "Philippines", "Asie", 15, 121),
    ("Katmandou", "Népal", "Asie", 28, 85),
    ("Oulan-Bator", "Mongolie", "Asie", 48, 107),
    ("Riyad", "Arabie saoudite", "Asie", 25, 47),
    ("Amman", "Jordanie", "Asie", 32, 36),
    ("Bagdad", "Irak", "Asie", 33, 44),
    ("Ottawa", "Canada", "Amérique du Nord", 45, -76),
    ("Washington", "États-Unis", "Amérique du Nord", 39, -77),
    ("Mexico", "Mexique", "Amérique du Nord", 19, -99),
    ("La Havane", "Cuba", "Caraïbes", 23, -82),
    ("Kingston", "Jamaïque", "Caraïbes", 18, -77),
    ("Brasília", "Brésil", "Amérique du Sud", -16, -48),
    ("Buenos Aires", "Argentine", "Amérique du Sud", -35, -58),
    ("Lima", "Pérou", "Amérique du Sud", -12, -77),
    ("Santiago", "Chili", "Amérique du Sud", -33, -71),
    ("Bogotá", "Colombie", "Amérique du Sud", 5, -74),
    ("Montevideo", "Uruguay", "Amérique du Sud", -35, -56),
    ("Caracas", "Venezuela", "Amérique du Sud", 11, -67),
    ("Canberra", "Australie", "Océanie", -35, 149),
    ("Wellington", "Nouvelle-Zélande", "Océanie", -41, 175),
    ("Suva", "Fidji", "Océanie", -18, 178),
)

_WORDS = (
    ("île", "terre entourée d’eau de tous les côtés"),
    ("archipel", "ensemble d’îles proches les unes des autres"),
    ("presqu’île", "terre presque entourée d’eau et reliée au continent"),
    ("détroit", "passage maritime naturel et étroit entre deux terres"),
    ("isthme", "bande de terre étroite reliant deux grandes terres"),
    ("cap", "pointe de terre qui avance dans la mer"),
    ("littoral", "zone de contact entre la terre et la mer"),
    ("falaise", "paroi rocheuse très raide sur une côte"),
    ("delta", "embouchure où un fleuve se divise en plusieurs bras entre des dépôts de sable ou de boue"),
    ("source", "lieu où un cours d’eau prend naissance"),
    ("confluent", "lieu de rencontre de deux cours d’eau"),
    ("affluent", "cours d’eau qui se jette dans un autre cours d’eau"),
    ("fleuve", "cours d’eau qui se jette dans une mer ou un océan"),
    ("lac", "étendue d’eau entourée de terres à l’intérieur des continents"),
    ("canal", "voie d’eau creusée par les humains"),
    ("vallée", "creux allongé entre deux versants"),
    ("col", "passage bas entre deux sommets"),
    ("plateau", "étendue assez plane en hauteur, entaillée par des vallées"),
    ("altitude", "hauteur d’un lieu par rapport au niveau de la mer"),
    ("frontière", "limite entre deux États"),
    ("capitale", "ville où se trouvent les principales institutions d’un pays"),
    ("banlieue", "ensemble des communes urbaines autour d’une ville-centre"),
    ("port", "lieu aménagé pour accueillir les bateaux"),
    ("aéroport", "ensemble de pistes et de bâtiments destinés au transport aérien"),
    ("gare", "lieu aménagé pour l’arrêt des trains et l’accueil des voyageurs"),
    ("aqueduc", "ouvrage qui transporte de l’eau jusqu’à une ville"),
    ("barrage", "ouvrage qui retient une partie de l’eau d’une rivière"),
    ("légende", "partie de la carte qui explique ses signes et ses couleurs"),
    ("échelle", "rapport entre les distances sur la carte et les distances réelles"),
    ("équateur", "ligne imaginaire qui sépare la Terre en hémisphères Nord et Sud"),
    ("méridien", "demi-cercle imaginaire reliant les deux pôles"),
    ("atlas", "recueil de cartes géographiques"),
)

_TOPICS = {
    "CE2": (
        ("hameau", "petit groupe de maisons à l’écart d’un village"),
        ("verger", "terrain planté d’arbres fruitiers"),
        ("prairie", "terrain couvert d’herbe où l’on fait paître les animaux"),
        ("vignoble", "terrain consacré à la culture de la vigne"),
        ("forêt", "vaste étendue couverte d’arbres"),
        ("rivage", "bord d’un lac ou de la mer"),
        ("ruisseau", "petit cours d’eau naturel"),
        ("sentier", "chemin étroit surtout emprunté à pied"),
        ("place", "espace ouvert et dégagé entre des bâtiments dans une ville"),
        ("carrefour", "lieu où plusieurs voies se croisent"),
    ),
    "CM1": (
        ("commune", "territoire administré en France par un conseil municipal"),
        ("mairie", "bâtiment où siègent le maire et son équipe"),
        ("département", "division administrative française qui gère notamment les collèges"),
        ("région", "collectivité française qui gère notamment les lycées"),
        ("lotissement", "terrain divisé en lots destinés à la construction"),
        ("quartier", "partie d’une ville ayant une certaine unité"),
        ("usine", "bâtiment où sont fabriqués des produits à l’aide de machines"),
        ("exploitation agricole", "ensemble de terres et de bâtiments gérés par un agriculteur"),
        ("centre commercial", "ensemble de magasins regroupés dans un même aménagement"),
        ("zone piétonne", "espace où la circulation est réservée principalement aux marcheurs"),
    ),
    "CM2": (
        ("tramway", "transport urbain qui circule sur des rails souvent posés dans la rue"),
        ("piste cyclable", "voie aménagée pour les vélos, séparée des voitures"),
        ("covoiturage", "partage d’une voiture pour un trajet commun"),
        ("correspondance", "changement de train ou de bus au cours d’un voyage"),
        ("télétravail", "travail à distance grâce aux outils numériques"),
        ("fibre optique", "fil qui transporte des données grâce à des signaux lumineux"),
        ("écoquartier", "quartier conçu pour réduire son impact sur l’environnement"),
        ("compostage", "transformation des déchets organiques en matière pour nourrir les sols"),
        ("recyclage", "réutilisation des matériaux issus des déchets pour fabriquer de nouveaux produits"),
        ("parc relais", "parking où l’on laisse sa voiture pour prendre les transports en commun"),
    ),
    "6e": (
        ("métropole", "grande ville qui concentre des fonctions de commandement"),
        ("densité de population", "nombre moyen d’habitants par unité de surface"),
        ("foyer de peuplement", "vaste espace où se concentre une population nombreuse"),
        ("désert chaud", "milieu où les pluies sont très rares et les températures souvent élevées"),
        ("oasis", "espace cultivé dans le désert grâce à la présence d’eau"),
        ("station balnéaire", "lieu de séjour touristique aménagé au bord de la mer"),
        ("bidonville", "quartier d’habitations précaires souvent faites de matériaux récupérés"),
        ("parallèle", "cercle imaginaire parallèle à l’équateur"),
        ("latitude", "distance angulaire par rapport à l’équateur"),
        ("longitude", "distance angulaire à l’est ou à l’ouest du méridien de Greenwich"),
    ),
    "5e": (
        ("solde migratoire", "différence entre arrivées et départs sur un territoire"),
        ("solde naturel", "différence entre naissances et décès"),
        ("exode rural", "départ massif d’habitants des campagnes vers les villes"),
        ("irrigation", "apport d’eau aux cultures par des aménagements humains"),
        ("nappe phréatique", "réserve d’eau souterraine proche de la surface"),
        ("pénurie", "manque d’une ressource par rapport aux besoins"),
        ("aléa", "phénomène potentiellement dangereux susceptible de se produire"),
        ("vulnérabilité", "fragilité d’un territoire ou de ses habitants face à un danger"),
        ("déforestation", "disparition durable des forêts au profit d’autres usages du sol"),
        ("énergie renouvelable", "énergie provenant d’une source qui se reconstitue à l’échelle humaine"),
    ),
    "4e": (
        ("mondialisation", "mise en relation croissante des territoires à l’échelle de la planète"),
        ("conteneur", "grande boîte standardisée adaptée au bateau, au train et au camion"),
        ("exportation", "vente de biens ou de services à l’étranger"),
        ("importation", "achat de biens ou de services à l’étranger"),
        ("façade maritime", "ensemble de grands ports reliés aux réseaux mondiaux sur un même littoral"),
        ("arrière-pays portuaire", "territoire desservi par un port à l’intérieur des terres"),
        ("transbordement", "transfert de marchandises d’un navire à un autre"),
        ("urbanisation", "augmentation de la part de la population vivant en ville"),
        ("étalement urbain", "extension des surfaces bâties en périphérie des villes"),
        ("mégalopole", "vaste ensemble urbain associant plusieurs grandes métropoles proches"),
    ),
}


def _walk(n, offset):
    """Parcours sans remise, indépendant du générateur aléatoire de Python."""
    step = 173
    while gcd(step, n) != 1:
        step += 2
    for i in range(n):
        yield (offset + i * step) % n


def _sample(rows, count, offset):
    rows = list(rows)
    if len(rows) < count:
        raise ValueError("Échantillon géographique incomplet")
    for i, index in enumerate(_walk(len(rows), offset)):
        if i == count:
            break
        yield rows[index]


def _others(items, index):
    return [items[(index + step) % len(items)] for step in (1, 3, 5)]


def _pairs(a, b, x, y):
    return f"{a} puis {b}", [f"{a} puis {y}", f"{x} puis {b}", f"{b} puis {a}"]


def _capitals():
    regions = tuple(dict.fromkeys(row[2] for row in _PLACES))
    for i, (city, country, region, _, _) in enumerate(_PLACES):
        other = _others(_PLACES, i)
        yield f"Pays à situer sur la carte du monde · {country}. Quelle est sa capitale ?", city, [p[0] for p in other]
        yield f"Dans quel pays se trouve la capitale nommée « {city} » ?", country, [p[1] for p in other]
        # Les Caraïbes sont une subdivision de l’Amérique du Nord.
        choices = [r for r in regions if r != region and not {r, region} <= {"Caraïbes", "Amérique du Nord"}]
        yield f"Dans quelle grande région du monde se situe la capitale « {city} » ?", region, choices[i % 3:i % 3 + 3]


def _territories(grade, shift):
    if grade == "CM2":
        yield from _capitals()
    elif grade == "6e":
        for i, (city, country, _, lat, lon) in enumerate(_PLACES):
            point = f"{_coord(lat, 3)}, {_coord(lon, 4)}"
            for axis, field in ((3, "latitude"), (4, "longitude")):
                options = [_coord(v, axis) for v in (lat, lon, -lat, -lon, lat + 1, lat + 2, lat + 3)]
                target = _coord(lat if axis == 3 else lon, axis)
                others = [v for v in dict.fromkeys(options) if v != target and (axis == 4 or int(v.split("°")[0]) <= 90)]
                q = f"Position simplifiée de la capitale « {city} » · {point}. Quelle est sa {field} ?"
                yield q, target, others[:3]
            opts = _others(_PLACES, i)
            q = f"Pays · {country}. À quelle ville correspond le point marquant sa capitale vers {point} ?"
            yield q, city, [p[0] for p in opts]
    else:
        for a, b in _sample(combinations(range(3, 35), 2), 180, shift):
            if grade == "CE2":
                q = f"Village fictif · {a} familles vivent près de la mairie et {b} autres près du stade. Combien de familles dans ces deux quartiers ?"
                values = (a + b, b, a, a + b + 1)
            elif grade == "CM1":
                q = f"Relief fictif · une ferme se situe à {a * 10} m d’altitude et une école à {b * 10} m. Quelle est la différence d’altitude en mètres ?"
                values = tuple(10 * x for x in (b - a, b, a + b, b - a + 1))
            elif grade == "5e":
                q = f"Une commune fictive de {a} km² compte {a * b * 10} habitants. Quelle est sa densité en habitants par km² ?"
                values = (b * 10, b, b * 100, a * 10 + 1)
            else:
                q = f"Un port fictif reçoit {a} milliers de tonnes par importation et en exporte {b} milliers. De combien les exportations dépassent-elles les importations, en milliers de tonnes ?"
                values = (b - a, b, b + a, b - a + 1)
            yield q, str(values[0]), [str(x) for x in values[1:]]

    start = _GRADES.index(grade) * 295 * 173
    for i, j in _sample(combinations(range(len(_PLACES)), 2), 300, start):
        first, second = _PLACES[i], _PLACES[j]
        wrong = [p for p in _others(_PLACES, i) if p != second]
        if (i + j) % 2:
            q = f"Deux étapes dans un carnet de voyage · {first[0]}, puis {second[0]}. Quels pays sont visités dans cet ordre ?"
            yield (q, *_pairs(first[1], second[1], wrong[0][1], wrong[1][1]))
        else:
            q = f"Un atlas montre les capitales de ces deux pays, dans l’ordre suivant · {first[1]}, {second[1]}. Quelles villes vois-tu ?"
            yield (q, *_pairs(first[0], second[0], wrong[0][0], wrong[1][0]))


def _vocabulary(grade, shift):
    shared = list(_sample(_WORDS, 22, shift))
    words = shared + list(_TOPICS[grade])
    for i, (word, definition) in enumerate(words):
        wrong = _others(words, i)
        yield f"Quel mot désigne cette réalité géographique · {definition} ?", word, [w[0] for w in wrong]
        yield f"Dans un atlas, que signifie le terme « {word} » ?", definition, [w[1] for w in wrong]

    pairs = ((i, j) for i, j in combinations(range(len(words)), 2) if j >= len(shared))
    for i, j in _sample(pairs, 256, shift):
        a, b = words[i], words[j]
        others = [w for w in _others(words, i) if w != b]
        q = f"Un croquis a deux annotations · « {a[1]} », puis « {b[1]} ». Quels mots faut-il écrire dans cet ordre ?"
        yield (q, *_pairs(a[0], b[0], others[0][0], others[1][0]))


def _coord(n, axis):
    if not n:
        return "0°"
    return f"{abs(n)}° {('NS' if axis == 3 else 'EO')[n < 0]}"


def _maps(grade, shift):
    # Le repère est une carte plane et non la direction à suivre sur un globe.
    quadrants = ["nord-est", "nord-ouest", "sud-est", "sud-ouest"]
    pairs = ((a, b) for a, b in combinations(_PLACES, 2)
             if abs(a[3] - b[3]) >= 4 and 4 <= abs(a[4] - b[4]) < 160)
    primary = grade in ("CE2", "CM1", "CM2")
    group = ("CE2", "CM1", "CM2") if primary else ("6e", "5e", "4e")
    for a, b in _sample(pairs, 300, group.index(grade) * 300 * 173):
        north, east = a[3] > b[3], a[4] > b[4]
        if primary:
            vertical = "haut" if north else "bas"
            side = "droite" if east else "gauche"
            q = (f"Sur la carte, le nord est en haut. Le point « {a[0]} » est plus {vertical} et plus à {side} "
                 f"que « {b[0]} ». Dans quelle direction se trouve le premier point depuis le second ?")
        else:
            labels = [f"{p[0]} ({_coord(p[3], 3)}, {_coord(p[4], 4)})" for p in (a, b)]
            q = (f"Planisphère centré sur Greenwich, positions simplifiées · {labels[0]} et {labels[1]}. "
                 f"Dans quel quadrant du plan se trouve {a[0]} par rapport à {b[0]} ?")
        answer = quadrants[(not north) * 2 + (not east)]
        yield q, answer, [x for x in quadrants if x != answer]

    # Tirer quatre points distincts en répartissant les villes sur le planisphère.
    count = 0
    for k in _walk(15**4, shift):
        cities = [_PLACES[4 * (k // 15**i % 15) + i] for i in range(4)]
        axis = 3 + count % 2
        if len({p[axis] for p in cities}) < 4:
            continue
        ordered = sorted(cities, key=lambda p: p[axis])
        label = ("sud", "ouest", "nord", "est")[count % 4]
        if primary:
            direction = "nord" if axis == 3 else "est"
            a, b, c, d = (p[0] for p in ordered)
            q = (f"Carte simplifiée · {c} est plus à l’est que {b}. {b} est plus à l’est que {a}. {d} est plus à l’est que {c}. "
                 if direction == "est" else
                 f"Carte simplifiée · {b} est plus au nord que {a}. {d} est plus au nord que {c}. {c} est plus au nord que {b}. ")
        else:
            kind = "Latitudes" if axis == 3 else "Longitudes"
            q = kind + " simplifiées · " + ", ".join(f"{p[0]} {_coord(p[axis], axis)}" for p in cities) + ". "
        q += "Quelle ville est la plus " + ("à l’" if axis == 4 else "au ") + label + " ?"
        answer = ordered[-1 if count % 4 >= 2 else 0][0]
        yield q, answer, [p[0] for p in cities if p[0] != answer]
        count += 1
        if count == 300:
            break


def _grid(grade, shift):
    n = {"CE2": 7, "CM1": 8, "CM2": 9, "6e": 10, "5e": 12, "4e": 14}[grade]
    cells = list(product(range(n), repeat=2))
    routes = ((a, b) for a, b in combinations(cells, 2)
              if a[0] != b[0] and a[1] != b[1] and (grade != "CE2" or b[0] - a[0] <= 3))

    def cell(x, y):
        return chr(65 + x) + str(y + 1)

    for k, ((x, y), (u, v)) in enumerate(_sample(routes, 300, shift)):
        if k % 2:
            x, y, u, v = u, v, x, y
        dx, dy = abs(u - x), abs(v - y)
        if grade == "CE2":
            directions = ("à droite" if u > x else "à gauche", "en bas" if v > y else "en haut")
        else:
            directions = ("vers l’est" if u > x else "vers l’ouest", "vers le sud" if v > y else "vers le nord")
        route = f"{dx} case{'s' if dx > 1 else ''} {directions[0]} puis {dy} case{'s' if dy > 1 else ''} {directions[1]}"
        rule = "Plan fictif · nord en haut, colonnes A, B… vers la droite, lignes 1, 2… vers le bas. "
        if grade in ("5e", "4e") or grade == "6e" and k % 3 == 0:
            q = rule + f"Après {route}, tu arrives en {cell(u, v)}. Quelle était la case de départ ?"
            target = cell(x, y)
            wrong = [cell(x, v), cell(u, y), cell(u, v)]
        else:
            q = rule + f"Départ en {cell(x, y)}. Parcours {route}. Quelle est la case d’arrivée ?"
            target = cell(u, v)
            wrong = [cell(x, v), cell(u, y), cell(x, y)]
        yield q, target, wrong


def _scale(grade, shift):
    meters = {
        "CE2": (2, 3, 4, 5, 10), "CM1": (2, 3, 4, 5, 25),
        "CM2": (10, 20, 50, 100, 200), "6e": (100, 250, 500, 1000, 2000),
        "5e": (150, 300, 400, 800, 1500), "4e": (500, 1250, 2000, 2500, 5000),
    }[grade]
    unit = "carreau" if grade == "CE2" else "cm"
    for m, (a, b) in _sample(product(meters, combinations(range(1, 13), 2)), 300, shift):
        if grade == "4e":
            q = (f"Sur une carte fictive, deux tronçons d’une voie ferrée mesurent {a} cm et {b} cm. "
                 f"La ligne fait {(a + b) * m} m en réalité. Quelle est l’échelle ?")
            choices = [f"1/{100 * z}" for z in (m, m // 2, m * 2, m * 10)]
        else:
            scale = f"1 {unit} représente {m} m" if grade in ("CE2", "CM1", "CM2") else f"échelle 1/{m * 100}"
            if grade == "CE2":
                segments = f"{a} carreau{'x' if a > 1 else ''} puis {b} carreaux"
            else:
                segments = f"{a} cm puis {b} cm"
            q = f"Plan fictif · {scale}. Le sentier suit deux tronçons de {segments}. Quelle distance réelle parcourt-on en tout ?"
            choices = [f"{z * m} m" for z in (a + b, b, b - a, a + b + 1)]
        yield q, choices[0], choices[1:]


# Indicateurs et critères explicites. Aucun chiffre n’est attribué à une ville réelle.
_INDICATORS = {
    "CE2": (("arbres dans le parc", "le parc le plus boisé en nombre d’arbres"),
            ("aires de jeux", "le moins d’aires de jeux"), ("passages piétons", "le plus de passages piétons")),
    "CM1": (("logements neufs", "le plus de nouveaux logements"), ("places en crèche", "le moins de places en crèche"),
            ("commerces alimentaires", "le plus de commerces alimentaires")),
    "CM2": (("km de pistes cyclables", "le plus long réseau cyclable"), ("minutes de trajet vers la gare", "l’accès le plus rapide à la gare"),
            ("bus par jour", "le service de bus le plus fréquent sur la journée")),
    "6e": (("habitants par km²", "la plus forte densité"), ("km jusqu’au collège", "la plus courte distance au collège"),
           ("hectares cultivés", "la plus grande surface cultivée")),
    "5e": (("part des logements reliés à l’eau potable, en %", "la meilleure couverture en eau potable"),
           ("litres d’eau consommés par personne et par jour", "la consommation individuelle la plus faible"),
           ("part de l’énergie renouvelable, en %", "la plus forte part d’énergie renouvelable")),
    "4e": (("milliers de conteneurs chargés", "le plus grand nombre de conteneurs chargés"),
           ("heures nécessaires au déchargement", "le déchargement le plus rapide"),
           ("lignes maritimes régulières", "le plus de liaisons maritimes régulières")),
}


def _tables(grade, shift):
    names = ("Belval", "Montclair", "Ormeville", "Rochebourg")
    months = ("janvier", "avril", "juillet", "octobre")
    for i, k in enumerate(_sample(range(89**2), 300, shift)):
        # Deux progressions de lecture de tableau, avec des valeurs toutes distinctes.
        values = [5 + (k // 89 + j * (1 + k % 88)) % 89 for j in range(4)]
        metric, criterion = _INDICATORS[grade][i % 3]
        table = ", ".join(f"{name} {v}" for name, v in zip(names, values))
        answer = (min if i % 3 == 1 else max)(range(4), key=values.__getitem__)
        yield f"Villes fictives · {metric}. {table}. Quelle ville a {criterion} ?", names[answer], [p for p in names if p != names[answer]]

        rain = i % 2 == 0
        if rain:
            values = [v * 2 for v in values]
        else:
            values = [v // 3 for v in values]
            if len(set(values)) < 4:
                values = [5 + (k // 89 + j * (1 + k % 30)) % 31 for j in range(4)]
        data = "pluie en mm" if rain else "température moyenne en °C"
        criterion = ("le plus sec", "le plus froid", "le plus pluvieux", "le plus chaud")[i % 4]
        table = ", ".join(f"{month} {v}" for month, v in zip(months, values))
        answer = (min if i % 4 < 2 else max)(range(4), key=values.__getitem__)
        yield f"Relevé fictif · {data}. {table}. Parmi ces mois, lequel est {criterion} ?", months[answer], [m for m in months if m != months[answer]]


def exercises(grade: str):
    shift = _GRADES.index(grade) * 317
    yield from _territories(grade, shift)
    yield from _vocabulary(grade, shift)
    yield from _maps(grade, shift)
    yield from _grid(grade, shift)
    yield from _scale(grade, shift)
    yield from _tables(grade, shift)
