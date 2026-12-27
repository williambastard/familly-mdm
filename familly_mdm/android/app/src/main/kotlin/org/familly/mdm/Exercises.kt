package org.familly.mdm

import java.text.Normalizer
import kotlin.random.Random

internal data class ExerciseHelp(val tip: String, val memory: String)

internal data class Exercise(
    val subject: String,
    val question: String,
    val choices: List<String>,
    val correct: Int,
    val help: ExerciseHelp,
    val writtenAnswer: String? = null,
    val numeric: Boolean = false,
    val story: String? = null,
) {
    val solution get() = writtenAnswer ?: choices[correct]

    fun checkWritten(text: String): Boolean {
        require(writtenAnswer != null && text.isNotBlank() && text.length <= 180)
        // Keep accents significant. Keyboards may emit decomposed accents or curly apostrophes.
        fun normalized(value: String) = Normalizer.normalize(value, Normalizer.Form.NFC)
            .trim().lowercase().replace('’', '\'').replace(Regex("[\\p{Z}\\s]+"), " ")
        if (numeric) return text.trim().replace('−', '-').toIntOrNull() == writtenAnswer.toInt()
        return normalized(text) == normalized(writtenAnswer)
    }
}

internal data class Problem(
    val question: String, val answer: String, val alternatives: List<String>,
    val help: ExerciseHelp? = null, val story: String? = null,
) {
    fun shuffled(subject: Subject, random: Random): Exercise {
        val hints = help ?: subject.defaultHelp()
        if (subject.written) {
            return Exercise(subject.title, question, emptyList(), -1, hints, answer, subject == Subject.EQUATIONS)
        }
        val wrong = (alternatives - answer).shuffled(random).take(3)
        val choices = (wrong + answer).shuffled(random)
        return Exercise(subject.title, question, choices, choices.indexOf(answer), hints, story = story)
    }
}

private fun Subject.defaultHelp() = when (this) {
    Subject.GEOGRAPHY -> ExerciseHelp("Repère le lieu et l’échelle de la question. Imagine la carte autour de ce lieu.",
        "Zoome comme sur une carte, du continent au pays puis à la ville.")
    Subject.LIFE -> ExerciseHelp("Repère ce que tu observes et cherche ce qui change entre les situations.",
        "Retiens trois étapes pour raisonner en sciences. Je vois, je sais, je conclus.")
    Subject.PHYSICS -> ExerciseHelp("Identifie la grandeur demandée et vérifie que les unités sont compatibles.",
        "Garde les unités avec les nombres comme des étiquettes sur des boîtes.")
    Subject.HISTORY -> ExerciseHelp("Place les événements dans l’ordre et repère les indices de date et de lieu.",
        "Imagine une frise. À gauche, ce qui précède. À droite, ce qui suit.")
    Subject.ENGLISH -> ExerciseHelp("Cherche les mots que tu connais puis relis la phrase entière pour vérifier le sens.",
        "Associe le mot à une image mentale puis répète-le dans une courte phrase.")
    Subject.MATHS -> ExerciseHelp("Repère l’opération et estime la taille du résultat avant de calculer.",
        "Vérifie avec l’opération inverse. Addition et soustraction vont ensemble, multiplication et division aussi.")
    else -> error("Aide manquante pour $key.")
}

/** Only these built-in operations are supported. The MDM supplies ranges, never executable expressions. */
internal enum class Calculation(val key: String, val subject: String) {
    ADD("add", "maths"), SUBTRACT("subtract", "maths"),
    MULTIPLY("multiply", "maths"), DIVIDE("divide", "maths"),
    FRACTION("fraction", "maths"), PERCENT("percent", "maths"),
    PRIORITY("priority", "maths"), EQUATION("equation", "maths"),
    CONVERSION("conversion", "physics"), MASS("mass", "physics"),
    SPEED("speed", "physics"), VOLTAGE("voltage", "physics"),
}

internal data class CalculationTemplate(
    val type: Calculation,
    val rangeA: IntRange,
    val rangeB: IntRange,
) {
    private fun number(question: String, answer: Int, unit: String = "", step: Int = 1): Problem {
        val values = (-4..4).map { answer + it * step }.filter { it >= 0 || answer < 0 }
        val guidance = when (type) {
            Calculation.ADD -> ExerciseHelp("Décompose le second nombre en dizaines et unités.",
                "Pour additionner 9, avance de 10 et recule de 1.")
            Calculation.SUBTRACT -> ExerciseHelp("Retire d’abord les dizaines, puis les unités.",
                "Remonte le chemin en ajoutant à ta réponse le nombre retiré.")
            Calculation.MULTIPLY -> ExerciseHelp("Décompose un facteur puis additionne les produits.",
                "Sept paquets, c’est cinq paquets plus deux paquets.")
            Calculation.DIVIDE -> ExerciseHelp("Cherche dans la table du diviseur le nombre à partager.",
                "La division remonte la table de multiplication à l’envers.")
            Calculation.FRACTION -> ExerciseHelp("Divise par le dénominateur puis multiplie par le numérateur.",
                "En bas, je partage. En haut, je prends.")
            Calculation.PERCENT -> ExerciseHelp("Multiplie par le taux et divise par cent.",
                "Pour cent veut dire sur cent. 50 % représente la moitié.")
            Calculation.PRIORITY -> ExerciseHelp("Calcule le produit avant de l’ajouter au nombre négatif.",
                "Les signes × et ÷ passent avant + et −.")
            Calculation.EQUATION -> ExerciseHelp("Soustrais le nombre ajouté puis divise par le facteur de x.",
                "Comme sur une balance, fais la même opération des deux côtés.")
            Calculation.CONVERSION -> ExerciseHelp("Repère le préfixe de l’unité et cherche son facteur.",
                "Kilo vaut mille. Centi et milli découpent en cent et en mille.")
            Calculation.MASS -> ExerciseHelp("Retire la masse du récipient vide de la masse totale.",
                "Le contenant plus le contenu donne le tout.")
            Calculation.SPEED -> ExerciseHelp("Divise la distance parcourue par le temps écoulé.",
                "En km/h, la barre rappelle la division des kilomètres par les heures.")
            Calculation.VOLTAGE -> ExerciseHelp("Multiplie la résistance par l’intensité du courant.",
                "La loi d’Ohm se retient en trois lettres, U = R × I.")
        }
        return Problem(question, "$answer$unit", values.map { "$it$unit" }, guidance)
    }

    fun generate(random: Random): Problem {
        val a = rangeA.random(random)
        val b = rangeB.random(random)
        return when (type) {
            Calculation.ADD -> number("$b + $a = ?", b + a)
            Calculation.SUBTRACT -> number("$b − $a = ?", b - a)
            Calculation.MULTIPLY -> number("$b × $a = ?", b * a, step = a)
            Calculation.DIVIDE -> number("${b * a} ÷ $a = ?", b)
            Calculation.FRACTION -> {
                val numerator = random.nextInt(1, a)
                number("Combien font $numerator/$a de ${a * b} ?", numerator * b, step = b)
            }
            Calculation.PERCENT -> number("Combien font ${5 * a} % de ${20 * b} ?", a * b)
            Calculation.PRIORITY -> {
                val c = rangeA.random(random)
                number("−$b + $a × $c = ?", a * c - b)
            }
            Calculation.EQUATION -> {
                val x = rangeB.random(random)
                number("Résous l’équation $a × x + $b = ${a * x + b}. Que vaut x ?", x)
            }
            Calculation.CONVERSION -> when (random.nextInt(3)) {
                0 -> number("Combien de millilitres y a-t-il dans $a L ?", a * 1000, " mL", 1000)
                1 -> number("Combien de centimètres y a-t-il dans $b m ?", b * 100, " cm", 100)
                else -> number("Combien de grammes y a-t-il dans $a kg ?", a * 1000, " g", 1000)
            }
            Calculation.MASS -> number(
                "Un verre vide pèse $b g. Rempli de jus, il pèse ${b + a * 30} g. Quelle est la masse du jus ?",
                a * 30, " g", 10,
            )
            Calculation.SPEED -> number(
                "Un train parcourt ${a * b * 3} km en $a h. Quelle est sa vitesse moyenne ?",
                b * 3, " km/h", 3,
            )
            Calculation.VOLTAGE -> number(
                "Un courant de $a A traverse une résistance de $b Ω. Quelle est la tension à ses bornes ?",
                a * b, " V", a,
            )
        }
    }
}
