"""Questions de sciences physiques, sans valeurs aléatoires ni calcul approché implicite."""


def _d(value, places=1):
    if not places:
        return str(value)
    whole, part = divmod(abs(value), 10 ** places)
    text = f"{whole},{part:0{places}d}".rstrip("0").rstrip(",")
    return ("−" if value < 0 else "") + text


def _time(minutes):
    return f"{minutes // 60} h {minutes % 60:02d}"


def _q(question, value, unit, *errors, step=1, places=0, signed=False):
    """Integer ticks, even when displaying decimal measurements."""
    wrong = []
    for candidate in (*errors, value + step, value - step, value + 2 * step, value - 2 * step, value + 3 * step):
        if candidate == value or (candidate <= 0 and not signed):
            continue
        choice = f"{_d(candidate, places)} {unit}"
        if choice not in wrong:
            wrong.append(choice)
        if len(wrong) == 3:
            return question, f"{_d(value, places)} {unit}", wrong
    raise ValueError(f"Choix insuffisants pour {question}")


def _ce2(x, y):
    initial, rise = 5 + x, 2 + y
    yield _q(f"À l’ombre, le thermomètre passe de {initial} °C à {initial + rise} °C. De combien la température augmente-t-elle ?",
             rise, "°C", initial, initial + rise)
    start, poured = 140 + 10 * x, 30 + 10 * y
    yield _q(f"Un verre doseur contient {start} mL d’eau. On en verse {poured} mL dans un bol. Quel volume reste dans le verre ?",
             start - poured, "mL", start + poured, poured, step=10)
    bowl, fruit = 100 + 5 * x, 60 + 20 * y
    yield _q(f"Un bol vide pèse {bowl} g. Avec une pomme, il pèse {bowl + fruit} g. Quelle est la masse de la pomme ?",
             fruit, "g", bowl + fruit, bowl, step=10)
    left, size = 1 + y, 2 + x
    yield _q(f"Sur une règle, les deux bouts d’un bâton sont aux traits {left} cm et {left + size} cm. Quelle est sa longueur ?",
             size, "cm", left + size, 2 * left + size)
    a, b = 24 + 2 * x, 6 + y
    yield _q(f"Une voiture miniature roule tout droit sur {a} cm, puis encore sur {b} cm. Quelle distance a-t-elle parcourue ?",
             a + b, "cm", a - b, a)
    before, change = 32 + x, 3 + y
    yield _q(f"L’ombre d’un piquet mesurait {before} cm ce matin. Elle a raccourci de {change} cm. Combien mesure-t-elle maintenant ?",
             before - change, "cm", before + change, before)
    mark, ticks = 1 + x, 2 + y
    yield _q(f"Sur un thermomètre, chaque graduation vaut 1 °C. Le liquide est {ticks} graduations au-dessus de {mark} °C. Quelle température lit-on ?",
             mark + ticks, "°C", ticks, mark)
    rest, extension = 8 + x, 2 + y
    yield _q(f"Un ressort mesure {rest} cm au repos et {rest + extension} cm avec une charge. De combien s’est-il allongé ?",
             extension, "cm", rest + extension, rest)
    first, elapsed = 9 * 60 + x, 8 + 3 * y
    yield _q(f"On sort un glaçon à {_time(first)}. Il finit de fondre à {_time(first + elapsed)}. Combien de minutes a duré la fonte ?",
             elapsed, "min", elapsed + 5, elapsed - 5)
    dose, count = 10 + x, 2 + y
    yield _q(f"On verse {count} mesures de {dose} mL d’eau dans un récipient vide. Quel volume contient-il alors ?",
             count * dose, "mL", dose + count, (count - 1) * dose)
    mass, count = 4 + x, 2 + y
    yield _q(f"Sur une balance, {count} billes identiques pèsent ensemble {mass * count} g. Quelle est la masse d’une bille ?",
             mass, "g", count, mass + 2)
    sunrise, gain = 8 * 60 + 15 + x, 2 + y
    yield _q(f"Le Soleil se levait à {_time(sunrise)}. Il se lève maintenant à {_time(sunrise - gain)}. De combien de minutes se lève-t-il plus tôt ?",
             gain, "min", gain + 5, gain + 2)
    total, attracted = 13 + x, 2 + y
    yield _q(f"On teste {total} objets avec un aimant. Il en attire {attracted}. Combien d’objets ne sont pas attirés ?",
             total - attracted, "objets", total + attracted, attracted)


def _cm1(x, y):
    start, drop = 16 + x, 2 + y
    yield _q(f"Une eau à {start} °C refroidit de {drop} °C. Quelle température indique ensuite le thermomètre ?",
             start - drop, "°C", start + drop, start)
    before, loss = 175 + 15 * x, 10 + 5 * y
    yield _q(f"Un bac passe de {before} mL à {before - loss} mL d’eau. Seule l’évaporation explique la baisse. Quel volume d’eau liquide a disparu ?",
             loss, "mL", before - loss, step=5)
    vessel, water = 45 + 5 * x, 90 + 15 * y
    yield _q(f"Une bouteille contenant {water} g d’eau pèse {vessel + water} g en tout. Combien pèse la bouteille vide ?",
             vessel, "g", vessel + 2 * water, water, step=5)
    cm, mm = 8 + x, y
    yield _q(f"Une tige métallique mesure {cm} cm et {mm} mm. Quelle est sa longueur en millimètres ?",
             10 * cm + mm, "mm", cm + mm, 100 * cm + mm, 10 * cm + mm + 10)
    a, b = 80 + 10 * x, 5 + 5 * y
    yield _q(f"Une pierre équilibre deux masses de {a} g et {b} g sur une balance à plateaux. Quelle est la masse de la pierre ?",
             a + b, "g", a - b, a, step=5)
    morning, noon = 85 + 3 * x, 21 + 4 * y
    yield _q(f"L’ombre d’un poteau mesure {morning} cm le matin et {noon} cm à midi. De combien est-elle plus courte à midi ?",
             morning - noon, "cm", morning + noon, noon)
    start, volume = 60 + 5 * x, 5 + 2 * y
    yield _q(f"Une éprouvette indique {start} mL d’eau. Une bille entièrement plongée fait monter le niveau de {volume} mL. Quelle valeur lit-on ?",
             start + volume, "mL", start - volume, volume)
    mark, count = 50 + 10 * x, 2 + y
    yield _q(f"Dans un verre gradué, l’eau dépasse le trait {mark} mL de {count} intervalles de 5 mL. Quel volume lit-on ?",
             mark + count * 5, "mL", mark + count, mark + 5 * (count - 1), mark + count * 10)
    start, delay = 13 * 60 + 26 + x, 37 + 4 * y
    yield _q(f"Une expérience de refroidissement commence à {_time(start)} et finit à {_time(start + delay)}. Quelle est sa durée en minutes ?",
             delay, "min", delay + 40, delay - 10)
    litres, cl = 1 + x, 3 + 9 * y
    yield _q(f"Un bidon contient {litres} L et {cl} cL d’eau. Quel volume cela représente-t-il en centilitres ?",
             100 * litres + cl, "cL", 10 * litres + cl, 100 * litres + 10 * cl, step=10)
    distance, laps = 30 + 2 * x, 2 + y
    yield _q(f"Un petit robot parcourt {distance} cm à chaque tour de roue. Quelle distance parcourt-il en {laps} tours sans glisser ?",
             distance * laps, "cm", distance + laps, distance * (laps - 1), distance * (laps + 1))
    day1, day2 = 9 * 60 + 4 * x, 11 * 60 + 3 * y
    yield _q(f"La durée du jour passe de {_time(day1)} à {_time(day2)}. De combien de minutes a-t-elle augmenté ?",
             day2 - day1, "min", day2 - day1 + 40, day2 - day1 - 40, step=5)
    sugar, water = 5 + x, 100 + 20 * y
    yield _q(f"On dissout {sugar} g de sucre dans {water} g d’eau, sans perte. Quelle est la masse du mélange ?",
             water + sugar, "g", water, water - sugar, sugar)


def _cm2(x, y):
    day, night = 7 + x, 1 + y
    yield _q(f"Sur une montagne, il fait −{night} °C à l’aube et {day} °C à midi. De combien la température a-t-elle augmenté ?",
             day + night, "°C", abs(day - night), day)
    total, tare = 450 + 25 * x, 60 + 10 * y
    yield _q(f"Un récipient de {tare} g est posé sur une balance non tarée. Avec le sable, elle indique {_d(total, 3)} kg. Quelle est la masse du sable ?",
             total - tare, "g", total + tare, total, step=10)
    initial, volume = 75 + 5 * x, 12 + 3 * y
    yield _q(f"Le niveau d’eau d’une éprouvette passe de {initial} mL à {initial + volume} mL quand on immerge une pierre. Quel volume occupe la pierre ?",
             volume, "mL", 2 * initial + volume, initial + volume, step=5)
    amount, portion = 25 + 5 * x, 2 + y
    yield _q(f"On veut répartir {amount * portion} mL de liquide à parts égales dans {portion} éprouvettes. Quel volume verser dans chacune ?",
             amount, "mL", amount + 5, amount - 5, amount * 2)
    distance, minutes = 12 + x, 3 + y
    yield _q(f"Un escargot avance régulièrement de {distance} mm chaque minute. Quelle distance parcourt-il en {minutes} minutes ?",
             distance * minutes, "mm", distance + minutes, distance * (minutes + 1), distance * (minutes - 1))
    duration, speed = 3 + x, 5 + y
    yield _q(f"Un cycliste parcourt {speed} km chaque heure. Quelle distance parcourt-il en {duration * 6} min à ce rythme ?",
             speed * duration, "km", speed * 10, speed * (duration + 1), speed * (duration - 1), places=1)
    sand, gravel = 25 + 3 * x, 30 + 5 * y
    yield _q(f"Un mélange de sable et de gravier pèse {sand + gravel} g. Le tamis retient les {gravel} g de gravier. Quelle masse de sable passe à travers ?",
             sand, "g", sand + gravel, gravel, step=5)
    level, rate, hours = 12 + x, 1 + y, 2 + x % 5
    yield _q(f"Un pluviomètre contient déjà {level} mm de pluie. Il atteint {level + rate * hours} mm après {hours} h. Quelle est la hauteur moyenne tombée par heure ?",
             rate, "mm/h", rate * hours, rate + 1, rate + 2)
    before, change = 81 + 3 * x, 3 + 2 * y
    yield _q(f"À l’approche d’une lampe, l’ombre d’un disque passe de {before} cm à {before + change} cm de diamètre. De combien son diamètre a-t-il grandi ?",
             change, "cm", before, before + change)
    full, left = 2 + x, 10 + 8 * y
    yield _q(f"Un réservoir de {full} L contient déjà {left} cL d’eau. Combien de centilitres manque-t-il pour le remplir ?",
             100 * full - left, "cL", 100 * full + left, 100 * full, step=10)
    start, end = 6 * 60 + 15 + x, 20 * 60 + 4 * y
    yield _q(f"Le Soleil se lève à {_time(start)} et se couche à {_time(end)}. Combien de minutes dure le jour ?",
             end - start, "min", end - start + 40, end - start - 60, step=10)
    mass, melted = 150 + 5 * x, 20 + 10 * y
    yield _q(f"Un bloc de glace de {mass} g fond en partie dans un récipient fermé. On mesure {melted} g d’eau liquide. Quelle masse de glace reste-t-il ?",
             mass - melted, "g", mass, mass + melted, step=10)
    energy, days = 12 + 2 * x, 2 + y
    yield _q(f"Une installation solaire produit {energy} kWh par jour pendant {days} jours. Combien d’énergie a-t-elle produite en tout ?",
             energy * days, "kWh", energy + days, energy * (days - 1), energy * (days + 1))


def _sixth(x, y):
    start, rate = 11 + x, 2 + y
    yield _q(f"De l’eau à {start} °C gagne 3 °C par minute pendant {rate} min. Quelle température atteint-elle ?",
             start + 3 * rate, "°C", start + rate, 3 * rate, start + 3 * (rate - 1))
    empty, volume = 85 + 5 * x, 125 + 50 * y
    yield _q(f"Une gourde vide pèse {empty} g. On ajoute {volume} mL d’eau. En prenant 1 mL d’eau pour 1 g, quelle masse totale obtient-on ?",
             empty + volume, "g", volume, volume - empty, step=10)
    volume, end = 8 + x, 32 + 3 * y
    yield _q(f"On immerge un solide de {volume} cm³ dans une éprouvette. Le niveau atteint {end + volume} mL. Quel était le volume d’eau initial ? 1 cm³ vaut 1 mL.",
             end, "mL", end + volume, end + 2 * volume, volume)
    mass, bags = 17 + x, 3 + y
    yield _q(f"Un lot de {bags} échantillons de même masse est pesé avec sa boîte de 35 g. On lit {mass * bags + 35} g. Quelle est la masse d’un échantillon ?",
             mass, "g", mass + 35, mass * bags)
    speed, duration = 3 + x, 4 + y
    yield _q(f"Un robot parcourt {speed * duration} cm en {duration} s. Quelle est sa vitesse moyenne en centimètres par seconde ?",
             speed, "cm/s", speed * duration, speed + duration)
    minutes, speed = 3 + x, 4 + y
    yield _q(f"Un coureur avance à {speed} km/h. Quelle distance en mètres parcourt-il en {minutes * 3} min à vitesse constante ?",
             minutes * speed * 50, "m", minutes * speed * 100, minutes * speed * 25, step=50)
    drops, interval, count = 3 + x, 2 + y, 3 + (x + y) % 7
    yield _q(f"Une fuite laisse échapper {drops} mL toutes les {interval} min. Quel volume s’est écoulé après {interval * count} min à débit constant ?",
             count * drops, "mL", (count - 1) * drops, drops * interval, (count + 1) * drops)
    solution, powder = 205 + 5 * x, 3 + 2 * y
    yield _q(f"Une solution d’eau et de sel pèse {solution} g. Après évaporation complète de l’eau, il reste {powder} g de sel sec. Quelle était la masse de l’eau ?",
             solution - powder, "g", solution + powder, solution, powder)
    cycles, duration = 15 + x, 2 + y
    yield _q(f"Une roue effectue {cycles} tours par minute à vitesse constante. Combien de tours effectue-t-elle en {duration} min ?",
             cycles * duration, "tours", cycles + duration, cycles * (duration - 1), cycles * (duration + 1))
    mark, gap = 100 + 10 * x, 2 + y
    yield _q(f"Entre les traits {mark} mL et {mark + 5 * gap} mL d’une éprouvette, il y a 5 intervalles égaux. Quel volume représente un intervalle ?",
             gap, "mL", gap * 5, gap * 2)
    period, count = 14 + x, 2 + y
    yield _q(f"Une lune met {period} jours pour faire un tour de sa planète. Combien de jours lui faut-il pour {count} tours complets ?",
             period * count, "jours", period + count, period * (count - 1), period * (count + 1))
    current, limit = 5 + x, 3 + y
    yield _q(f"Un appareil consomme {current} Wh chaque heure. Une batterie peut lui fournir {current * limit} Wh. Après combien d’heures sera-t-elle vide à ce rythme ?",
             limit, "h", current, limit + 2)
    watts, bulbs = 22 + x, 3 + y
    yield _q(f"On remplace {bulbs} lampes de {watts} W par autant de lampes de 6 W. De combien diminue la puissance totale ?",
             (watts - 6) * bulbs, "W", watts * bulbs, 6 * bulbs, watts - 6)


def _fifth(x, y):
    initial, rate = 24 + x, 2 + y
    yield _q(f"Une sonde dans une chambre froide affiche {initial} °C, puis une baisse de 4 °C par minute pendant {rate} min. Quelle température finale obtient-on ?",
             initial - 4 * rate, "°C", initial + 4 * rate, 4 * rate - initial, initial - rate, signed=True)
    grams_per_cl, volume = 7 + x, 2 + y
    yield _q(f"Un liquide a une masse de {grams_per_cl * volume} g pour {volume} cL. Quelle est la masse de 15 cL du même liquide ?",
             grams_per_cl * 15, "g", grams_per_cl, grams_per_cl * volume, step=10)
    ground, height = 14 + x, 2 + y
    yield _q(f"Un récipient à parois verticales a un fond de {ground} cm². L’eau monte de {height} cm après immersion d’une pierre. Quel volume occupe la pierre ?",
             ground * height, "cm³", ground + height, ground * (height + 1), ground * (height - 1))
    salt, water = 6 + x, 120 + 20 * y
    yield _q(f"On dissout {salt} g de sel dans {water} g d’eau. Puis on ajoute 30 g d’eau sans perte. Quelle masse de solution obtient-on ?",
             salt + water + 30, "g", water + salt, water + 30, water - salt + 30)
    speed, distance = 12 + x, 2 + y
    yield _q(f"Un train roule à {speed * 4} km/h. Quelle distance parcourt-il en {distance * 15} min à cette vitesse ?",
             speed * distance, "km", 4 * speed * distance, speed * (distance + 1), speed * (distance - 1))
    v, time = 3 + x, 3 + y
    yield _q(f"Un mobile parcourt {v * time} m en {time} s. Quelle est sa vitesse moyenne en km/h ? Multiplie les m/s par 3,6.",
             v * 36, "km/h", v * 10, v * 30, v * 40, places=1)
    first, second = 30 + 5 * x, 20 + 10 * y
    yield _q(f"Deux lampes en dérivation sont traversées par des courants de {first} mA et {second} mA. Quelle intensité totale fournit le générateur ?",
             first + second, "mA", abs(first - second), first, second, step=5)
    lamp, motor = 12 + x, 16 + 2 * y
    yield _q(f"Dans un circuit en série, le générateur fournit {_d(lamp + motor)} V. La lampe reçoit {_d(lamp)} V. Quelle tension reste aux bornes du moteur, seul autre récepteur ?",
             motor, "V", lamp + motor, motor + 2 * lamp, lamp, places=1)
    pressure, difference = 1003 + x, 2 + y
    yield _q(f"Un baromètre indique {pressure} hPa. La pression baisse de {difference} hPa puis remonte de 5 hPa. Quelle est la nouvelle pression ?",
             pressure - difference + 5, "hPa", pressure - difference, pressure + difference + 5, pressure - difference - 5)
    base, delay = 322 + x, 2 + y
    yield _q(f"Lors d’un orage, on entend le tonnerre {delay} s après l’éclair. En supposant le son à {base} m/s et la lumière instantanée, à quelle distance a frappé la foudre ?",
             base * delay, "m", base * (delay - 1), base * (delay + 1), step=10)
    amount, rate = 10 + x, 2 + y
    yield _q(f"Un robinet fournit {rate} L d’eau par minute. Combien de temps faut-il pour remplir un réservoir vide de {amount * rate} L ?",
             amount, "min", amount + rate, amount * rate)
    air, nitrogen = 5 + x, 2 + y
    yield _q(f"On prélève {nitrogen} échantillons de {air * 5} L d’air chacun. Si l’air contient 20 % de dioxygène en volume, quel volume total de dioxygène contiennent-ils ?",
             air * nitrogen, "L", 4 * air * nitrogen, air, air * (nitrogen + 1))
    initial, added = 43 + x, 3 + y
    yield _q(f"Un flacon fermé de {initial} g reçoit {added} g de gaz par une valve sans fuite. Quelle masse lira-t-on après le remplissage ?",
             initial + added, "g", initial, initial - added)


def _fourth(x, y):
    resistance, current = 15 + 5 * x, 2 + y
    yield _q(f"Un conducteur ohmique de {resistance} Ω est parcouru par un courant de {10 * current} mA. Quelle est la tension à ses bornes ?",
             resistance * current, "V", resistance * current * 10, resistance * current * 100, step=10, places=2)
    resistance, voltage = 22 + x, 2 + y
    yield _q(f"La tension aux bornes d’une résistance vaut {_d(voltage * resistance, 2)} V pour un courant de {voltage * 10} mA. Quelle est sa résistance ?",
             resistance, "Ω", resistance * 10, resistance + voltage)
    source, branch = 32 + x, 5 + 2 * y
    yield _q(f"Un courant de {source * 10} mA se divise entre deux branches. La première reçoit {_d(branch, 2)} A. Quelle est l’intensité dans l’autre branche ?",
             (source - branch) * 10, "mA", (source + branch) * 10, branch * 10, (source - branch) * 10 + 10)
    power, minutes = 15 + 5 * x, 2 + y
    yield _q(f"Un panneau débite une puissance constante de {power} W pendant {minutes * 12} min. Quelle énergie délivre-t-il en Wh ?",
             power * minutes // 5, "Wh", power * minutes, power * minutes * 12, power * (minutes + 1) // 5)
    mass, volume = 8 + x, 3 + y
    yield _q(f"Un solide homogène a une masse de {mass * volume} g et un volume de {volume * 10} cm³. Quelle est sa masse volumique en g/cm³ ?",
             mass, "g/cm³", mass * 10, mass + 2, mass - 2, places=1)
    amount, density = 15 + x, 7 + y
    yield _q(f"Un liquide de masse volumique {_d(density)} g/mL occupe {amount * 10} mL. Quelle est sa masse ?",
             density * amount, "g", density * amount * 10, amount * 10, density * (amount + 1))
    first, second = 10 + x, 2 + y
    yield _q(f"Deux réactifs sont entièrement consommés pour former {first + second} g de produits. Le premier pesait {first} g. Quelle masse du second a réagi ?",
             second, "g", first + second, first, step=2)
    first, second = 12 + x, 3 + y
    yield _q(f"Un véhicule roule {first} km puis {2 * second} km. Le trajet complet dure 30 min. Quelle est sa vitesse moyenne ?",
             2 * (first + 2 * second), "km/h", first + 2 * second, 2 * first + 2 * second, first + 4 * second)
    speed, duration = 10 + x, 3 + y
    yield _q(f"Un véhicule se déplace à {_d(speed * 36)} km/h pendant {duration} s. Quelle distance parcourt-il en mètres ?",
             speed * duration, "m", speed * (duration + 1), speed * (duration - 1), speed * duration * 36 // 10)
    sound, delay = 330 + x, 3 + y
    yield _q(f"Un écho revient après {_d(2 * delay)} s. Le son se propage à {sound} m/s. Quelle distance sépare l’observateur de la paroi ?",
             sound * delay, "m", 2 * sound * delay, sound * (delay + 1), sound * (delay - 1), places=1)
    period, count = 11 + x, 2 + y
    yield _q(f"Un capteur détecte {period * count * 10} oscillations régulières en {count} s. Quelle est la fréquence du signal ?",
             period * 10, "Hz", period * count * 10, period, step=10)
    speed, time = 190 + x, 3 + y
    yield _q(f"Un signal lumineux parcourt {speed * time} km dans une fibre optique en {_d(time, 3)} s. Quelle est sa vitesse moyenne ?",
             speed * 1000, "km/s", speed * 100, speed * 1000 + 5000, step=1000)
    consumed, stored = 33 + x, 9 + y
    yield _q(f"Un dispositif reçoit {consumed * 10} J et stocke {stored * 10} J. Le reste est dissipé sous forme thermique. Quelle énergie est dissipée ?",
             (consumed - stored) * 10, "J", (consumed + stored) * 10, stored * 10, consumed * 10, step=10)


def exercises(grade: str):
    """Each point of the 20 × 10 grid is used once per family."""
    families = {"CM2": _cm2, "6e": _sixth, "CE2": _ce2, "CM1": _cm1, "5e": _fifth, "4e": _fourth}
    if grade not in families:
        raise ValueError(f"Niveau inconnu : {grade}")
    for i in range(200):
        n = (83 * i + 37) % 200
        batch = list(families[grade](n % 20, n // 20))
        pivot = i % len(batch)
        yield from batch[pivot:] + batch[:pivot]
