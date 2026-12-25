"""Repères historiques, chronologie, lecture de sources et critique des témoignages."""

from itertools import combinations
from math import gcd

# Les années négatives représentent les années avant notre ère. Pas d’année zéro.
# Repères antiques et médiévaux notamment recoupés avec les chronologies du
# portail Odysseum (ENS-PSL) et du musée de Cluny, dossier Orient / Occident.
_ANTIQUITY = (
    (-539, "Prise de Babylone par Cyrus"),
    (-490, "Bataille de Marathon"),
    (-480, "Bataille navale de Salamine"),
    (-479, "Bataille de Platées"),
    (-447, "Début des travaux du Parthénon"),
    (-431, "Début de la guerre du Péloponnèse"),
    (-429, "Mort de Périclès"),
    (-404, "Capitulation d’Athènes face à Sparte"),
    (-399, "Procès de Socrate"),
    (-338, "Victoire de Philippe II à Chéronée"),
    (-336, "Alexandre devient roi de Macédoine"),
    (-331, "Victoire d’Alexandre à Gaugamèles"),
    (-323, "Mort d’Alexandre le Grand"),
    (-264, "Début de la première guerre punique"),
    (-221, "Unification de la Chine par les Qin"),
    (-218, "Traversée des Alpes par Hannibal"),
    (-216, "Victoire d’Hannibal à Cannes en Italie"),
    (-202, "Bataille de Zama"),
    (-146, "Destruction de Carthage par Rome"),
    (-73, "Début de la révolte de Spartacus"),
    (-58, "Début de la guerre des Gaules"),
    (-52, "Défaite de Vercingétorix à Alésia"),
    (-49, "César franchit le Rubicon"),
    (-44, "Assassinat de Jules César"),
    (-31, "Bataille d’Actium"),
    (-30, "Mort de Cléopâtre VII"),
    (-27, "Octave reçoit le titre d’Auguste"),
    (14, "Mort de l’empereur Auguste"),
    (64, "Grand incendie de Rome sous Néron"),
    (70, "Destruction du second Temple de Jérusalem"),
    (79, "Éruption qui ensevelit Pompéi"),
    (80, "Inauguration du Colisée à Rome"),
    (98, "Trajan devient empereur"),
    (117, "Hadrien devient empereur"),
    (212, "Édit de citoyenneté de Caracalla"),
    (313, "Édit de Milan"),
    (325, "Premier concile de Nicée"),
    (330, "Inauguration de Constantinople"),
    (395, "Mort de Théodose Ier"),
    (410, "Sac de Rome par les Wisigoths"),
    (476, "Fin de l’Empire romain d’Occident"),
)

_MIDDLE = (
    (507, "Victoire de Clovis à Vouillé"),
    (511, "Mort de Clovis"),
    (527, "Justinien devient empereur byzantin"),
    (537, "Inauguration de Sainte-Sophie sous Justinien"),
    (622, "Hégire de La Mecque à Médine"),
    (632, "Mort de Muhammad"),
    (711, "Début de la conquête musulmane de l’Hispanie"),
    (751, "Pépin le Bref devient roi des Francs"),
    (762, "Fondation de Bagdad par le calife al-Mansur"),
    (768, "Début du règne de Charlemagne"),
    (800, "Couronnement impérial de Charlemagne"),
    (814, "Mort de Charlemagne"),
    (843, "Partage de l’Empire au traité de Verdun"),
    (962, "Sacre impérial d’Otton Ier"),
    (987, "Hugues Capet devient roi"),
    (1066, "Bataille de Hastings"),
    (1095, "Appel à la croisade au concile de Clermont"),
    (1099, "Prise de Jérusalem par les croisés"),
    (1187, "Saladin reprend Jérusalem"),
    (1204, "Pillage de Constantinople par les croisés"),
    (1214, "Victoire de Philippe Auguste à Bouvines"),
    (1215, "Grande Charte du roi Jean en Angleterre"),
    (1226, "Louis IX devient roi de France"),
    (1258, "Prise de Bagdad par les Mongols"),
    (1270, "Mort de Louis IX près de Tunis"),
    (1291, "Prise de Saint-Jean-d’Acre par les Mamelouks"),
    (1302, "États généraux convoqués par Philippe le Bel"),
    (1337, "Début de la guerre de Cent Ans"),
    (1346, "Bataille de Crécy"),
    (1415, "Bataille d’Azincourt"),
    (1429, "Sacre de Charles VII à Reims"),
    (1431, "Mort de Jeanne d’Arc à Rouen"),
    (1453, "Prise de Constantinople par les Ottomans"),
)

_MODERN = (
    (1492, "Premier voyage de Colomb vers les Antilles"),
    (1498, "Arrivée de Vasco de Gama à Calicut"),
    (1515, "Victoire de François Ier à Marignan"),
    (1517, "Les 95 thèses de Luther"),
    (1519, "Départ de l’expédition de Magellan"),
    (1521, "Chute de Tenochtitlan face à Cortés et ses alliés"),
    (1522, "Retour de la Victoria après son tour du monde"),
    (1539, "Ordonnance de Villers-Cotterêts"),
    (1543, "Publication du traité de Copernic sur les astres"),
    (1572, "Massacre de la Saint-Barthélemy à Paris"),
    (1589, "Henri IV devient roi de France"),
    (1598, "Édit de Nantes"),
    (1610, "Assassinat d’Henri IV"),
    (1643, "Louis XIV devient roi de France"),
    (1661, "Début du gouvernement personnel de Louis XIV"),
    (1682, "Installation de la cour de Louis XIV à Versailles"),
    (1685, "Révocation de l’édit de Nantes"),
    (1715, "Mort de Louis XIV"),
)

_REVOLUTIONS = (
    (1748, "Publication de L’Esprit des lois"),
    (1751, "Premier volume de l’Encyclopédie de Diderot et d’Alembert"),
    (1759, "Publication de Candide de Voltaire"),
    (1762, "Publication du Contrat social de Rousseau"),
    (1776, "Déclaration d’indépendance des États-Unis"),
    (1783, "Traité de Paris reconnaissant les États-Unis"),
    (1787, "Signature de la Constitution américaine"),
    (1789, "Prise de la Bastille"),
    (1790, "Fête de la Fédération à Paris"),
    (1791, "Première Constitution française"),
    (1792, "Abolition de la royauté en France"),
    (1793, "Exécution de Louis XVI"),
    (1794, "Première abolition française de l’esclavage"),
    (1799, "Coup d’État du 18 Brumaire"),
    (1804, "Sacre de Napoléon Ier"),
    (1805, "Bataille d’Austerlitz"),
    (1812, "Campagne de Russie de Napoléon Ier"),
    (1815, "Défaite de Napoléon à Waterloo"),
    (1825, "Ouverture de la ligne Stockton-Darlington"),
    (1830, "Révolution des Trois Glorieuses en France"),
    (1833, "Loi Guizot sur l’instruction primaire"),
    (1848, "Abolition définitive de l’esclavage en France"),
    (1851, "Coup d’État de Louis-Napoléon Bonaparte"),
    (1852, "Proclamation du Second Empire"),
    (1861, "Début de la guerre de Sécession aux États-Unis"),
    (1864, "Loi Ollivier autorisant la grève sous conditions"),
    (1869, "Ouverture du canal de Suez"),
    (1870, "Proclamation de la IIIe République"),
    (1871, "Commune de Paris"),
    (1875, "Lois constitutionnelles de la IIIe République"),
    (1881, "Gratuité de l’école primaire publique en France"),
    (1882, "Loi Ferry sur l’instruction obligatoire"),
    (1884, "Loi française autorisant les syndicats"),
    (1889, "Inauguration de la tour Eiffel"),
    (1894, "Première condamnation d’Alfred Dreyfus"),
    (1898, "Publication de J’accuse… ! par Émile Zola"),
    (1900, "Ouverture du métro de Paris"),
    (1901, "Loi française sur les associations"),
    (1905, "Loi de séparation des Églises et de l’État"),
)

_CONTEMPORARY = (
    (1912, "Naufrage du Titanic"),
    (1914, "Début de la Première Guerre mondiale"),
    (1916, "Bataille de Verdun"),
    (1917, "Entrée en guerre des États-Unis contre l’Allemagne de Guillaume II"),
    (1918, "Armistice du 11 novembre"),
    (1919, "Signature du traité de Versailles après la Grande Guerre"),
    (1924, "Premiers Jeux olympiques d’hiver à Chamonix"),
    (1929, "Krach boursier de Wall Street"),
    (1936, "Loi sur les congés payés du Front populaire"),
    (1939, "Invasion de la Pologne par l’Allemagne nazie"),
    (1940, "Appel du 18 juin du général de Gaulle"),
    (1944, "Débarquement allié en Normandie"),
    (1945, "Fin de la Seconde Guerre mondiale"),
    (1946, "Début de la IVe République"),
    (1948, "Adoption de la Déclaration universelle des droits de l’homme"),
    (1950, "Déclaration de Robert Schuman du 9 mai"),
    (1951, "Signature du traité créant la CECA"),
    (1957, "Signature des traités de Rome créant la CEE et Euratom"),
    (1958, "Début de la Ve République"),
    (1961, "Premier vol humain dans l’espace"),
    (1962, "Indépendance de l’Algérie"),
    (1969, "Premiers pas humains sur la Lune"),
    (1974, "Majorité à 18 ans en France"),
    (1979, "Premières élections européennes au suffrage universel direct"),
    (1981, "Abolition de la peine de mort en France"),
    (1989, "Chute du mur de Berlin"),
    (1992, "Signature du traité de Maastricht"),
    (1994, "Inauguration du tunnel sous la Manche"),
    (2002, "Mise en circulation des billets et pièces en euros"),
    (2012, "Jeux olympiques d’été de Londres au XXIe siècle"),
    (2016, "Jeux olympiques d’été de Rio"),
    (2024, "Jeux olympiques d’été de Paris au XXIe siècle"),
)

# Au CE2, partir d’objets et d’activités que l’on peut retrouver sur les
# photographies de famille et les affiches anciennes.
_EVERYDAY = (
    (1876, "Brevet de Bell sur le téléphone"),
    (1886, "Brevet de Benz pour son automobile"),
    (1889, "Inauguration de la tour Eiffel"),
    (1895, "Séance payante des frères Lumière au Salon indien de Paris"),
    (1896, "Premiers Jeux olympiques modernes à Athènes"),
    (1900, "Ouverture du métro de Paris"),
    (1903, "Premier Tour de France cycliste"),
    (1909, "Traversée de la Manche en avion par Blériot"),
    (1911, "Amundsen atteint le pôle Sud"),
    (1912, "Naufrage du Titanic"),
    (1914, "Début de la Première Guerre mondiale"),
    (1918, "Armistice du 11 novembre"),
    (1924, "Premiers Jeux olympiques d’hiver à Chamonix"),
    (1927, "Vol sans escale de Lindbergh de New York à Paris"),
    (1930, "Première Coupe du monde masculine de football"),
    (1936, "Loi sur les congés payés du Front populaire"),
    (1940, "Appel du 18 juin du général de Gaulle"),
    (1945, "Fin de la Seconde Guerre mondiale"),
    (1953, "Hillary et Tenzing atteignent le sommet de l’Everest"),
    (1957, "Lancement du satellite Spoutnik 1"),
    (1961, "Premier vol humain dans l’espace"),
    (1965, "Lancement d’Astérix, premier satellite français"),
    (1968, "Jeux olympiques d’hiver à Grenoble"),
    (1969, "Premiers pas humains sur la Lune"),
    (1971, "Lancement de la station spatiale Saliout 1"),
    (1976, "Premiers vols commerciaux du Concorde"),
    (1981, "Inauguration du TGV Paris-Lyon"),
    (1989, "Chute du mur de Berlin"),
    (1992, "Jeux olympiques d’hiver à Albertville"),
    (1994, "Inauguration du tunnel sous la Manche"),
    (1998, "Première victoire des Bleus au Mondial masculin de football"),
    (2000, "Jeux olympiques d’été à Sydney"),
    (2002, "Mise en circulation des billets et pièces en euros"),
    (2004, "Jeux olympiques d’été à Athènes au XXIe siècle"),
    (2008, "Jeux olympiques d’été à Pékin"),
    (2012, "Jeux olympiques d’été de Londres au XXIe siècle"),
    (2016, "Jeux olympiques d’été de Rio"),
    (2018, "Deuxième victoire des Bleus au Mondial masculin de football"),
    (2024, "Jeux olympiques d’été de Paris au XXIe siècle"),
)

# Repères de CM1 centrés sur les traces de la Gaule, les souverains de
# France, la vie à la cour et la Révolution.
_CM1 = tuple(sorted(
    [(year, label) for year, label in _ANTIQUITY + _MIDDLE + _MODERN + _REVOLUTIONS
     if year in {-58, -52, -44, -27, 212, 476, 507, 511, 751, 768, 800, 814, 843, 987,
                 1066, 1214, 1226, 1270, 1337, 1429, 1431, 1492, 1515, 1539, 1572, 1589,
                 1598, 1610, 1643, 1661, 1682, 1685, 1715, 1789, 1791, 1792, 1793, 1799, 1804}]
    + [
        (1453, "Bataille de Castillon"),
        (1519, "Début du chantier du château de Chambord"),
        (1547, "Mort de François Ier"),
        (1594, "Sacre d’Henri IV à Chartres"),
        (1638, "Naissance du futur Louis XIV"),
        (1673, "Mort de Molière"),
        (1774, "Louis XVI devient roi"),
        (1815, "Défaite de Napoléon à Waterloo"),
    ]
))

_EVENTS = {
    "CM2": _REVOLUTIONS[21:] + _CONTEMPORARY,
    "6e": _ANTIQUITY,
    "CE2": _EVERYDAY,
    "CM1": _CM1,
    "5e": _MIDDLE + _MODERN,
    "4e": _REVOLUTIONS,
}

# Types de sources et notions de méthode communs aux périodes.
_METHOD = (
    ("frise chronologique", "ligne qui range les événements dans le temps"),
    ("siècle", "durée de cent ans"),
    ("millénaire", "durée de mille ans"),
    ("décennie", "durée de dix ans"),
    ("source orale", "témoignage transmis par la parole"),
    ("vestige", "trace matérielle laissée par une époque passée"),
    ("archéologue", "spécialiste des traces matérielles du passé et des fouilles"),
    ("généalogie", "étude des liens entre les générations d’une famille"),
    ("manuscrit", "texte écrit à la main"),
    ("biographie", "récit de la vie d’une personne"),
    ("autobiographie", "récit dans lequel une personne raconte sa propre vie"),
    ("légende de document", "court texte qui explique une image dans un manuel"),
    ("chronologie", "ordre dans lequel les événements se produisent"),
    ("fouille", "recherche méthodique de vestiges dans le sol"),
    ("inscription", "texte gravé sur un support comme une pierre"),
    ("sceau", "empreinte apposée pour authentifier un document"),
    ("archives", "ensemble de documents conservés pour servir de mémoire ou de preuve"),
    ("chronique", "récit des événements présenté dans l’ordre du temps"),
    ("portrait", "représentation d’une personne et de ses traits"),
    ("anachronisme", "objet ou détail placé par erreur dans une autre époque"),
    ("traité", "accord écrit entre des États"),
    ("dynastie", "suite de souverains d’une même famille"),
    ("monarchie", "régime dans lequel un roi ou une reine règne"),
    ("abdication", "renoncement volontaire ou forcé au trône"),
)
_TOPICS = {
    "CE2": (
        ("génération", "personnes nées à peu près à la même époque"),
        ("blason", "dessin codifié qui représente par exemple une famille ou une ville"),
        ("recensement", "opération qui compte les habitants"),
        ("musée", "lieu où des collections sont conservées et présentées au public"),
        ("commémoration", "cérémonie en souvenir d’un événement"),
        ("monument aux morts", "ouvrage qui rend hommage aux personnes mortes pour leur pays"),
        ("artisan", "personne qui fabrique ou répare des objets par son savoir-faire manuel"),
        ("patrimoine", "ensemble des biens et traditions transmis par les générations passées"),
    ),
    "CM1": (
        ("seigneurie", "territoire sur lequel un seigneur exerce ses droits"),
        ("chevalier", "combattant à cheval du Moyen Âge, reçu par l’adoubement"),
        ("donjon", "tour principale d’un château fort"),
        ("sacre", "cérémonie religieuse qui consacre le pouvoir d’un souverain"),
        ("abbaye", "monastère dirigé par un abbé ou une abbesse"),
        ("édit", "acte par lequel le roi fixe une règle"),
        ("cour", "ensemble des personnes qui entourent le souverain"),
        ("états généraux", "assemblée des représentants des trois ordres du royaume de France"),
    ),
    "CM2": (
        ("armistice", "accord qui suspend les combats entre armées ennemies"),
        ("mobilisation", "appel des soldats et des réservistes sous les drapeaux"),
        ("tranchée", "long fossé aménagé pour protéger les soldats au front"),
        ("résistance", "lutte contre un occupant et ses soutiens"),
        ("suffrage", "vote exprimé lors d’une élection"),
        ("syndicat", "organisation qui défend les intérêts professionnels de ses membres"),
        ("laïcité", "principe de neutralité religieuse de l’État et de liberté de conscience"),
        ("industrialisation", "développement de la production dans les usines à l’aide de machines"),
    ),
    "6e": (
        ("cité grecque", "petit État composé d’une ville et du territoire qui l’entoure"),
        ("agora", "place publique d’une cité grecque"),
        ("forum", "place publique d’une ville romaine"),
        ("légion", "grande unité de l’armée romaine"),
        ("polythéisme", "croyance en plusieurs dieux"),
        ("monothéisme", "croyance en un seul dieu"),
        ("hiéroglyphes", "signes de l’écriture monumentale de l’Égypte antique"),
        ("sédentarisation", "installation durable de populations en un même lieu"),
    ),
    "5e": (
        ("vassal", "personne liée à un seigneur par un serment de fidélité"),
        ("fief", "bien accordé par un seigneur à son vassal"),
        ("hommage", "cérémonie par laquelle un vassal s’engage envers son seigneur"),
        ("dîme", "prélèvement d’une part des récoltes au profit de l’Église"),
        ("pèlerinage", "voyage vers un lieu saint"),
        ("calife", "souverain musulman qui revendique la succession du prophète Muhammad"),
        ("humanisme", "courant de la Renaissance qui valorise l’être humain et les textes antiques"),
        ("mécène", "personne qui finance des œuvres artistiques ou savantes"),
    ),
    "4e": (
        ("constitution", "texte qui fixe l’organisation des pouvoirs d’un État"),
        ("suffrage censitaire", "vote réservé aux personnes qui paient un certain montant d’impôt"),
        ("abolitionnisme", "mouvement qui réclame la suppression de l’esclavage"),
        ("prolétariat", "classe sociale qui vit de la vente de sa force de travail"),
        ("exode rural", "départ massif d’habitants des campagnes vers les villes"),
        ("métropole coloniale", "État qui domine des territoires colonisés"),
        ("censure", "contrôle ou interdiction de la diffusion d’idées par une autorité"),
        ("grève", "arrêt collectif du travail pour faire aboutir des revendications"),
    ),
}

# Travailler sur les sources, en distinguant la question posée du type d’archive.
_SOURCES = (
    ("plan cadastral", "les limites des parcelles d’un village"),
    ("acte de naissance", "la date officielle de naissance d’un enfant"),
    ("contrat de mariage", "les biens mis en commun lors d’un mariage"),
    ("registre scolaire", "les noms des élèves inscrits dans une classe"),
    ("liste électorale", "les noms des électeurs inscrits dans une commune"),
    ("livre de comptes", "les recettes et les dépenses d’une boutique"),
    ("journal intime", "les émotions personnelles notées jour après jour"),
    ("carte des routes", "le tracé des routes entre plusieurs villes"),
    ("plan de maison", "la disposition des pièces d’une habitation"),
    ("règlement d’usine", "les consignes de travail imposées dans un atelier industriel"),
    ("bulletin de paie", "le salaire mensuel versé à un ouvrier"),
    ("menu de banquet", "les plats servis lors d’une fête officielle"),
    ("programme de théâtre", "la pièce annoncée pour une soirée au théâtre"),
    ("registre de port", "les navires entrés chaque jour dans un port"),
    ("horaire ferroviaire", "les heures de départ prévues pour les trains"),
    ("inventaire après décès", "les meubles possédés à la mort d’une personne"),
    ("livre de recettes", "les ingrédients et les étapes de préparation d’un plat"),
    ("partition", "les notes d’une mélodie ancienne"),
    ("affiche électorale", "le slogan choisi par un candidat"),
    ("carte postale illustrée", "la vue d’une place envoyée à un proche"),
    ("acte de vente", "le prix convenu lors de la vente d’un champ"),
    ("bail de location", "le loyer convenu pour un logement"),
    ("monnaie datée", "le portrait frappé sur une pièce et son année d’émission"),
    ("rapport de fouilles", "la couche de terre où un vase a été découvert"),
    ("arbre généalogique", "les liens de parenté sur plusieurs générations"),
)


def _year(year):
    return f"{-year} av. J.-C." if year < 0 else str(year)


def _century(n):
    numeral = ("", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX")[n % 10]
    return "X" * (n // 10) + numeral + ("er" if n == 1 else "e") + " siècle"


def _sample(rows, count, shift):
    rows = list(rows)
    step = 193
    while gcd(step, len(rows)) != 1:
        step += 2
    if len(rows) < count:
        raise ValueError("Échantillon historique incomplet")
    return [rows[(shift + i * step) % len(rows)] for i in range(count)]


def _match(items, i, j):
    a, b = items[i][0], items[j][0]
    x, y = [items[k][0] for k in ((i + step) % len(items) for step in (1, 2, 4)) if k != j][:2]
    return f"{a} puis {b}", [f"{a} puis {y}", f"{x} puis {b}", f"{b} puis {a}"]


def _concepts(grade, shift):
    words = _METHOD + _TOPICS[grade]
    for i, (word, definition) in enumerate(words):
        wrong = [words[(i + j) % len(words)] for j in (1, 2, 4)]
        yield f"Quel mot d’histoire correspond à cette définition · {definition} ?", word, [w[0] for w in wrong]
        yield f"Que signifie le terme « {word} » en histoire ?", definition, [w[1] for w in wrong]

    pairs = ((i, j) for i, j in combinations(range(len(words)), 2) if j >= len(_METHOD))
    for i, j in _sample(pairs, 220, shift):
        q = f"Lexique d’histoire · « {words[i][1]} », puis « {words[j][1]} ». Quels termes correspondent, dans cet ordre ?"
        yield (q, *_match(words, i, j))

    if grade == "CE2":
        for i, j in combinations(range(len(_SOURCES)), 2):
            q = (f"Aux archives, tu recherches {_SOURCES[i][1]}, puis {_SOURCES[j][1]}. "
                 "Quelles sources consulter en priorité, dans cet ordre ?")
            yield (q, *_match(_SOURCES, i, j))
        for i, (name, description) in enumerate(_SOURCES):
            others = [_SOURCES[(i + j) % len(_SOURCES)] for j in (1, 4, 7)]
            yield f"Quelle source renseigne directement sur {description} ?", name, [o[0] for o in others]
            if i < 11:
                yield f"Que peux-tu chercher dans ce document · {name} ?", description, [o[1] for o in others]
        return

    start = ("CM2", "6e", "CM1", "5e", "4e").index(grade) * 336 * 193
    for a, b, c in _sample(combinations(_SOURCES, 3), 336, start):
        q = (f"Tu recherches {a[1]}, {b[1]} et enfin {c[1]}. "
             "Quelles sources consulter dans cet ordre ?")
        x, y, z = a[0], b[0], c[0]
        yield q, f"{x}, {y}, {z}", [f"{x}, {z}, {y}", f"{z}, {y}, {x}", f"{y}, {x}, {z}"]


def _anchors(events):
    for i, (year, label) in enumerate(events):
        wrong = [events[(i + j) % len(events)] for j in (-3, -1, 2)]
        yield f"Quelle année correspond au repère « {label} » ?", _year(year), [_year(y) for y, _ in wrong]
        yield f"Quel événement correspond à l’année {_year(year)} ?", label, [name for _, name in wrong]
        century = (abs(year) - 1) // 100 + 1
        era = " av. J.-C." if year < 0 else ""
        q = f"Repère · {label} ({_year(year)}). À quel siècle appartient cette année ?"
        lo = max(1, century - 2)
        yield q, _century(century) + era, [_century(n) + era for n in range(lo, lo + 4) if n != century]


def _order(events, grade, shift):
    # Chaque groupe de quatre repères n’est utilisé qu’une fois, quelle que soit
    # la position demandée sur la frise. Les dates permettent de raisonner.
    count = 0
    m = len(events) // 4
    step = 173
    while gcd(m, step) != 1:
        step += 2
    for i in range(m ** 4):
        k = (shift + i * step) % (m ** 4)
        picks = sorted(events[4 * (k // m**j % m) + j] for j in range(4))
        rank = count % 4
        if grade == "CE2":
            rank = 0 if rank < 2 else 3
        target = ("en premier", "en deuxième", "en troisième", "en dernier")[rank]
        order = ((2, 0, 3, 1), (3, 1, 0, 2), (1, 3, 2, 0), (0, 2, 1, 3))[i // 4 % 4]
        cards = ", ".join(f"{picks[j][1]} ({_year(picks[j][0])})" for j in order)
        q = f"Du plus ancien au plus récent, quel fait vient {target} ? {cards}."
        if len(q) > 260:
            continue
        yield q, picks[rank][1], [picks[j][1] for j in order if j != rank]
        count += 1
        if count == 320:
            break

    def choice(item):
        year, label = item
        return f"{label} ({_year(year)})" if grade in ("CE2", "CM1") else label

    n = len(events)
    windows = ((i, j) for i in range(n) for j in range(i + 2, min(n, i + n - 3)))
    for k, (i, j) in enumerate(_sample(windows, 320, shift)):
        a, b = events[i], events[j]
        inside = events[i + 1 + k % (j - i - 1)]
        outside = events[:i] + events[j + 1:]
        q = f"Frise · {a[1]} ({_year(a[0])}), case vide, {b[1]} ({_year(b[0])}). Quel fait peut remplir la case vide ?"
        yield q, choice(inside), [choice(x) for x in _sample(outside, 3, k)]

    # Éviter la traversée de l’origine du calendrier et l’erreur d’une année.
    gaps = ((a, b) for a, b in combinations(events, 2)
            if a[0] * b[0] > 0 and b[0] - a[0] >= 3 and (grade != "CE2" or b[0] - a[0] <= 100))
    for a, b in _sample(gaps, 200, shift):
        q = f"Quel écart y a-t-il entre les deux années de la frise ? {a[1]} ({_year(a[0])}) et {b[1]} ({_year(b[0])})."
        gap = b[0] - a[0]
        yield q, f"{gap} ans", [f"{v} ans" for v in (gap - 1, gap + 1, gap + 10)]

    for a, b in _sample(combinations(events, 2), 540 - 3 * n, shift):
        x, y = _sample([entry for entry in events if entry != a and entry != b], 2, a[0] + b[0])
        q = f"Deux cartels de musée ont perdu leur date · « {a[1]} », puis « {b[1]} ». Quelles années leur correspondent dans cet ordre ?"
        first, second = _year(a[0]), _year(b[0])
        yield q, f"{first} puis {second}", [
            f"{second} puis {first}", f"{first} puis {_year(y[0])}", f"{_year(x[0])} puis {second}",
        ]


def _archives(events, grade, shift):
    # Les dates des personnes et des archives inventées sont toujours séparées
    # des repères historiques réels, qui servent à contrôler leur cohérence.
    def dated(row):
        return f"{row[1]} ({_year(row[0])})"

    spans = {}
    for year, label in events:
        for age in range(12, 49, 3):
            start = year - age
            end = min(start + 58 + age % 19, 2025)
            if start * end > 0 and start < year < end:
                spans[start, end] = dated((year, label))
    for (start, end), answer in _sample(spans.items(), 300, shift):
        outside = [dated(row) for row in events if row[0] < start or row[0] > end]
        q = (f"Biographie fictive · années de vie d’une personne ({_year(start)} – {_year(end)}). "
             "Lequel de ces événements a eu lieu de son vivant ?")
        yield q, answer, _sample(outside, 3, end)

    offsets = [(event, delta) for event in events
               for delta in (-50, -30, -25, -20, -15, -12, -10, -5, 5, 10, 12, 15, 20, 25, 30, 50)
               if (grade != "CE2" or abs(delta) <= 20) and
               event[0] * (event[0] + delta) > 0 and event[0] + delta <= 2025]
    for (year, label), delta in _sample(offsets, 300, shift):
        direction = "avant" if delta < 0 else "après"
        q = (f"Une inscription fictive est gravée {abs(delta)} ans {direction} le repère « {label} » "
             f"({_year(year)}). À quelle année correspond-elle dans notre calendrier ?")
        correct = year + delta
        wrong = (year, year - delta, correct + 1 if correct > 0 else correct - 1)
        if 0 in wrong:
            wrong = (year, correct - 3 if correct < 0 else correct + 3, wrong[2])
        yield q, _year(correct), [_year(y) for y in wrong]


def exercises(grade: str):
    events = _EVENTS[grade]
    shift = tuple(_EVENTS).index(grade) * 317
    yield from _anchors(events)
    yield from _concepts(grade, shift)
    yield from _order(events, grade, shift)
    yield from _archives(events, grade, shift)
