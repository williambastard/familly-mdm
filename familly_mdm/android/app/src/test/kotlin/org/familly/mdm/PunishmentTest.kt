package org.familly.mdm

import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PunishmentTest {
    private val session = Punishment("f".repeat(32), 15, 1000, 901000, 0, 0, 15)

    @Test fun zeroCountersAndClockOffsetAreAcceptedButLeadingZeroesAreRejected() {
        val data = parseUpdateObject("""{"credit":0,"punishment":{"id":"${session.id}","minutes":15,
            "started":900,"deadline":900900,"answered":0,"correct":0,"total":15}}""".toByteArray())
        assertEquals(session, Punishment.read(data.getJSONObject("punishment"), 100L))
        assertEquals(900_000L, session.snapshot(1000)["remaining"])
        assertEquals(0L, session.snapshot(1_000_000)["remaining"])
        assertThrows(IllegalArgumentException::class.java) {
            parseUpdateObject("""{"credit":01}""".toByteArray())
        }
    }

    @Test fun activeAndWaitingSessionsBlockRegularTimeAndBonusesAcrossMidnight() {
        val group = SharedBalance("a".repeat(32), minutes = 30, renewal = 120000, punishment = session)
        val rules = TimeRules(bonusMinutes = 10)
        val expired = TimeBudget(rules, shared = group)
        assertFalse(expired.canEarn)
        assertTrue(expired.copy(shared = group.copy(punishment = null)).canEarn)
        val waiting = session.copy(answered = session.total)
        val budget = expired.copy(earned = 60_000, shared = group.copy(punishment = waiting))
        assertTrue(budget.locked)
        assertFalse(budget.needsLease)
        assertFalse(budget.canEarn)
        assertFalse(budget.copy(shared = group.copy(punishment = null)).locked)
        val meter = SharedMeter(group)
        meter.tick(121000, 90000, false)
        assertEquals(session, meter.balance!!.punishment)
        assertEquals(0L, meter.balance!!.renewal)
    }

    @Test fun questionsAreStableGradedLocallyAndScopedToTheCurrentTurn() {
        val catalog = ExerciseCatalog.parseArchive(File("src/main/assets/exercises.zip").readBytes(), false)
        var written = 0
        repeat(15) { index ->
            val current = session.copy(answered = index)
            val turn = current.turn(2, catalog, null)
            assertNull(turn.reading)
            assertSame(turn, current.copy(total = 25).turn(2, catalog, turn))
            assertEquals(turn.exercise, current.turn(2, catalog, null).exercise)
            val text = turn.exercise.writtenAnswer
            val choice = if (text == null) turn.exercise.correct else null
            if (text != null) written++
            val answer = current.answer(2, turn, turn.id, choice, text)
            assertEquals(session.id, answer.getString("session"))
            assertEquals(index, answer.getInt("index"))
            assertTrue(answer.getBoolean("correct"))
            assertFalse(current.answer(2, turn, turn.id, choice?.let { (it + 1) % 4 },
                text?.let { "incorrect" }).getBoolean("correct"))
            assertThrows(IllegalArgumentException::class.java) {
                current.copy(answered = index + 1).answer(2, turn, turn.id, choice, text)
            }
            assertThrows(IllegalArgumentException::class.java) {
                current.copy(id = "e".repeat(32)).answer(2, turn, turn.id, choice, text)
            }
        }
        assertTrue(written > 0)
    }
}
