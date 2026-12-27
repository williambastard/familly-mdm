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
