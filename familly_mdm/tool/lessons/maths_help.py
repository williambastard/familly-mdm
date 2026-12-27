"""Une méthode et un moyen de la retenir par famille, dans l’ordre de maths.py."""

ADD = ("Additionne en alignant les unités puis les dizaines. Reporte les retenues.",
       "Dix unités montent d’un rang et deviennent une dizaine.")
SUB = ("Enlève la quantité utilisée du total. Vérifie en ajoutant ce qui reste à ce qui est parti.",
       "Le tout moins une partie donne l’autre partie.")
PRODUCT = ("Multiplie le nombre de groupes par le contenu d’un groupe.",
           "Des paquets identiques ? Pense à une addition répétée.")
DIVIDE = ("Divise le total par le nombre de parts ou par la taille d’un groupe.",
          "Pour vérifier un partage, multiplie la taille d’une part par le nombre de parts.")
PART = ("Divise par le nombre du bas, puis multiplie par celui du haut.",
        "Le bas partage le gâteau, le haut compte les parts prises.")
TIME = ("Convertis les heures en minutes avant de calculer. Regroupe ensuite les minutes par 60.",
        "Un tour de la grande aiguille vaut 60 minutes, soit une heure.")
AREA = ("Multiplie la longueur par la largeur pour compter les carrés qui couvrent le rectangle.",
        "L’aire remplit la surface. Le petit ² rappelle les carrés.")
PERIMETER = ("Additionne deux longueurs et deux largeurs.",
             "Le périmètre, c’est le chemin de la fourmi qui suit le bord.")
MONEY = ("Calcule d’abord le coût total des achats, puis enlève-le à la somme de départ.",
         "Argent dépensé plus monnaie rendue égale argent donné.")
DECIMAL = ("Aligne les virgules. Complète avec des zéros à droite si nécessaire.",
           "La virgule est une colonne fixe, chaque chiffre reste dans son rang.")
RATIO = ("Trouve d’abord la quantité pour une unité, puis multiplie par le nombre demandé.",
         "Passe par un pour aller à plusieurs.")
PRIORITY = ("Effectue les produits et les divisions avant les additions et les soustractions.",
            "D’abord les parenthèses, puis × et ÷, enfin + et −. À égalité, va de gauche à droite.")
PERCENT = ("Multiplie la quantité de départ par le taux, puis divise par 100.",
           "Le signe % se lit « sur cent ». Ainsi 10 % représente un dixième.")
TRIANGLE = ("Utilise la somme des trois angles intérieurs pour trouver l’angle manquant.",
            "Les trois coins d’un triangle réunis forment un angle plat de 180°.")
CARDS = ("Divise par le nombre de joueurs. Garde la partie entière du quotient.",
         "Les cartes restantes ne font pas un tour complet.")
PROBABILITY = ("Compte les cas favorables et divise par le nombre de cas possibles au moment du tirage.",
               "Ce que je vise en haut, tout ce qui reste en bas.")
NEGATIVE = ("Pars du premier nombre sur une droite graduée. Ajouter un nombre positif déplace vers la droite.",
            "Comme sur un thermomètre, monter rapproche de zéro quand il gèle.")
SIGNS = ("Détermine le signe du produit avant de multiplier les distances à zéro.",
         "Deux signes identiques donnent un produit positif, deux signes différents un produit négatif.")
BOX = ("Multiplie l’aire de la base par la hauteur.",
       "Imagine des couches de petits cubes empilées jusqu’en haut.")
SCALE = ("Multiplie la mesure du dessin par la distance réelle représentée par un centimètre. Vérifie l’unité.",
         "Sur un plan au 1/n, un centimètre en représente n en réalité.")
FRACTIONS = ("Mets les fractions au même dénominateur, puis additionne les numérateurs.",
             "On additionne les parts de même taille. Deux quarts et un quart font trois quarts.")

HELP = {
    "CE2": [
        ADD, SUB, PRODUCT, DIVIDE,
        ("Partage ce nombre en deux parts égales.", "Le double de la moitié redonne le nombre de départ."),
        TIME, PERIMETER, MONEY,
        ("Soustrais le nombre connu du total à atteindre.", "Le complément comble l’écart entre le départ et l’arrivée."),
        ("Retire ceux qui descendent, puis ajoute ceux qui montent.", "Descendre fait moins, monter fait plus."),
        ("Cherche l’écart entre deux voisins et ajoute-le au dernier nombre.", "Même saut, même longueur à chaque pas."),
        ("Multiplie les mètres par cent, puis ajoute les centimètres.", "Centi comme cent. Il y a cent centimètres dans un mètre."),
        ("Double le nombre de pièces de deux euros avant d’ajouter les autres.", "Une pièce de deux euros vaut deux pièces d’un euro."),
    ],
    "CM1": [
        ADD, SUB, PRODUCT, DIVIDE, PART, TIME, AREA, PRODUCT,
        ("Regarde le chiffre des dizaines. À partir de 5, choisis la centaine supérieure.", "À mi-chemin, on monte à la centaine suivante."),
        ("Multiplie les rangées par les places par rangée, puis retire les places libres.", "Places libres et occupées forment ensemble la salle entière."),
        ("Soustrais le deuxième nombre du premier. Enlève cet écart au dernier.", "Même saut en arrière à chaque pas."),
        ("Multiplie les kilomètres par mille et ajoute les mètres.", "Kilo veut dire mille."),
        ("Divise le tour complet par deux, puis enlève la largeur.", "Le demi-tour d’un rectangle donne une longueur et une largeur."),
    ],
    "CM2": [
        DECIMAL, MONEY, PRODUCT,
        ("Divise par le nombre de places. Si une personne reste, prévois un car de plus.", "Même le dernier voyageur a besoin d’un siège."),
        PART, TIME,
        ("Calcule l’aire du rectangle, puis enlève celle du potager.", "La partie libre et le potager remplissent toute la cour."),
        MONEY, ("Écris les centièmes deux rangs après la virgule.", "Après la virgule viennent les dixièmes, puis les centièmes."),
        PRIORITY, FRACTIONS,
        ("Divise le nombre de grammes par mille.", "Un kilo contient mille grammes. La virgule recule de trois rangs."),
        RATIO,
    ],
    "6e": [
        DECIMAL, MONEY, AREA,
        ("Cherche le plus grand multiple du diviseur qui ne dépasse pas le total et soustrais-le.", "Le reste est toujours plus petit que le diviseur."),
        PERCENT, ("Convertis les deux horaires en minutes et retire la pause de la durée totale.", TIME[1]),
        ("Multiplie la base par la hauteur, puis divise par deux.", "Deux triangles identiques assemblés peuvent former un parallélogramme."),
        ("Calcule la remise en multipliant le prix par le taux sur cent. Retire-la du prix initial.", "Le prix soldé et la remise reconstituent le prix de départ."),
        SCALE, ("Calcule la différence entre parenthèses avant de multiplier.", PRIORITY[1]),
        ("Cherche par combien le dénominateur a été multiplié. Applique ce facteur au numérateur.", "Même opération en haut et en bas, même valeur."),
        BOX, TRIANGLE,
    ],
    "5e": [
        NEGATIVE, ("Soustrais la profondeur de la descente à l’altitude de départ.", "Sous la mer, descendre éloigne de zéro."),
        PRIORITY, FRACTIONS, PERCENT, RATIO,
        ("Trouve le troisième angle intérieur, puis son supplément à 180°.", "L’angle extérieur égale la somme des deux angles intérieurs éloignés."),
        ("Remplace x par sa valeur, puis multiplie avant d’ajouter.", "3x signifie trois fois x."),
        ("Additionne les distances et divise par leur nombre.", "La moyenne partage le total à parts égales."),
        BOX, PROBABILITY, ("Additionne les distances de A à zéro et de zéro à B.", "Une distance est toujours positive ou nulle."), CARDS,
    ],
    "4e": [
        ("Transforme la soustraction du nombre négatif en addition de son opposé.", "Retirer une dette fait gagner de l’argent."),
        SIGNS, ("Calcule le produit signé avant de soustraire. Soustraire un négatif revient à ajouter son opposé.", PRIORITY[1]),
        ("Multiplie les numérateurs entre eux et les dénominateurs entre eux.", "Pour un produit de fractions, avance en ligne droite, en haut puis en bas."),
        ("Calcule le pourcentage du prix, puis ajoute la hausse au prix de départ.", PERCENT[1]),
        SCALE, ("Additionne les carrés des deux côtés connus et prends la racine carrée de la somme.", "Pythagore place le plus grand carré sur l’hypoténuse."),
        ("Retire le terme ajouté des deux côtés, puis divise par le coefficient de x.", "Garde la balance en équilibre en faisant la même opération des deux côtés."),
        ("Range les valeurs par ordre croissant, puis prends celle du milieu.", "Médiane et milieu commencent par M."),
        ("Multiplie l’aire de la base par la hauteur et divise par trois.", "À base et hauteur égales, trois volumes de pyramide font un volume de prisme."),
        PROBABILITY, ("Ajoute le déplacement horizontal à la première coordonnée.", "L’abscisse se lit sur l’axe horizontal, la droite est positive."),
        ("Place la virgule après le premier chiffre et compte les rangs parcourus.", "Dans a × 10 puissance n, le nombre a est ici entre 1 inclus et 10 exclu."),
    ],
}
