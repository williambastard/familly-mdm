package org.familly.mdm

import kotlin.random.Random

data class Exercise(
    val subject: String,
    val question: String,
    val choices: List<String>,
    val correct: Int,
)

/** Rebuild the same question after a restart without storing its solution. */
object Exercises {
    private enum class Subject(val title: String) {
        MATHS("Mathématiques"), GEOGRAPHY("Géographie"), LIFE("SVT"),
        PHYSICS("Sciences physiques"), HISTORY("Histoire"), ENGLISH("Anglais"),
    }

    private data class Problem(val question: String, val answer: String, val alternatives: List<String>)

    fun generate(level: Int, seed: Long, index: Int): Exercise {
        require(level in 0..5 && index >= 0) { "Niveau ou numéro d’exercice invalide." }
        // Keep the subject order for the whole session, even across groups of six.
        val subjects = Subject.entries.shuffled(Random(seed))
        val subject = subjects[index % subjects.size]
        val round = index / subjects.size
        val random = Random(seed + index + 1)

        fun draw(cards: List<Pair<String, String>>): Problem {
            // Draw without replacement. Other answers in this theme are plausible distractors.
            val deck = cards.shuffled(Random(seed xor subject.ordinal.toLong()))
            val (prompt, answer) = deck[round % deck.size]
            if (subject == Subject.ENGLISH && random.nextBoolean()) {
                return Problem("Comment dit-on « $answer » en anglais ?", prompt, cards.map { it.first })
            }
            val question = if (subject == Subject.ENGLISH) "Que signifie « $prompt » ?" else prompt
            return Problem(question, answer, cards.map { it.second })
        }

        val problem = when (subject) {
            Subject.MATHS -> maths(level, random)
            Subject.GEOGRAPHY -> draw(geography[level])
            Subject.LIFE -> draw(life[level])
            Subject.PHYSICS -> if (level < 2) draw(matter[level]) else physics(level, random)
            Subject.HISTORY -> draw(history[level])
            Subject.ENGLISH -> draw(english[level])
        }
        val wrong = (problem.alternatives - problem.answer).shuffled(random).take(3)
        val choices = (wrong + problem.answer).shuffled(random)
        return Exercise(subject.title, problem.question, choices, choices.indexOf(problem.answer))
    }

    private fun number(question: String, answer: Int, unit: String = "", step: Int = 1): Problem {
        val values = (-4..4).map { answer + it * step }.filter { it >= 0 || answer < 0 }
        return Problem(question, "$answer$unit", values.map { "$it$unit" })
    }

    private fun maths(level: Int, random: Random): Problem {
        val a = random.nextInt(2, 10)
        val b = random.nextInt(11, 51)
        return when (level) {
            0 -> if (random.nextBoolean()) number("$b + $a = ?", b + a)
                else number("$b − $a = ?", b - a)
            1 -> if (random.nextBoolean()) number("$b × $a = ?", b * a, step = a)
                else number("${b * a} ÷ $a = ?", b)
            2 -> {
                val numerator = random.nextInt(1, a)
                number("Combien font $numerator/$a de ${a * b} ?", numerator * b, step = b)
            }
            3 -> {
                val percent = listOf(10, 20, 25, 50, 75).random(random)
                number("Combien font $percent % de ${20 * b} ?", percent * b / 5)
            }
            4 -> {
                val c = random.nextInt(2, 10)
                number("−$b + $a × $c = ?", a * c - b)
            }
            else -> {
                val x = random.nextInt(2, 25)
                number("Résous l’équation $a × x + $b = ${a * x + b}. Que vaut x ?", x)
            }
        }
    }

    private fun physics(level: Int, random: Random): Problem {
        val a = random.nextInt(2, 10)
        val b = random.nextInt(12, 51)
        return when (level) {
            2 -> when (random.nextInt(3)) {
                0 -> number("Combien de millilitres y a-t-il dans $a L ?", a * 1000, " mL", 1000)
                1 -> number("Combien de centimètres y a-t-il dans $b m ?", b * 100, " cm", 100)
                else -> number("Combien de grammes y a-t-il dans $a kg ?", a * 1000, " g", 1000)
            }
            3 -> number(
                "Un verre vide pèse $b g. Rempli de jus, il pèse ${b + a * 30} g. Quelle est la masse du jus ?",
                a * 30, " g", 10,
            )
            4 -> number(
                "Un train parcourt ${a * b * 3} km en $a h. Quelle est sa vitesse moyenne ?",
                b * 3, " km/h", 3,
            )
            else -> number(
                "Un courant de $a A traverse une résistance de $b Ω. Quelle est la tension à ses bornes ?",
                a * b, " V", a,
            )
        }
    }

    // Each list follows the parent's grade selector: CE2, CM1, CM2, 6e, 5e, 4e.
    private val geography = listOf(
        listOf(
            "Comment appelle-t-on une terre entièrement entourée d’eau ?" to "Une île",
            "Comment appelle-t-on un cours d’eau qui se jette dans la mer ?" to "Un fleuve",
            "Comment appelle-t-on une zone basse entre deux montagnes ?" to "Une vallée",
            "Comment appelle-t-on une grande étendue d’eau entourée de terres ?" to "Un lac",
            "Comment appelle-t-on la zone où la terre rencontre la mer ?" to "Le littoral",
        ),
        listOf(
            "Quel fleuve traverse Paris ?" to "La Seine",
            "Quel fleuve traverse Nantes ?" to "La Loire",
            "Quel fleuve traverse Bordeaux ?" to "La Garonne",
            "Quel fleuve se jette dans la Méditerranée en Camargue ?" to "Le Rhône",
            "Quel fleuve marque une partie de la frontière entre la France et l’Allemagne ?" to "Le Rhin",
        ),
        listOf(
            "Quelle est la capitale de l’Italie ?" to "Rome",
            "Quelle est la capitale de l’Espagne ?" to "Madrid",
            "Quelle est la capitale de l’Allemagne ?" to "Berlin",
            "Quelle est la capitale du Portugal ?" to "Lisbonne",
            "Quelle est la capitale de la Belgique ?" to "Bruxelles",
        ),
        listOf(
            "Quelle ligne imaginaire sépare les hémisphères Nord et Sud ?" to "L’équateur",
            "Quel méridien sert de référence pour la longitude 0° ?" to "Le méridien de Greenwich",
            "Quel tropique traverse le Sahara ?" to "Le tropique du Cancer",
            "Quel tropique traverse l’Australie ?" to "Le tropique du Capricorne",
            "Quel cercle polaire traverse la Norvège continentale ?" to "Le cercle polaire arctique",
        ),
        listOf(
            "Comment nomme-t-on le nombre moyen d’habitants par km² ?" to "La densité de population",
            "Comment appelle-t-on le départ des campagnes vers les villes ?" to "L’exode rural",
            "Quel terme désigne l’augmentation de la part de la population vivant en ville ?" to "L’urbanisation",
            "Quelle différence obtient-on en retirant les décès des naissances ?" to "Le solde naturel",
            "Quelle différence obtient-on en retirant les départs des arrivées sur un territoire ?" to "Le solde migratoire",
        ),
        listOf(
            "Quel canal relie l’océan Atlantique à l’océan Pacifique en Amérique centrale ?" to "Le canal de Panama",
            "Quel canal relie la Méditerranée à la mer Rouge ?" to "Le canal de Suez",
            "Quel détroit sépare l’Espagne du Maroc ?" to "Le détroit de Gibraltar",
            "Quel détroit sépare la Russie de l’Alaska ?" to "Le détroit de Béring",
            "Quel détroit sépare l’île de Sumatra de la péninsule Malaise ?" to "Le détroit de Malacca",
        ),
    )

    private val life = listOf(
        listOf(
            "Quelle partie de la plante absorbe l’eau du sol ?" to "Les racines",
            "Quelle partie du pommier contient les pépins ?" to "Le fruit",
            "Quelle partie colorée d’une fleur entoure souvent son cœur ?" to "Les pétales",
            "Quelle partie de la plante porte les feuilles et les fleurs ?" to "La tige",
            "Quelles parties plates et vertes du marronnier captent la lumière du soleil ?" to "Les feuilles",
        ),
        listOf(
            "Quel organe propulse le sang dans le corps ?" to "Le cœur",
            "Dans quels organes l’air apporte-t-il du dioxygène au sang ?" to "Les poumons",
            "Quel organe commande nos mouvements volontaires ?" to "Le cerveau",
            "Quels organes filtrent le sang pour produire l’urine ?" to "Les reins",
            "Quel organe brasse les aliments après leur passage dans l’œsophage ?" to "L’estomac",
        ),
        listOf(
            "Comment appelle-t-on le passage d’une graine à une jeune plante ?" to "La germination",
            "Comment appelle-t-on le transport du pollen jusqu’au pistil ?" to "La pollinisation",
            "Comment s’appelle la transformation d’une chenille en papillon ?" to "La métamorphose",
            "Comment s’appelle la sortie du poussin de sa coquille ?" to "L’éclosion",
            "Comment s’appelle le déplacement saisonnier des hirondelles ?" to "La migration",
        ),
        listOf(
            "Quel instrument permet de voir les cellules d’un oignon ?" to "Le microscope",
            "Quelle est l’unité de base du vivant ?" to "La cellule",
            "Quelle enveloppe entoure le cytoplasme d’une cellule animale ?" to "La membrane plasmique",
            "Quelle partie de la cellule végétale contient la majorité de son ADN ?" to "Le noyau",
            "Quel compartiment vert permet la photosynthèse dans une cellule de feuille ?" to "Le chloroplaste",
        ),
        listOf(
            "Quels vaisseaux conduisent le sang du cœur vers les organes ?" to "Les artères",
            "Quels vaisseaux ramènent le sang des organes vers le cœur ?" to "Les veines",
            "Dans quels minuscules vaisseaux se font les échanges avec les muscles ?" to "Les capillaires",
            "Dans quels petits sacs des poumons ont lieu les échanges gazeux ?" to "Les alvéoles",
            "Quelles cellules sanguines transportent l’essentiel du dioxygène ?" to "Les globules rouges",
        ),
        listOf(
            "Comment s’appelle le point en profondeur où commence la rupture lors d’un séisme ?" to "Le foyer",
            "Quel point à la surface se situe à la verticale du foyer sismique ?" to "L’épicentre",
            "Quelle fracture sépare deux blocs rocheux qui se sont déplacés l’un par rapport à l’autre ?" to "Une faille",
            "Quel relief sous-marin marque une zone de création de lithosphère océanique ?" to "Une dorsale",
            "Comment appelle-t-on la plongée d’une plaque sous une autre ?" to "La subduction",
        ),
    )

    private val matter = listOf(
        listOf(
            "Quel instrument mesure la température de l’air ?" to "Un thermomètre",
            "Quel instrument mesure la masse d’une pomme ?" to "Une balance",
            "Quel instrument mesure la durée d’une course ?" to "Un chronomètre",
            "Quel instrument mesure la longueur d’un crayon ?" to "Une règle graduée",
            "Quel objet permet de mesurer le volume d’eau d’une recette ?" to "Un verre doseur",
        ),
        listOf(
            "Un glaçon devient liquide. Quel est ce changement d’état ?" to "La fusion",
            "L’eau liquide devient de la glace. Quel est ce changement d’état ?" to "La solidification",
            "L’eau d’une flaque devient peu à peu de la vapeur. Que se passe-t-il ?" to "L’évaporation",
            "La vapeur d’eau forme des gouttes sur une vitre froide. Que se passe-t-il ?" to "La liquéfaction",
        ),
    )

    private val history = listOf(
        listOf(
            "À quelle période les humains ont-ils peint la grotte de Lascaux ?" to "La Préhistoire",
            "À quelle période les Romains ont-ils conquis la Gaule ?" to "L’Antiquité",
            "À quelle période Charlemagne a-t-il été couronné empereur ?" to "Le Moyen Âge",
            "À quelle période Louis XIV a-t-il régné ?" to "Les Temps modernes",
            "À quelle période les premiers avions ont-ils volé ?" to "L’époque contemporaine",
        ),
        listOf(
            "Quel roi des Francs a été baptisé à Reims par saint Remi ?" to "Clovis",
            "Quel souverain a été couronné empereur en l’an 800 ?" to "Charlemagne",
            "Quel roi a invité Léonard de Vinci à vivre en France ?" to "François Ier",
            "Quel roi a signé l’édit de Nantes en 1598 ?" to "Henri IV",
            "Quel roi surnommait-on le Roi-Soleil ?" to "Louis XIV",
        ),
        listOf(
            "En quelle année a eu lieu la prise de la Bastille ?" to "1789",
            "En quelle année a débuté la Première Guerre mondiale ?" to "1914",
            "En quelle année a été signé l’armistice du 11 novembre ?" to "1918",
            "En quelle année l’Allemagne nazie a-t-elle envahi la Pologne ?" to "1939",
            "En quelle année la Seconde Guerre mondiale a-t-elle pris fin ?" to "1945",
        ),
        listOf(
            "Dans quelle cité grecque les citoyens votaient-ils sur la Pnyx ?" to "Athènes",
            "Selon la légende, quelle ville Romulus a-t-il fondée ?" to "Rome",
            "Quelle cité d’Afrique du Nord fut la rivale de Rome pendant les guerres puniques ?" to "Carthage",
            "Dans quelle ville égyptienne se trouvait le célèbre phare de l’île de Pharos ?" to "Alexandrie",
            "Dans quel sanctuaire grec se tenaient les Jeux olympiques antiques ?" to "Olympie",
        ),
        listOf(
            "En quelle année l’Hégire marque-t-elle le début du calendrier musulman ?" to "622",
            "En quelle année le traité de Verdun a-t-il partagé l’Empire carolingien ?" to "843",
            "En quelle année Guillaume le Conquérant a-t-il remporté la bataille d’Hastings ?" to "1066",
            "En quelle année les Ottomans ont-ils pris Constantinople ?" to "1453",
            "En quelle année Christophe Colomb a-t-il atteint les Antilles pour la première fois ?" to "1492",
        ),
        listOf(
            "En quelle année la Déclaration des droits de l’homme et du citoyen a-t-elle été adoptée ?" to "1789",
            "En quelle année la Première République française a-t-elle été proclamée ?" to "1792",
            "En quelle année Napoléon Ier a-t-il été sacré empereur ?" to "1804",
            "En quelle année a eu lieu la bataille de Waterloo ?" to "1815",
            "En quelle année l’esclavage a-t-il été définitivement aboli dans les colonies françaises ?" to "1848",
        ),
    )

    private val english = listOf(
        listOf("cat" to "chat", "dog" to "chien", "bird" to "oiseau", "horse" to "cheval", "fish" to "poisson"),
        listOf("pencil" to "crayon", "book" to "livre", "school" to "école", "ruler" to "règle", "chair" to "chaise"),
        listOf(
            "It is raining" to "Il pleut", "It is snowing" to "Il neige",
            "It is windy" to "Il y a du vent", "It is sunny" to "Il y a du soleil", "It is cold" to "Il fait froid",
        ),
        listOf(
            "Where do you live?" to "Où habites-tu ?", "How old are you?" to "Quel âge as-tu ?",
            "What time is it?" to "Quelle heure est-il ?", "What is your name?" to "Comment t’appelles-tu ?",
            "When is your birthday?" to "Quand est ton anniversaire ?",
        ),
        listOf(
            "I went to school" to "Je suis allé à l’école", "I saw a film" to "J’ai vu un film",
            "I took the bus" to "J’ai pris le bus", "I bought some bread" to "J’ai acheté du pain",
            "I wrote a letter" to "J’ai écrit une lettre",
        ),
        listOf(
            "She has just left" to "Elle vient de partir", "She used to leave early" to "Elle partait tôt autrefois",
            "She is about to leave" to "Elle est sur le point de partir", "She might leave" to "Elle pourrait partir",
            "She has already left" to "Elle est déjà partie",
        ),
    )
}
