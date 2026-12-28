package org.familly.mdm

import org.junit.Assert.*
import org.junit.Test

class TimeSettingsTest {
    private val child = FamilyLink.generate()
    private val parent = FamilyLink.parse(child.code)
    private val legacy = mapOf(
        "minutes" to 45, "numbers" to listOf("0123456789"), "level" to 2,
        "bonus" to 7, "repeat" to false,
    )

    private fun report(time: Map<String, Any>) = parent.readDeviceState(
        child.deviceState(mapOf("protected" to true, "time" to time)),
    )["time"] as Map<*, *>

    private fun command(time: Map<String, Any>) = child.readDeviceSettings(
        parent.deviceSettings(time + ("protected" to true), 123L),
    ).second

    @Test fun consecutiveEditsUseTheQueuedSettingsUntilAPhoneReportsThatVersion() {
        fun reportAt(version: Long?) = parent.readDeviceState(child.deviceState(buildMap {
            put("protected", true)
            put("time", legacy + ("filter" to true))
            if (version != null) put("deviceVersion", version)
        }))
        val next = command(legacy + mapOf("minutes" to 55, "repeat" to true))
        val edited = editableSettings(reportAt(0), 123) { next }
        val time = edited.getValue("time") as Map<*, *>
        assertEquals(55, time["minutes"])
        assertEquals(true, time["filter"])
        assertFalse(time.containsKey("seriesPerDay"))
        for (version in listOf(123L, 124L, null)) {
            val current = reportAt(version)
            assertEquals(current, editableSettings(current, 123) { error("Stale settings") })
        }
    }

    @Test fun liveTimeIsReadOnlyAndNeverPartOfASettingsCommand() {
        val sample = mapOf("remaining" to 12345L, "sampledAt" to 1800000000000L, "counting" to true)
        fun read(time: Map<String, Any>) = parent.readDeviceState(
            child.deviceState(mapOf("protected" to true, "time" to legacy + time)),
        )["localTime"]
        assertEquals(sample, read(sample))
        for (used in listOf(10_000L, 0L)) {
            val measured = sample + ("used" to used)
            assertEquals(measured, read(measured))
            assertFalse(command(legacy + measured).containsKey("used"))
        }
        assertNull(read(sample + ("used" to -1)))
        assertNull(read(sample + ("shared" to true)))
        assertNull(read(sample + ("needsProfile" to true)))
        assertNull(read(sample + ("remaining" to -1)))
        assertNull(read(emptyMap()))
        assertFalse(command(legacy + sample).containsKey("remaining"))
    }

    @Test fun localReportsFollowPausesResetsAndExpiryWithoutSendingEveryTick() {
        val reports = LocalTimeReports()
        val active = TimeBudget(runningSince = 1000)
        assertTrue(reports.changed(active, 1000))
        assertFalse(reports.changed(active.copy(runningSince = 2000, used = 1000), 2000))
        assertTrue(reports.changed(active.copy(runningSince = 31000, used = 30000), 31000))
        val paused = active.copy(runningSince = -1, used = 31000)
        assertTrue(reports.changed(paused, 32000))
        assertFalse(reports.changed(paused, 90000))
        assertTrue(reports.changed(paused.copy(used = 0), 91000))
        assertTrue(reports.changed(active.copy(needsProfile = true), 92000))
        assertFalse(reports.changed(active.copy(shared = SharedBalance("a".repeat(32))), 93000))
    }

    @Test fun limitsSurviveReportsAndCommandsWithoutAllowingUnlimitedRewardsOnOlderPhones() {
        val time = legacy + mapOf("questionsPerSeries" to 14, "seriesPerDay" to 3)
        assertEquals(time + ("filter" to false), report(time))
        assertEquals(time + ("protected" to true), command(time))
        val rules = TimeRules.fromSettings(command(time))
        assertEquals(14, rules.questionsPerSeries)
        assertEquals(3, rules.seriesPerDay)
        assertEquals(time, rules.settings())
    }

    @Test fun legacyProfilesUseTwentyQuestionsAndRetainTheRepetitionSetting() {
        for (repeat in listOf(false, true)) {
            val time = legacy + ("repeat" to repeat)
            for (values in listOf(report(time), command(time))) {
                assertEquals(20, values["questionsPerSeries"])
                assertEquals(if (repeat) null else 1, values["seriesPerDay"])
                assertEquals(repeat, values["repeat"])
            }
        }
    }

    @Test fun malformedLimitsAreRejectedBeforeDeliveryOrApplication() {
        for (key in listOf("questionsPerSeries", "seriesPerDay")) {
            for (invalid in listOf(0, -1, 1000, "20", true, 1.5)) {
                val time = legacy + (key to invalid)
                assertThrows(IllegalArgumentException::class.java) { report(time) }
                assertThrows(IllegalArgumentException::class.java) { command(time) }
            }
        }
    }
}
