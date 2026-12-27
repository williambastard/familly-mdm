package org.familly.mdm

import java.io.File
import org.junit.Assert.*
import org.junit.Test

class ReadingProgressTest {
    private val catalog by lazy {
        ExerciseCatalog.parseArchive(File("src/main/assets/exercises.zip").readBytes(), validate = false)
    }
    private val budget = TimeBudget(
        TimeRules(minutes = 1, bonusMinutes = 7, questionsPerSeries = 5), used = 60_000, successes = 4,
    )

    @Test fun repeatedPartialsAccentsAndApostrophesDoNotSkipUnreadWords() {
        val reading = ReadingProgress("L’été, la la pluie tombe sur l’île.")
        reading.hear(0, listOf("l ete la"))
        reading.hear(0, listOf("L'été la"))
        assertEquals(2, reading.count)
        reading.hear(0, listOf("l’été la pluie tombe sur l’île"))
        assertEquals(2, reading.count)
        reading.hear(2, listOf("euh la pluie", "la pluie tombe"))
        assertEquals(5, reading.count)
        reading.hear(5, listOf("sur l'ile"))
        assertTrue(reading.complete)
    }

    @Test fun onlyACompleteReadingAndCorrectAnswerCanEarnTime() {
        val turn = checkNotNull(budget.turn(catalog, position = 3))
        val answer = turn.exercise.correct
        val progress = checkNotNull(turn.reading)
        assertThrows(IllegalArgumentException::class.java) { budget.answer(turn.id, answer, turn) }
        assertThrows(IllegalArgumentException::class.java) { budget.answer(turn.id, null, turn, text = "oui") }
        val skipped = budget.answer(turn.id, null, turn, skipReading = true)
        assertEquals(0L, skipped.earned)
        assertEquals(4, skipped.successes)
        assertEquals(5, skipped.questionNumber)
        assertEquals(5, skipped.questionCount)
        assertNull(skipped.lastSolution)
        assertThrows(IllegalArgumentException::class.java) { skipped.answer(turn.id, answer, turn) }
        progress.hear(0, listOf(checkNotNull(turn.exercise.story)))
        assertSame(turn, budget.turn(catalog, previous = turn))
        val wrong = budget.answer(turn.id, (answer + 1) % 4, turn)
        assertEquals(4, wrong.successes)
        assertEquals(6, wrong.questionCount)
        assertEquals(turn.exercise.choices[answer], wrong.lastSolution)
        assertEquals(420_000L, budget.answer(turn.id, answer, turn).earned)
    }

    @Test fun onlyTheNativeTurnKnowsTheWrittenAnswerAndChecksAccents() {
        val turn = (0..8).map { checkNotNull(budget.turn(catalog, position = it)) }
            .first { it.exercise.subject == "Français" }
        assertEquals(emptyList<String>(), turn.snapshot()["choices"])
        assertFalse(turn.snapshot().containsKey("writtenAnswer"))
        assertThrows(IllegalArgumentException::class.java) { budget.answer(turn.id, 0, turn) }
        assertThrows(IllegalArgumentException::class.java) { budget.answer(turn.id, null, turn, skipReading = true) }
        assertThrows(IllegalArgumentException::class.java) { budget.answer(turn.id, null, turn, text = " ") }
        val wrong = budget.answer(turn.id, null, turn, text = "zzz")
        assertEquals(4, wrong.successes)
        assertEquals(6, wrong.questionCount)
        assertEquals(turn.exercise.writtenAnswer, wrong.lastSolution)
        val after = budget.answer(turn.id, null, turn, text = turn.exercise.solution.uppercase())
        assertEquals(420_000L, after.earned)
        val word = turn.exercise.copy(writtenAnswer = "l’été dernier")
        assertTrue(word.checkWritten("  L'E\u0301TÉ   dernier "))
        assertFalse(word.checkWritten("l'ete dernier"))
        val equation = word.copy(writtenAnswer = "-15", numeric = true)
        assertTrue(equation.checkWritten("−15"))
        assertFalse(equation.checkWritten("15"))
        assertFalse(equation.checkWritten("-15x"))
    }
}
