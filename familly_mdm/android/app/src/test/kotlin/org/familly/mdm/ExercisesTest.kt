package org.familly.mdm

import org.junit.Assert.*
import org.junit.Test

class ExercisesTest {
    private val subjects = setOf(
        "Mathématiques", "Géographie", "SVT", "Sciences physiques", "Histoire", "Anglais",
    )

    @Test fun everyGradeHasSixSubjectsAndFourDistinctShuffledChoices() {
        for (level in 0..5) {
            val positions = mutableSetOf<Int>()
            for (seed in listOf(Long.MIN_VALUE, -1L, 0L, 1L, Long.MAX_VALUE)) {
                val session = List(36) { Exercises.generate(level, seed, it) }
                for (window in session.windowed(6)) {
                    assertEquals(subjects, window.map { it.subject }.toSet())
                }
                session.forEachIndexed { index, exercise ->
                    assertEquals(exercise, Exercises.generate(level, seed, index))
                    assertTrue(exercise.question.isNotBlank())
                    assertEquals(4, exercise.choices.size)
                    assertEquals(4, exercise.choices.toSet().size)
                    assertTrue(exercise.choices.none { it.isBlank() })
                    assertTrue(exercise.correct in exercise.choices.indices)
                    positions.add(exercise.correct)
                }
            }
            assertEquals(setOf(0, 1, 2, 3), positions)
        }
    }

    @Test fun drawsEachCardOnceBeforeRepeatingAndKeepsTheCorrectTranslation() {
        val answers = mapOf(
            "cat" to "chat", "dog" to "chien", "bird" to "oiseau", "horse" to "cheval", "fish" to "poisson",
        )
        val session = List(30) { Exercises.generate(0, 54L, it) }
        val seen = session.filter { it.subject == "Anglais" }.map {
            val word = it.question.substringAfter("« ").substringBefore(" »")
            val answer = it.choices[it.correct]
            val (english, french) = if (word in answers) word to answer else answer to word
            assertEquals(answers[english], french)
            english
        }
        assertEquals(answers.keys, seen.toSet())
    }

    @Test fun generatedNumericExercisesHaveExactSolutions() {
        for (level in 0..5) for (seed in 1L..100L) {
            val session = List(6) { Exercises.generate(level, seed, it) }
            val maths = session.single { it.subject == "Mathématiques" }
            val operands = maths.numbers()
            val (a, b) = operands
            val answer = maths.choices[maths.correct].toInt()
            when (level) {
                0 -> assertEquals(if ('+' in maths.question) a + b else a - b, answer)
                1 -> assertEquals(if ('×' in maths.question) a * b else a / b, answer)
                2 -> assertEquals(a * operands[2], answer * b)
                3 -> assertEquals(a * b, answer * 100)
                4 -> assertEquals(-a + b * operands[2], answer)
                5 -> assertEquals(operands[2], a * answer + b)
            }

            if (level < 2) continue
            val physics = session.single { it.subject == "Sciences physiques" }
            val values = physics.numbers()
            val solution = physics.choices[physics.correct]
            when (level) {
                2 -> {
                    val expected = when {
                        " m ?" in physics.question -> "${values[0] * 100} cm"
                        " L ?" in physics.question -> "${values[0] * 1000} mL"
                        else -> "${values[0] * 1000} g"
                    }
                    assertEquals(expected, solution)
                }
                3 -> assertEquals("${values[1] - values[0]} g", solution)
                4 -> assertEquals("${values[0] / values[1]} km/h", solution)
                5 -> assertEquals("${values[0] * values[1]} V", solution)
            }
        }
    }

    private fun Exercise.numbers() = Regex("[0-9]+").findAll(question).map { it.value.toInt() }.toList()

    @Test fun rejectsInvalidGradesAndIndices() {
        for (level in listOf(-1, 6)) {
            assertThrows(IllegalArgumentException::class.java) { Exercises.generate(level, 1L, 0) }
        }
        assertThrows(IllegalArgumentException::class.java) { Exercises.generate(0, 1L, -1) }
    }
}
