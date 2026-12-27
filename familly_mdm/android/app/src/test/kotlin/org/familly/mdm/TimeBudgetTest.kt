package org.familly.mdm

import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

class TimeBudgetTest {
    private val zone = ZoneId.of("Europe/Paris")
    private val nine = LocalDate.of(2026, 12, 25).atTime(9, 0).atZone(zone).toInstant().toEpochMilli()
    private val minute = 60_000L
    private val hour = 60 * minute
    private val day = 24 * hour
    private val withBonus = TimeRules(bonusMinutes = 7, level = 2, questionsPerSeries = 5)

    // Both clocks start at 09:00 unless the test simulates a clock adjustment or a reboot.
    private fun TimeBudget.at(
        offset: Long, active: Boolean = true, elapsed: Long = offset, bootId: Int = 1, newSeed: Long = 42L,
    ) = tick(nine + offset, elapsed, bootId, active, zone) { newSeed }

    private fun TimeBudget.solve(count: Int) = (1..count).fold(this) { budget, _ ->
        val turn = checkNotNull(budget.turn(testCatalog))
        budget.answer(turn.id, turn.exercise.correct, turn)
    }

    private fun expired(rules: TimeRules = withBonus) =
        TimeBudget(rules).at(0).at(rules.minutes * minute)

    @Test fun remoteBlockPausesUsageSurvivesRenewalAndPreservesTimeSettings() {
        val paused = TimeBudget(withBonus).at(0).at(7 * minute, active = false)
        val block = DeviceAccess().next(true, nine)
        val held = paused.copy(access = block).at(hour).at(2 * hour, bootId = 2)
        assertTrue(held.locked)
        assertEquals(23 * minute, held.remaining)
        assertEquals(-1L, held.runningSince)
        assertTrue(held.configure(withBonus.copy(minutes = 60)).locked)
        val release = block.next(false, nine - 1)
        assertTrue(release.version > block.version)
        val resumed = held.copy(access = release).at(3 * hour).at(3 * hour + minute)
        assertFalse(resumed.locked)
        assertEquals(22 * minute, resumed.remaining)
        val tomorrow = held.at(day).at(day + hour)
        assertTrue(tomorrow.locked)
        assertEquals(block, tomorrow.access)
        assertEquals(0L, tomorrow.renewAt)
        assertEquals(withBonus, tomorrow.rules)
        assertEquals(30 * minute, tomorrow.copy(access = release).at(day + hour).remaining)
    }

    @Test fun exercisesCannotBypassRemoteBlockAndReleaseCannotBypassDailyLimit() {
        val out = expired().solve(4)
        val turn = checkNotNull(out.turn(testCatalog))
        val held = out.copy(access = DeviceAccess(1, true))
        assertFalse(held.canEarn)
        assertNull(held.turn(testCatalog))
        assertThrows(IllegalStateException::class.java) { held.answer(turn.id, turn.exercise.correct, turn) }
        val released = held.copy(access = DeviceAccess(2, false))
        assertTrue(released.locked)
        assertTrue(released.canEarn)
        assertEquals(4, released.successes)
    }

    @Test fun validatesLimitsAndDisablesRewardsByDefault() {
        assertEquals(30 * minute, TimeBudget().remaining)
        assertTrue(TimeRules().numbers.isEmpty())
        val locked = expired(TimeRules())
        assertTrue(locked.locked)
        assertFalse(locked.canEarn)
        assertNull(locked.turn(testCatalog))
        assertThrows(IllegalStateException::class.java) { locked.answer("unavailable", 0, null) }
        for (invalid in listOf(0, 1441)) {
            assertThrows(IllegalArgumentException::class.java) { TimeRules(minutes = invalid) }
        }
        for (invalid in listOf(-1, 1441)) {
            assertThrows(IllegalArgumentException::class.java) { TimeRules(bonusMinutes = invalid) }
        }
        for (invalid in listOf(-1, 6)) {
            assertThrows(IllegalArgumentException::class.java) { TimeRules(level = invalid) }
        }
        for (invalid in listOf(-1, 0, 1000)) {
            assertThrows(IllegalArgumentException::class.java) { TimeRules(questionsPerSeries = invalid) }
            assertThrows(IllegalArgumentException::class.java) { TimeRules(seriesPerDay = invalid) }
        }
        assertEquals(minute, TimeBudget(TimeRules(minutes = 1)).remaining)
        assertEquals(day, TimeBudget(TimeRules(minutes = 1440, bonusMinutes = 1440, level = 5)).remaining)
    }

    @Test fun onlyActiveIntervalsCountAndRenewalIsAtNineNotMidnight() {
        val idle = TimeBudget().at(-hour, active = false, elapsed = 0)
        assertEquals(0L, idle.renewAt)
        val morning = idle.at(0).at(10 * minute, active = false)
        assertEquals(nine + day, morning.renewAt)
        assertEquals(20 * minute, morning.remaining)
        val afternoon = morning.at(5 * hour)
        assertEquals(20 * minute, afternoon.remaining)
        val last = afternoon.at(5 * hour + 20 * minute - 1)
        assertEquals(1L, last.remaining)
        val locked = last.at(5 * hour + 20 * minute)
        assertTrue(locked.locked)
        assertEquals(-1L, locked.runningSince)
        assertTrue(locked.at(15 * hour).at(day - 1).locked)
        val renewed = locked.at(day)
        assertEquals(30 * minute, renewed.remaining)
        assertEquals(nine + 2 * day, renewed.renewAt)
        assertEquals(29 * minute, renewed.at(day + minute).remaining)
    }

    @Test fun firstUseAfterTheDeadlineAnchorsTheNextCycleAndUnusedTimeDoesNotAccumulate() {
        val paused = TimeBudget().at(0).at(2 * minute, active = false)
        val idle = paused.at(day, active = false)
        assertEquals(0L, idle.renewAt)
        val later = idle.at(day + 3 * hour)
        assertEquals(30 * minute, later.remaining)
        assertEquals(nine + 2 * day + 3 * hour, later.renewAt)
        assertEquals(later, paused.at(day + 3 * hour))
    }

    @Test fun aLateTimerChargesOnlyThePartAfterRenewalEvenIfTheScreenJustTurnedOff() {
        val running = TimeBudget().at(0).at(minute, active = false).at(day - minute)
        val offset = day + 8_000L
        val active = running.at(offset)
        assertEquals(8_000L, active.used)
        assertEquals(nine + 2 * day, active.renewAt)
        assertEquals(9_000L, active.at(offset + 1_000L).used)
        val paused = running.at(offset, active = false)
        assertEquals(8_000L, paused.at(offset + hour).used)
    }

    @Test fun localRenewalTimeSurvivesBothDaylightSavingTransitions() {
        for ((date, duration) in listOf(
            LocalDate.of(2026, 3, 28) to 23 * hour,
            LocalDate.of(2026, 10, 24) to 25 * hour,
        )) {
            val now = date.atTime(9, 0).atZone(zone).toInstant().toEpochMilli()
            val budget = TimeBudget().tick(now, 0, 1, true, zone) { 1L }
            assertEquals(now + duration, budget.renewAt)
        }
    }

    @Test fun elapsedTimeBilledAcrossSamplesNeverIncludesAClockJumpOrAnotherBoot() {
        val started = TimeBudget().at(0).at(5 * minute)
        val moved = started.at(hour, elapsed = 7 * minute)
        assertEquals(7 * minute, moved.used)
        val earlier = moved.at(30 * minute, elapsed = 8 * minute)
        assertEquals(8 * minute, earlier.used)
        val reboot = earlier.at(3 * hour, elapsed = hour, bootId = 2)
        assertEquals(8 * minute, reboot.used)
        assertEquals(nine + day, reboot.renewAt)
        val late = reboot.at(4 * hour, elapsed = 2 * hour, bootId = 2)
        assertEquals(30 * minute, late.used)
        assertTrue(late.at(5 * hour, elapsed = 0, bootId = 3).locked)
    }

    @Test fun changingTheLimitPreservesTheDayAndAlreadyConsumedTime() {
        val before = TimeBudget().at(0).at(12 * minute, active = false)
        val reduced = before.configure(TimeRules(minutes = 10))
        assertTrue(reduced.locked)
        assertEquals(before.renewAt, reduced.renewAt)
        val extended = reduced.configure(TimeRules(minutes = 20))
        assertEquals(8 * minute, extended.remaining)
        assertEquals(before.renewAt, extended.renewAt)
    }

    @Test fun loweringTheLimitBelowUsageCannotConsumeAnEarnedBonus() {
        val reduced = expired().configure(withBonus.copy(minutes = 10))
        val bonus = reduced.solve(5)
        assertEquals(7 * minute, bonus.remaining)
        val partial = bonus.at(hour).at(hour + 2 * minute, active = false)
        assertEquals(32 * minute, partial.used)
        assertEquals(2 * minute, partial.bonusUsed)
        assertEquals(5 * minute, partial.remaining)
        val extended = partial.configure(withBonus.copy(minutes = 33))
        assertEquals(8 * minute, extended.remaining)
        val spent = extended.at(2 * hour).at(3 * hour)
        assertTrue(spent.locked)
        assertEquals(40 * minute, spent.used)
        assertEquals(7 * minute, spent.bonusUsed)
    }

    @Test fun rejectsAnswersBeforeLockOutInvalidIndicesAndReplays() {
        val started = TimeBudget(withBonus).at(0)
        assertNull(started.turn(testCatalog))
        assertThrows(IllegalStateException::class.java) { started.answer("too-early", 0, null) }
        val locked = expired()
        val shown = checkNotNull(locked.turn(testCatalog))
        val question = shown.exercise
        for (invalid in listOf(-1, question.choices.size)) {
            assertThrows(IllegalArgumentException::class.java) { locked.answer(shown.id, invalid, shown) }
        }
        val answered = locked.solve(1)
        assertThrows(IllegalArgumentException::class.java) {
            answered.answer(shown.id, question.correct, shown)
        }
        val tomorrow = locked.at(day).at(day + 30 * minute)
        assertThrows(IllegalArgumentException::class.java) {
            tomorrow.answer(shown.id, question.correct, shown)
        }
    }

    @Test fun everyMistakeAddsOneNewQuestionAndOnlyTheLatestCorrectionStaysVisible() {
        var budget = expired(withBonus.copy(seriesPerDay = 2)).solve(3)
        assertEquals(4, budget.questionNumber)
        assertEquals(5, budget.questionCount)
        repeat(2) { i ->
            val turn = checkNotNull(budget.turn(testCatalog))
            val wrong = (turn.exercise.correct + 1) % 4
            budget = budget.answer(turn.id, wrong, turn)
            assertEquals(3, budget.successes)
            assertEquals(5 + i, budget.questionNumber)
            assertEquals(6 + i, budget.questionCount)
            assertEquals(turn.exercise.solution, budget.lastSolution)
            assertNotEquals(turn.exercise.question, budget.turn(testCatalog)?.exercise?.question)
            assertThrows(IllegalArgumentException::class.java) { budget.answer(turn.id, wrong, turn) }
        }
        val last = budget.solve(1)
        assertNull(last.lastSolution)
        assertEquals(7, last.questionNumber)
        assertEquals(7, last.questionCount)
        assertTrue(last.locked)
        val reward = last.solve(1)
        assertEquals(7, reward.index)
        assertEquals(7 * minute, reward.remaining)
        assertEquals(1, reward.questionNumber)
        assertEquals(5, reward.questionCount)
        assertNull(reward.lastSolution)
    }

    @Test fun resetClearsExtraQuestionsButAdjustingBonusLengthPreservesThem() {
        val initial = expired()
        val turn = checkNotNull(initial.turn(testCatalog))
        val wrong = initial.answer(turn.id, (turn.exercise.correct + 1) % 4, turn)
        val adjusted = wrong.configure(withBonus.copy(bonusMinutes = 12))
        assertEquals(6, adjusted.questionCount)
        assertEquals(turn.exercise.solution, adjusted.lastSolution)
        for (reset in listOf(
            wrong.configure(withBonus.copy(level = 1)),
            wrong.configure(withBonus.copy(bonusMinutes = 0)),
            wrong.at(day),
        )) {
            assertEquals(1, reset.questionNumber)
            assertEquals(5, reset.questionCount)
            assertNull(reset.lastSolution)
        }
    }

    @Test fun fiveCorrectAnswersUnlockExactlyOneConfiguredBonusDespiteWrongAttempts() {
        val first = expired().solve(3)
        val shown = checkNotNull(first.turn(testCatalog))
        val question = shown.exercise
        val wrong = first.answer(shown.id, (question.correct + 1) % question.choices.size, shown)
        assertNotEquals(shown.id, wrong.turn(testCatalog)?.id)
        assertEquals(3, wrong.successes)
        val fourth = wrong.solve(1)
        assertTrue(fourth.locked)
        assertEquals(0L, fourth.earned)
        val reward = fourth.solve(1)
        assertFalse(reward.locked)
        assertEquals(7 * minute, reward.remaining)
        assertEquals(0, reward.successes)
        assertNull(reward.turn(testCatalog))
        assertThrows(IllegalStateException::class.java) { reward.answer(shown.id, 0, shown) }
        val spent = reward.at(hour).at(hour + 7 * minute)
        assertTrue(spent.locked)
        assertFalse(spent.canEarn)
        assertEquals(nine + day, spent.renewAt)
        assertTrue(spent.at(day).at(day + 30 * minute).canEarn)
    }

    @Test fun defaultSeriesNeedsTwentyCorrectAnswersAndOnlyOneBonusIsAvailable() {
        val before = expired(TimeRules(bonusMinutes = 10)).solve(19)
        assertTrue(before.locked)
        assertEquals(20, before.questionCount)
        assertEquals(20, before.questionNumber)
        val turn = checkNotNull(before.turn(testCatalog))
        val wrong = before.answer(turn.id, (turn.exercise.correct + 1) % 4, turn)
        assertEquals(21, wrong.questionCount)
        assertEquals(0, wrong.completedSeries)
        val earned = wrong.solve(1)
        assertEquals(10 * minute, earned.remaining)
        assertEquals(1, earned.completedSeries)
        assertFalse(earned.at(hour).at(hour + 10 * minute).canEarn)
    }

    @Test fun theDailyCapCountsCompletedSeriesEvenWhenTheParentChangesTheReward() {
        val rules = withBonus.copy(questionsPerSeries = 2, seriesPerDay = 2)
        val first = expired(rules).solve(2)
        assertEquals(1, first.completedSeries)
        assertNull(first.turn(testCatalog))
        val next = first.at(hour).at(hour + 7 * minute, bootId = 1).at(hour + 8 * minute, bootId = 2)
        assertEquals(1, next.questionNumber)
        assertEquals(2, next.questionCount)
        val updated = next.solve(1).configure(rules.copy(bonusMinutes = 3))
        val second = updated.solve(1)
        assertEquals(2, second.completedSeries)
        assertEquals(10 * minute, second.earned)
        assertEquals(3 * minute, second.remaining)
        val spent = second.at(2 * hour).at(2 * hour + 3 * minute)
        assertTrue(spent.locked)
        assertNull(spent.turn(testCatalog))
        assertFalse(spent.configure(rules.copy(bonusMinutes = 0)).configure(rules).canEarn)
        assertFalse(spent.configure(rules.copy(seriesPerDay = 1, level = 0)).canEarn)
        val extra = spent.configure(rules.copy(seriesPerDay = 3, questionsPerSeries = 1))
        assertEquals(3, extra.solve(1).completedSeries)
        val tomorrow = spent.at(day).at(day + 30 * minute)
        assertEquals(0, tomorrow.completedSeries)
        assertTrue(tomorrow.canEarn)
    }

    @Test fun changingTheTargetResetsOnlyTheCurrentSeriesAndInvalidatesItsQuestion() {
        val rules = withBonus.copy(seriesPerDay = 2)
        val before = expired(rules).solve(5).at(hour).at(hour + 7 * minute).solve(3)
        val turn = checkNotNull(before.turn(testCatalog))
        val changed = before.configure(rules.copy(questionsPerSeries = 1))
        assertEquals(1, changed.questionNumber)
        assertEquals(1, changed.questionCount)
        assertEquals(1, changed.completedSeries)
        assertEquals(before.earned, changed.earned)
        assertThrows(IllegalArgumentException::class.java) { changed.answer(turn.id, turn.exercise.correct, turn) }
        assertEquals(2, changed.solve(1).completedSeries)
    }

    @Test fun existingBonusesAreCountedWhenUpgradingALegacyLedger() {
        assertEquals(0, TimeBudget.legacySeries(0L, 7))
        assertEquals(1, TimeBudget.legacySeries(7 * minute, 0))
        assertEquals(1, TimeBudget.legacySeries(7 * minute, 10))
        assertEquals(3, TimeBudget.legacySeries(21 * minute, 7))
    }

    @Test fun optionalRepeatedRewardsAndProgressExpireAtTheNextRenewal() {
        val rules = withBonus.copy(seriesPerDay = null)
        val first = expired(rules).solve(5).at(hour).at(hour + 7 * minute)
        assertTrue(first.canEarn)
        val second = first.solve(5)
        assertEquals(14 * minute, second.earned)
        assertEquals(7 * minute, second.remaining)
        val partial = second.at(2 * hour).at(2 * hour + 7 * minute).solve(4)
        val renewed = partial.at(day, newSeed = 17L)
        assertEquals(0, renewed.successes)
        assertEquals(0, renewed.index)
        assertEquals(0L, renewed.earned)
        assertEquals(17L, renewed.seed)
        assertEquals(30 * minute, renewed.remaining)
        assertEquals(rules, renewed.rules)
    }

    @Test fun changingGradeOrDisablingExercisesInvalidatesPartialProgress() {
        val before = expired().solve(4)
        val changed = before.configure(withBonus.copy(level = 5))
        assertEquals(0, changed.successes)
        assertEquals(testCatalog.generate(5, changed.seed, changed.index), changed.turn(testCatalog)?.exercise)
        assertThrows(IllegalArgumentException::class.java) { changed.answer(checkNotNull(before.turn(testCatalog)).id, 0, before.turn(testCatalog)) }
        val disabled = before.configure(withBonus.copy(bonusMinutes = 0))
        assertNull(disabled.turn(testCatalog))
        val enabled = disabled.configure(withBonus)
        assertEquals(0, enabled.successes)
        assertNotEquals(before.turn(testCatalog)?.id, enabled.turn(testCatalog)?.id)
        val updated = before.configure(withBonus.copy(bonusMinutes = 3))
        assertEquals(3 * minute, updated.solve(1).remaining)
    }
}
