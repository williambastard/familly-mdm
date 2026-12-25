package org.familly.mdm

import kotlin.random.Random

data class Exercise(
    val subject: String,
    val question: String,
    val choices: List<String>,
    val correct: Int,
)

internal data class Problem(val question: String, val answer: String, val alternatives: List<String>) {
    fun shuffled(subject: String, random: Random): Exercise {
        val wrong = (alternatives - answer).shuffled(random).take(3)
        val choices = (wrong + answer).shuffled(random)
        return Exercise(subject, question, choices, choices.indexOf(answer))
    }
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
        return Problem(question, "$answer$unit", values.map { "$it$unit" })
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
