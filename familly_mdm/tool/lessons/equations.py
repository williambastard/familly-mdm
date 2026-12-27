"""Équations à solution entière. Chaque niveau parcourt 52 × 25 couples."""

LEVELS = ("CE2", "CM1", "CM2", "6e", "5e", "4e")


def _number(value):
    return str(value).replace("-", "−")


def exercises(grade):
    level = LEVELS.index(grade)
    for i in range(52):
        for j in range(25):
            # Keep one-step problems at every level, including X + 3 = 4.
            x = i + (1, 21, 41, 61, -52, -104)[level]
            b = j + (1, 26, 51, 76, 1, 26)[level]
            yield (f"Trouve X dans X + {b} = {_number(x + b)}.", str(x),
                   f"Enlève {b} des deux côtés. Calcule {_number(x + b)} − {b}.",
                   "Pense à une balance. Si tu retires le même poids des deux côtés, elle reste en équilibre.")
            if level < 2:
                yield (f"Trouve X dans X − {b} = {x}.", str(x + b),
                       f"Le nombre de départ a perdu {b}. Ajoute {b} à {x} pour le retrouver.",
                       "Pour remonter une soustraction, fais le trajet en sens inverse avec une addition.")
            elif level == 2:
                a = 2 + i % 9
                solution = 1 + j + 25 * (i // 9)
                yield (f"Trouve X dans {a} × X = {a * solution}.", str(solution),
                       f"Partage {a * solution} en {a} parts égales. Combien y a-t-il dans une part ?",
                       "Multiplier rassemble les parts, diviser les sépare. Vérifie en multipliant ta réponse.")
            elif level == 3:
                a = 2 + j
                yield (f"Trouve X dans X ÷ {a} = {i + 1}.", str(a * (i + 1)),
                       f"Il y a {a} groupes de {i + 1}. Retrouve le total avant le partage.",
                       "La division partage, la multiplication rassemble. Recompose le tout.")
            elif level == 4:
                a, solution = 2 + i % 13, i // 13 * 10 + j - 20
                yield (f"Trouve X dans {a} × X + {b} = {_number(a * solution + b)}.", str(solution),
                       f"Soustrais {b} des deux côtés, puis divise chaque côté par {a}.",
                       "Comme pour défaire des nœuds, commence par la dernière opération.")
            else:
                a, c, solution = 3 + i % 13, 1 + i % 2, i // 13 * 10 + j - 17
                d = (a - c) * solution + b
                sign = "+" if d >= 0 else "−"
                right = "X" if c == 1 else f"{c} × X"
                yield (f"Trouve X dans {a} × X + {b} = {right} {sign} {abs(d)}.", str(solution),
                       f"Retire {right} puis {b} des deux côtés. Divise ensuite par {a - c}.",
                       "Groupe les X d’un côté et les nombres de l’autre. Vérifie en remplaçant les deux X.")
