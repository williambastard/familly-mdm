"""Banque de mathématiques. Chaque série mêle 13 familles de problèmes."""
from fractions import Fraction


def _decimal(value, digits):
    # Scaled integers avoid rounding currency or measurement exercises.
    if not digits:
        return str(value)
    whole, part = divmod(abs(value), 10 ** digits)
    text = f"{whole},{part:0{digits}d}".rstrip("0").rstrip(",")
    return ("−" if value < 0 else "") + text


def _clock(minutes):
    return f"{minutes // 60} h {minutes % 60:02d}"


def _q(question, answer, *errors, unit="", digits=0, step=1, signed=False, clock=False):
    def display(value):
        text = _clock(value) if clock else _decimal(value, digits)
        return text + (" " + unit if unit else "")

    correct = display(answer)
    wrong = []
    # Prefer plausible calculation errors, then nearby results. Fractions compare by value.
    nearby = (answer + step, answer - step, answer + 2 * step, answer - 2 * step, answer + 3 * step)
    for value in (*errors, *nearby):
        if not signed and value <= 0:
            continue
        text = display(value)
        if text != correct and text not in wrong:
            wrong.append(text)
        if len(wrong) == 3:
            return question, correct, wrong
    raise ValueError(f"Choix insuffisants pour {question}")


def _elementary(grade, n):
    x, y = n % 20, n // 20
    if grade in ("CE2", "CM1"):
        a = (136 if grade == "CE2" else 2763) + 7 * x
        b = (47 if grade == "CE2" else 894) + 9 * y
        yield _q(f"La bibliothèque possède {a} albums et {b} romans. Combien de livres cela fait-il ?",
                 a + b, a + b - 10, a - b)
        a = (462 if grade == "CE2" else 6021) + 13 * x
        b = (78 if grade == "CE2" else 1948) + 11 * y
        yield _q(f"Un spectacle propose {a} places. On a vendu {b} billets. Combien de places restent libres ?",
                 a - b, a - b + 10, a + b)
        a, b = 11 + x, (2 if grade == "CE2" else 12) + y
        yield _q(f"On range {a} crayons dans chacune des {b} boîtes. Combien de crayons a-t-on rangés ?",
                 a * b, a + b, a * (b - 1), b * (a + 1))
    else:
        digits = 1 if grade == "CM2" else 2
        a, b = 126 + 11 * x, 38 + 7 * y
        yield _q(f"Calcule {_decimal(a, digits)} + {_decimal(b, digits)}.",
                 a + b, a + b - 10, a - b, digits=digits)
        a, b = 1289 + 31 * x, 347 + 23 * y
        if grade == "6e":
            a += 2400
        yield _q(f"Un achat de {_decimal(b, 2)} € est payé avec {_decimal(a, 2)} €. Combien doit-on rendre ?",
                 a - b, a - b - 10, a + b, digits=2, unit="€")
        a, b = 13 + 2 * x, 3 + y
        if grade == "CM2":
            yield _q(f"Une bouteille contient {_decimal(a, 1)} L. Quel volume contiennent {b} bouteilles identiques ?",
                     a * b, a * (b - 1), a + b * 10, digits=1, unit="L")
        else:
            yield _q(f"Un rectangle mesure {_decimal(a, 1)} m sur {_decimal(b, 1)} m. Quelle est son aire ?",
                     a * b, (a + b) * 10, 2 * (a + b) * 10, digits=2, unit="m²")

    # Grouping, parts of a quantity, then time intervals.
    if grade == "CE2":
        count, shares = 3 + n % 25, 2 + n // 25
        yield _q(f"On partage {count * shares} images à parts égales entre {shares} enfants. Combien chacun en reçoit-il ?",
                 count, shares, count + 2)
        yield _q(f"Quelle est la moitié de {2 * (13 + n)} ?", 13 + n, 2 * (13 + n) - 2, 4 * (13 + n))
    elif grade == "CM1":
        count, shares = 14 + 3 * x, 3 + y
        yield _q(f"Un fleuriste fait des bouquets de {shares} roses avec {count * shares} roses. Combien de bouquets obtient-il ?",
                 count, shares, count + 10)
        divisor = (2, 3, 4, 5)[n % 4]
        yield _q(f"Combien vaut 1/{divisor} de {(16 + n // 4) * divisor} ?",
                 16 + n // 4, (16 + n // 4) * divisor - divisor)
    elif grade == "CM2":
        seats, buses = 32 + x, 2 + y
        total = seats * buses + 1 + x
        yield _q(f"Il faut transporter {total} personnes. Un car peut prendre {seats} personnes. Quel est le nombre minimum de cars ?",
                 buses + 1, buses, buses + 2, buses - 1)
        p, q = ((1, 2), (1, 3), (2, 3), (1, 4), (3, 4), (2, 5), (3, 5), (4, 5), (3, 8), (5, 8))[y]
        base = 8 + x
        yield _q(f"Calcule {p}/{q} de {q * base}.", p * base, base, q * base - p * base, p * base + p)
    else:
        divisor, quotient = 11 + y, 14 + x
        remainder = 1 + x % (divisor - 1)
        yield _q(f"Quel est le reste de la division euclidienne de {quotient * divisor + remainder} par {divisor} ?",
                 remainder, divisor - remainder, 1 + remainder % (divisor - 1), 1 + (remainder + 1) % (divisor - 1))
        percent, total = (5, 10, 15, 20, 25, 30, 40, 50, 60, 75)[y], 20 * (3 + x)
        value = total * percent // 100
        yield _q(f"Dans un club de {total} membres, {percent} % sont juniors. Combien y a-t-il de juniors ?",
                 value, total - value, value + total // 20, value - total // 20)

    start = 8 * 60 + 31 + 7 * x
    duration = 24 + 7 * y
    if grade == "CE2":
        yield _q(f"Le dessin animé commence à {_clock(start)} et dure {duration} min. À quelle heure finit-il ?",
                 start + duration, start + duration + 10, start + duration - 5, clock=True)
    elif grade == "CM1":
        end = start + duration + 60
        yield _q(f"Le train part à {_clock(start)} et arrive à {_clock(end)} le même jour. Combien de minutes dure le trajet ?",
                 end - start, duration, duration + 100, duration + 50, unit="min")
    elif grade == "CM2":
        end = start + duration + 120
        yield _q(f"Un film de {_clock(duration + 120)} finit à {_clock(end)}. À quelle heure a-t-il commencé ?",
                 start, start + 60, start - 10, start + 5, clock=True)
    else:
        end = start + duration + 180
        yield _q(f"Une randonnée va de {_clock(start)} à {_clock(end)}, avec une pause de 25 min. Quelle est la durée de marche ?",
                 end - start - 25, end - start, end - start + 25, end - start - 15, clock=True)

    length, width = 15 + x, 3 + y
    if grade == "CE2":
        yield _q(f"Un jardin rectangulaire mesure {length} m sur {width} m. Quelle distance fait-on en faisant le tour complet ?",
                 2 * (length + width), length + width, length * width, 2 * length + width, unit="m")
        price, amount = 12 + x, 2 + y
        yield _q(f"Un sac coûte {price} € et une gourde {amount} €. Combien reste-t-il sur 50 € après ces deux achats ?",
                 50 - price - amount, price + amount, 50 - price, 50 - price + amount, unit="€")
        a, b = 29 + x, 56 + 8 * y
        yield _q(f"Quel nombre faut-il ajouter à {a} pour obtenir {a + b} ?", b, 2 * a + b, b - 10)
        a, b, c = 36 + x, 8 + y, 3 + x % 5
        yield _q(f"Au départ, un bus transporte {a} passagers. À l’arrêt, {b} descendent et {c} montent. Combien sont à bord ?",
                 a - b + c, a - b, a + b - c, a - b - c)
        first, jump = 4 + x, 2 + y
        yield _q(f"On avance toujours du même nombre. Complète la suite {first}, {first + jump}, {first + 2 * jump}, …",
                 first + 3 * jump, first + 4 * jump, first + 2 * jump + 1)
        metres, cm = 2 + x, 6 + 9 * y
        yield _q(f"Combien de centimètres font {metres} m et {cm} cm ?",
                 100 * metres + cm, 10 * metres + cm, 100 * metres, unit="cm")
        twos, ones = 2 + x, 2 + y
        yield _q(f"Une tirelire contient {twos} pièces de 2 € et {ones} pièces de 1 €. Quelle somme contient-elle ?",
                 2 * twos + ones, twos + ones, 2 * (twos + ones), 2 * twos, unit="€")
    elif grade == "CM1":
        yield _q(f"Un terrain rectangulaire mesure {length} m sur {width} m. Quelle est son aire ?",
                 length * width, 2 * (length + width), length * (width + 1), unit="m²")
        price, count = 115 + 10 * x, 2 + y
        yield _q(f"Quel est le prix de {count} cahiers à {_decimal(price, 2)} € l’unité ?",
                 count * price, (count - 1) * price, count * price + 10, unit="€", digits=2)
        base = (12 + x) * 100
        value = base + 6 + 9 * y
        nearest = base if value - base < 50 else base + 100
        yield _q(f"Quel est l’arrondi de {value} à la centaine la plus proche ?",
                 nearest, base, base + 100, base - 100, base + 200)
        rows, seats, empty = 7 + x, 12 + y, 2 + x % 5
        yield _q(f"Une salle compte {rows} rangées de {seats} places. Il reste {empty} places libres. Combien sont occupées ?",
                 rows * seats - empty, rows * seats, rows * seats + empty, rows * (seats - empty))
        first, jump = 313 + 4 * x, 12 + 3 * y
        yield _q(f"On soustrait toujours le même nombre. Quel terme suit {first}, {first - jump}, {first - 2 * jump} ?",
                 first - 3 * jump, first - 4 * jump, first - 3 * jump + 10)
        km, metres = 2 + x, 47 + 83 * y
        yield _q(f"Exprime {km} km et {metres} m en mètres.", 1000 * km + metres, 100 * km + metres, 1000 * km, unit="m")
        yield _q(f"Le périmètre d’un rectangle est de {2 * (length + width)} cm. Sa largeur vaut {width} cm. Quelle est sa longueur ?",
                 length, 2 * length, length + width, length - 1, unit="cm")
    elif grade == "CM2":
        yield _q(f"Une cour de {length} m sur {width} m contient un potager de 12 m². Quelle surface reste-t-il hors du potager ?",
                 length * width - 12, length * width, length * width + 12, unit="m²")
        cost, count = 135 + 15 * x, 2 + y
        yield _q(f"Avec 50 €, on achète {count} livres à {_decimal(cost, 2)} € chacun. Quelle somme reste-t-il ?",
                 5000 - cost * count, cost * count, 5000 - cost, 5000 - cost * (count - 1), digits=2, unit="€")
        whole, fraction = 4 + x, 1 + y
        yield _q(f"Quel nombre obtient-on en ajoutant {fraction} centièmes à {whole} unités ?",
                 100 * whole + fraction, 100 * whole + 10 * fraction, 100 * whole + fraction + 10, digits=2)
        a, b, c = 32 + x, 3 + y, 4 + x % 5
        yield _q(f"Calcule {a} + {b} × {c}.", a + b * c, (a + b) * c, a + b + c, a + b * (c - 1))
        p, q, d = 2 + x, 1 + y, 5 + y
        yield _q(f"Calcule {p}/{d} + {q}/{d}.", Fraction(p + q, d),
                 Fraction(p + q, 2 * d), Fraction(p, d), Fraction(p + q + 1, d), step=Fraction(1, d))
        kg, grams = 2 + x, 35 + 91 * y
        yield _q(f"Écris {kg * 1000 + grams} g en kilogrammes.", kg * 1000 + grams, kg * 1000 + grams * 10,
                 kg * 1000 + grams + 100, digits=3, unit="kg")
        flour, people = 35 + 5 * x, 5 + y
        yield _q(f"Il faut {4 * flour} g de farine pour 4 personnes. Quelle masse faut-il pour {people} personnes avec la même recette ?",
                 flour * people, flour * (people - 1), flour * (people + 1), 4 * flour + people, unit="g")
    else:
        yield _q(f"Un triangle a une base de {length} cm et une hauteur associée de {2 * width} cm. Quelle est son aire ?",
                 length * width, 2 * length * width, length + 2 * width, unit="cm²")
        price, discount = 20 * (2 + x), 5 * (1 + y)
        saving = price * discount // 100
        yield _q(f"Un vélo à {price} € est soldé à −{discount} %. Quel est le prix après remise ?",
                 price - saving, saving, price + saving, price - discount, unit="€")
        distance, scale = 2 + x, 3 + y
        yield _q(f"Sur une carte, 1 cm représente {scale} km. Quelle distance réelle sépare deux points distants de {distance} cm sur la carte ?",
                 scale * distance, scale + distance, scale * (distance + 1), unit="km")
        a, b, c = 18 + x, 3 + y, 4 + x % 7
        yield _q(f"Calcule ({a} − {b}) × {c}.", (a - b) * c, a - b * c, a * c - b, (a + b) * c)
        p, d, k = 1 + x, 23 + y, 2 + y
        yield _q(f"Quel numérateur faut-il donner à une fraction de dénominateur {d * k} pour qu’elle soit égale à {p}/{d} ?",
                 p * k, p + k, p * (k + 1), d * k)
        height = 2 + x % 6
        yield _q(f"Un pavé droit mesure {length} cm sur {width} cm sur {height} cm. Quel est son volume ?",
                 length * width * height, length * width, length * width * (height + 1), unit="cm³")
        a, b = 31 + x, 54 + 4 * y
        yield _q(f"Deux angles d’un triangle mesurent {a}° et {b}°. Quelle est la mesure du troisième angle ?",
                 180 - a - b, a + b, 180 - b, 180 - a, unit="°")


def _secondary(grade, n):
    x, y = n % 20, n // 20
    a, b = 14 + x, 3 + y
    if grade == "5e":
        yield _q(f"Calcule (−{a}) + {b}.", -a + b, a + b, a - b, -a - b, signed=True)
        yield _q(f"Un sous-marin est à l’altitude −{a} m et descend de {b} m. Quelle est sa nouvelle altitude ?",
                 -a - b, -a + b, a - b, a + b, unit="m", signed=True)
        yield _q(f"Calcule {a} × 4 − {3 * b} ÷ 3.", a * 4 - b, a * 4 - 3 * b, a * 4 + b)
        d = 4 + y
        yield _q(f"Calcule {a}/{d} + {b}/{2 * d}.", Fraction(2 * a + b, 2 * d),
                 Fraction(a + b, 2 * d), Fraction(a + b, 3 * d), Fraction(a + 2 * b, 2 * d), step=Fraction(1, 2 * d))
    else:
        yield _q(f"Calcule (−{a}) − (−{b}).", -a + b, -a - b, a + b, a - b, signed=True)
        yield _q(f"Calcule (−{a}) × (−{b}).", a * b, -a * b, -a - b, a * (b - 1), signed=True)
        yield _q(f"Calcule {a} − 3 × (−{b}).", a + 3 * b, a - 3 * b, -(a - 3) * b, a + b, signed=True)
        d, k = b + 1, b + 3
        yield _q(f"Calcule {a}/{d} × {b}/{k}.", Fraction(a * b, d * k),
                 Fraction(a * k, d * b), Fraction(a + b, d + k), Fraction(a * b, d + k), step=Fraction(1, d * k))

    price, rate = 20 * (4 + x), 5 * (1 + y)
    delta = price * rate // 100
    if grade == "5e":
        yield _q(f"Une tablette coûte {price} €. La boutique réduit son prix de {rate} %. Quel est le montant de la réduction ?",
                 delta, price - delta, delta + price // 20, delta - price // 20, unit="€")
        yield _q(f"On mélange {a} cL de sirop avec {a * b} cL d’eau. Combien de centilitres d’eau faut-il pour 25 cL de sirop au même dosage ?",
                 25 * b, 25 * (b + 1), 25 * (b - 1), 25 + b, unit="cL")
        first, second = 22 + x, 45 + 5 * y
        yield _q(f"Deux angles intérieurs d’un triangle valent {first}° et {second}°. Quel est l’angle extérieur adjacent au troisième angle ?",
                 first + second, 180 - first - second, 180 - second, 180 - first, unit="°")
        yield _q(f"Pour x = {b}, quelle est la valeur de 3x + {a} ?", 3 * b + a, 3 * (a + b), 3 + a + b, a * b + 3)
        yield _q(f"Quelle est la moyenne des trois distances {a - b} km, {a + 2} km et {a + b + 1} km ?",
                 a + 1, a + 2, a, a + 3, unit="km")
        yield _q(f"La base triangulaire d’un prisme droit a une aire de {2 * a} cm². Le prisme a une hauteur de {b} cm. Quel est son volume ?",
                 2 * a * b, 2 * a * (b + 1), 2 * a + b, a * b, unit="cm³")
        yield _q(f"Un sac contient {a} billes bleues et {b} rouges, indiscernables au toucher. Quelle est la probabilité de tirer une rouge au hasard ?",
                 Fraction(b, a + b), Fraction(a, a + b), Fraction(b, a), Fraction(b + 1, a + b), step=Fraction(1, a + b))
        yield _q(f"Sur une droite graduée, A a pour abscisse −{a} et B a pour abscisse {b}. Quelle est la distance AB en unités ?",
                 a + b, a - b, a, b)
        yield _q(f"On distribue {a * b + b - 1} cartes entre {b} joueurs. Tous en reçoivent autant. Combien chaque joueur peut-il recevoir au maximum ?",
                 a, a + 1, a - 1, b - 1)
    else:
        yield _q(f"Une cotisation annuelle de {price} € augmente de {rate} %. Quel sera son nouveau montant ?",
                 price + delta, price - delta, price + rate, delta, unit="€")
        scale = b * 1000
        yield _q(f"Sur un plan à l’échelle 1/{scale}, un trajet mesure {a} cm. Quelle est sa longueur réelle en mètres ?",
                 a * b * 10, a * b, a * b * 100, a * b * 10 + b * 10, unit="m")
        u, v, w = ((3, 4, 5), (5, 12, 13), (8, 15, 17), (7, 24, 25), (20, 21, 29),
                   (12, 35, 37), (9, 40, 41), (28, 45, 53), (11, 60, 61), (16, 63, 65))[y]
        k = 2 + x
        yield _q(f"Les côtés de l’angle droit d’un triangle rectangle mesurent {k * u} cm et {k * v} cm. Combien mesure l’hypoténuse ?",
                 k * w, k * (u + v), k * w + 1, k * w - 1, unit="cm")
        solution = x - 9
        yield _q(f"Résous l’équation {b}x + {a} = {b * solution + a}. Quelle est la valeur de x ?",
                 solution, -solution, b * solution, solution - 1, signed=True)
        yield _q(f"Quelle est la médiane de la série {a + 2 * b} ; {a - 2} ; {a + b} ; {a} ; {a - b} ?",
                 a, a + b, a - 2, a + 2 * b)
        yield _q(f"Une pyramide a une base d’aire {3 * a} cm² et une hauteur de {b} cm. Quel est son volume ?",
                 a * b, 3 * a * b, 3 * a + b, a * (b + 1), unit="cm³")
        yield _q(f"Une urne contient {a} jetons verts et {b} jaunes. On retire un jeton vert. Quelle est la probabilité de tirer maintenant un jaune au hasard ?",
                 Fraction(b, a + b - 1), Fraction(b, a + b), Fraction(b - 1, a + b - 1), Fraction(a - 1, a + b - 1))
        yield _q(f"On déplace le point A(−{a} ; {b}) de {b + 4} unités vers la droite. Quelle est sa nouvelle abscisse ?",
                 -a + b + 4, -a - b - 4, b + 4, a + b + 4, signed=True)
        yield _q(f"Écris {a * 10 ** (b - 1)} en notation scientifique. Quel exposant de 10 faut-il utiliser ?",
                 b, b - 1, b + 1, b - 2)


def exercises(grade: str, *, guided=False):
    """Yield 13 × 200 unique questions in a stable, interleaved order."""
    if grade not in ("CM2", "6e", "CE2", "CM1", "5e", "4e"):
        raise ValueError(f"Niveau inconnu : {grade}")
    families = _secondary if grade in ("5e", "4e") else _elementary
    from lessons.maths_help import HELP
    for i in range(200):
        batch = list(families(grade, (73 * i + 19) % 200))
        if guided:
            assert len(batch) == len(HELP[grade])
            batch = [(*q, *help_pair) for q, help_pair in zip(batch, HELP[grade])]
        pivot = i % len(batch)
        yield from batch[pivot:] + batch[:pivot]
