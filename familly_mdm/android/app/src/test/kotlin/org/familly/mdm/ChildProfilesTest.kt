package org.familly.mdm

import android.content.SharedPreferences
import java.lang.reflect.Proxy
import org.junit.Assert.*
import org.junit.Test

class ChildProfilesTest {
    private val math = "org.example.math"
    private val drawing = "org.example.drawing"
    private val first = mapOf("name" to "Léa", "pin" to "012345", "allowed" to listOf(math))
    private val second = mapOf("name" to "Léo", "pin" to "0011", "minutes" to 40, "allowed" to listOf(drawing))
    private val start = 1_798_000_000_000L
    private val minute = 60_000L

    @Test fun codesAndNamesAreUniqueAndCodesAreNeverInReports() {
        val roster = ChildProfiles().replace(listOf(first, second))
        val copy = ChildProfiles.decode(roster.encode())
        assertFalse(roster.encode().contains("\"012345\""))
        assertFalse(copy.summary().toString().contains("verifier"))
        assertFalse(copy.report().toString().contains("salt"))
        assertNull(copy.identify("12345"))
        assertEquals("Léa", copy.identify("012345")!!.name)
        val rows = copy.children.map { it.summary() }
        val changed = copy.replace(listOf(rows.first() + mapOf("name" to "Lili", "pin" to "0987"), rows.last()))
        assertEquals(copy.children.first().id, changed.identify("0987")!!.id)
        assertNull(changed.identify("012345"))
        assertEquals("Léo", changed.identify("0011")!!.name)
        assertNotEquals(copy.revision, changed.revision)
        for (invalid in listOf(
                second + ("pin" to "012345"), second + ("name" to "LÉA"), second + ("minutes" to 0),
                second + ("pin" to "abcd"), second + ("pin" to "123"), second - "pin",
                second + ("allowed" to listOf("org.familly.mdm")))) {
            assertThrows(IllegalArgumentException::class.java) { copy.replace(listOf(rows.first(), invalid)) }
        }
    }

    @Test fun encryptedRosterRoundTripPreservesAppSelectionsAndKeepsCodesOutOfDeviceReports() {
        val link = FamilyLink.generate()
        val remote = FamilyLink.parse(link.code)
        val original = ChildProfiles().replace(listOf(first, second))
        val state = mapOf("protected" to true, "time" to TimeRules().settings(), "profiles" to original.report())
        val received = remote.readDeviceState(link.deviceState(state))["profiles"]
        assertEquals(original.report(), received)
        val draft = original.report() + ("children" to listOf(original.children[0].summary() +
            mapOf("pin" to "0077", "allowed" to listOf(1))))
        val token = remote.childProfiles(draft)
        assertThrows(IllegalArgumentException::class.java) { FamilyLink.generate().readChildProfiles(token) }
        assertThrows(IllegalArgumentException::class.java) { link.readDeviceSettings(token) }
        val command = link.readChildProfiles(token)
        assertEquals(original.revision, command["revision"])
        val applied = original.replace(command["children"] as List<*>)
        assertEquals(setOf(drawing), applied.identify("0077")!!.allowed)
        assertEquals(1, applied.children.size)
        assertNotEquals(command["revision"], applied.revision)
    }

    @Test fun directoryChangesAreAcknowledgedWhileLockedAndLocalTimeIsRestoredAfterRemoval() {
        val storage = preferences()
        var book = ScreenLedger(storage)
        val local = book.profiles.replace(listOf(first))
        book.replace(local, true)
        book.open(local.children.first(), book.generation, 0, 1)
        book.sample(start, 0, 1, true)
        book.sample(start + minute, minute, 1, true, close = true)

        val shared = ChildProfiles().replace(listOf(second))
        val payload = org.json.JSONObject(shared.encode())
        payload.getJSONArray("children").getJSONObject(0).put("planned", 1)
        val parsed = ChildProfiles.fromShared(parseUpdateObject(payload.toString().toByteArray()))
        book.installDirectory(parsed)
        val reports = LocalTimeReports()
        val locked = TimeBudget(needsProfile = true)
        assertTrue(reports.changed(locked, 1000, book.profiles.revision))
        assertFalse(reports.changed(locked, 2000, book.profiles.revision))
        book = ScreenLedger(storage)
        assertTrue(book.familyManaged)
        assertTrue(book.profiles.identify("0011")!!.planned)
        assertNull(book.profiles.identify("012345"))
        val link = FamilyLink.generate()
        val report = link.deviceState(mapOf("protected" to true, "time" to TimeRules().settings(),
            "profiles" to book.profileReport(false)))
        val receipt = link.readDeviceState(report).getValue("profiles") as Map<*, *>
        assertEquals(shared.revision, receipt["revision"])
        assertEquals(true, receipt["familyManaged"])
        assertTrue((receipt["children"] as List<*>).isEmpty())
        assertFalse(receipt.containsKey("canResetTime"))

        val child = book.profiles.children.single()
        book.open(child, book.generation, minute, 1)
        book.installDirectory(parsed)
        assertSame(child, book.child)
        book.sample(start + minute, minute, 1, false, close = true)
        val update = parsed.replace(listOf(child.summary() + ("name" to "Loulou")))
        book.installDirectory(update)
        assertTrue(reports.changed(locked, 3000, book.profiles.revision))
        assertEquals(child.id, book.profiles.identify("0011")!!.id)
        book.installDirectory(ChildProfiles())
        assertFalse(book.familyManaged)
        assertEquals(local.revision, book.profiles.revision)
        assertTrue(reports.changed(locked, 4000, book.profiles.revision))
        book.open(book.profiles.identify("012345"), book.generation, minute, 1)
        assertEquals(29 * minute, book.sample(start + minute, minute, 1, false).remaining)
    }

    @Test fun aGroupReservationCannotExtendAnIndividualAllowance() {
        val group = SharedBalance("a".repeat(32), credit = 20_000, remaining = 20 * minute, minutes = 30)
        val child = TimeBudget(profileId = "lea", shared = group, used = 29 * minute)
        assertEquals(20_000, child.remaining)
        assertEquals(minute, child.displayRemaining)
        val lastSeconds = child.copy(used = 30 * minute - 1000)
        assertEquals(1000, lastSeconds.remaining)
        assertTrue(child.copy(used = 30 * minute).locked)
        assertTrue(child.copy(shared = group.copy(credit = 0)).locked)
        assertEquals(20 * minute, child.copy(profileId = null).displayRemaining)
    }

    @Test fun screenOffAndRestartRequireFreshCodesAndDoNotChargeTheNextChild() {
        val prefs = preferences()
        var book = ScreenLedger(prefs)
        fun tick(t: Long, close: Boolean = false) = book.sample(start + t, t, 3, true, close)
        fun login(i: Int, t: Long) {
            book.open(book.profiles.children[i], book.generation, t, 3)
        }
        // Keep the legacy balance for devices that later disable profiles.
        tick(0)
        tick(minute, true)
        book.replace(book.profiles.replace(listOf(first, second)), true)
        assertTrue(tick(2 * minute).needsProfile)
        assertEquals(0, tick(3 * minute).renewAt)
        val attempt = book.generation
        tick(4 * minute, true)
        assertThrows(IllegalStateException::class.java) { book.open(book.profiles.children[0], attempt, 0, 3) }
        login(0, 5 * minute)
        val renewal = tick(5 * minute).renewAt
        assertEquals(30 * minute, tick(5 * minute).remaining)
        assertTrue(tick(7 * minute, true).locked)
        assertTrue(tick(60 * minute).needsProfile)
        login(1, 60 * minute)
        assertEquals(40 * minute, tick(60 * minute).remaining)
        assertNotEquals(renewal, tick(60 * minute).renewAt)
        tick(63 * minute, true)
        book.configure(TimeRules(minutes = 35))
        login(0, 64 * minute)
        assertEquals(33 * minute, tick(64 * minute).remaining)
        assertEquals(renewal, tick(64 * minute).renewAt)
        tick(65 * minute)
        book = ScreenLedger(prefs)
        assertTrue(tick(125 * minute).needsProfile)
        login(0, 125 * minute)
        assertEquals(32 * minute, tick(125 * minute).remaining)
        tick(126 * minute, true)
        login(1, 127 * minute)
        assertEquals(37 * minute, tick(127 * minute).remaining)
        tick(127 * minute, true)
        book.replace(book.profiles.replace(emptyList<Any>()), true)
        assertFalse(tick(128 * minute).locked)
        assertEquals(34 * minute, tick(128 * minute).remaining)
        assertTrue(prefs.all.keys.none { it.startsWith("child.") })
    }

    @Test fun codeEntryAndParentPasswordRetriesLeaveTheProfileBalanceUntouched() {
        val book = ScreenLedger(preferences())
        book.replace(book.profiles.replace(listOf(first)), true)
        fun sample(t: Long, active: Boolean, close: Boolean = false) =
            book.sample(start + t, t, 1, active, close)
        assertTrue(sample(0, true).needsProfile)
        assertThrows(IllegalStateException::class.java) {
            book.open(book.profiles.identify("9999"), book.generation, minute, 1)
        }
        assertEquals(0L, sample(2 * minute, true).renewAt)
        val child = book.profiles.identify("012345")!!
        book.open(child, book.generation, 2 * minute, 1)
        assertFalse(sample(2 * minute, false).counting)
        val unlocked = sample(3 * minute, true)
        assertTrue(unlocked.counting)
        assertEquals(30 * minute, unlocked.remaining)
        val paused = sample(3 * minute + 7_000, false)
        assertEquals(7_000L, paused.used)
        assertFalse(paused.counting)
        assertEquals(paused, sample(5 * minute, false))
        assertSame(child, book.child)
        val resumed = sample(6 * minute, true)
        assertTrue(resumed.counting)
        assertEquals(paused.remaining, resumed.remaining)
        assertTrue(sample(6 * minute + 1_000, false, close = true).needsProfile)
        book.open(child, book.generation, 9 * minute, 1)
        assertEquals(8_000L, sample(9 * minute, true).used)
    }

    @Test fun resetRestoresBaseOnceAndPreservesRenewalBonusAndManualBlock() {
        val prefs = preferences()
        var book = ScreenLedger(prefs)
        val rules = TimeRules(minutes = 1, bonusMinutes = 2, questionsPerSeries = 1)
        book.configure(rules)
        fun tick(t: Long) = book.sample(start + t, t, 1, true)
        val renewal = tick(0).renewAt
        val expired = tick(minute)
        val turn = checkNotNull(expired.turn(testCatalog))
        book.saveAnswer(expired.answer(turn.id, turn.exercise.correct, turn))
        tick(minute)
        val reset = TimeReset(book.profiles.revision, 0, start + minute + 5000)
        assertTrue(book.resetTime(reset, reset.issued, minute + 5000, 1))
        val result = tick(minute + 5000)
        assertEquals(renewal, result.renewAt)
        assertEquals(rules, result.rules)
        assertEquals(0L, result.used)
        assertEquals(0L, result.bonusUsed)
        assertEquals(minute, result.baseRemaining)
        assertEquals(115000L, result.bonusRemaining)
        assertEquals(175000L, result.remaining)
        assertEquals(1, result.completedSeries)
        book = ScreenLedger(prefs)
        assertFalse(book.resetTime(reset, start + 2 * minute, 2 * minute, 1))
        val resumed = tick(2 * minute)
        assertEquals(55_000L, resumed.used)
        assertEquals(5000L, resumed.baseRemaining)
        assertEquals(115000L, resumed.bonusRemaining)
        assertTrue(tick(4 * minute).locked)
        book.setAccess(DeviceAccess(1, true))
        val second = reset.copy(issued = start + 4 * minute)
        assertTrue(book.resetTime(second, second.issued, 4 * minute, 1))
        val blocked = tick(5 * minute)
        assertTrue(blocked.locked && blocked.access.blocked)
        assertEquals(0L, blocked.used)
        assertEquals(0L, blocked.bonusRemaining)
        assertEquals(minute, blocked.remaining)
        book.setAccess(DeviceAccess(2, false))
        assertFalse(tick(5 * minute).locked)
        assertTrue(tick(6 * minute).locked)
        assertFalse(tick(6 * minute).canEarn)
        tick(renewal - start)
        assertFalse(book.resetTime(second.copy(issued = renewal - 1), renewal + 100, renewal - start + 100, 1))
    }

    @Test fun plannedProfileReceivesTheFullSharedAllowanceAfterReset() {
        val book = ScreenLedger(preferences())
        val child = ChildProfile("a".repeat(32), "Léa", null, "", emptySet(), planned = true)
        book.installDirectory(ChildProfiles(children = listOf(child)))
        book.open(child, book.generation, 0, 1)
        val full = SharedBalance(child.id, credit = 30_000, remaining = 1440 * minute,
            minutes = 1440, renewal = start + 60 * minute)
        book.sample(start, 0, 1, true, shared = full)
        book.sample(start + 30_000, 30_000, 1, true, shared = full.spend(30_000))
        val restored = book.sample(start + 30_000, 30_000, 1, true, shared = full)
        assertEquals(full.remaining, restored.displayRemaining)
        assertEquals(full.renewal, restored.renewAt)
        assertEquals(0L, restored.used)
    }

    @Test fun encryptedResetTargetsOnlyTheConfirmedProfileAndRevision() {
        val book = ScreenLedger(preferences())
        book.replace(book.profiles.replace(listOf(first, second)), true)
        val link = FamilyLink.generate()
        val parent = FamilyLink.parse(link.code)
        val report = link.deviceState(mapOf("protected" to true, "time" to TimeRules().settings(),
            "profiles" to (book.profiles.report() + ("canResetTime" to true))))
        assertEquals(true, (parent.readDeviceState(report)["profiles"] as Map<*, *>)["canResetTime"])
        fun tick(t: Long, close: Boolean = false) = book.sample(start + t, t, 1, true, close)
        fun login(i: Int, t: Long) = book.open(book.profiles.children[i], book.generation, t, 1)
        login(0, 0)
        tick(0)
        tick(minute, true)
        login(1, minute)
        tick(minute)
        tick(3 * minute, true)
        val request = TimeReset(book.profiles.revision, 2, start + 3 * minute)
        assertEquals("ab000000000000000000000000000002", request.messageId)
        val token = parent.timeReset(request)
        val command = link.readTimeReset(token, request.issued)
        assertEquals(request, command)
        assertThrows(IllegalArgumentException::class.java) { FamilyLink.generate().readTimeReset(token, request.issued) }
        assertThrows(IllegalArgumentException::class.java) { link.readDeviceSettings(token) }
        assertThrows(IllegalArgumentException::class.java) { link.readTimeReset(token, request.issued - 301000) }
        assertFalse(book.resetTime(command.copy(slot = 0), request.issued, 3 * minute, 1))
        assertFalse(book.resetTime(command.copy(slot = 3), request.issued, 3 * minute, 1))
        assertFalse(book.resetTime(command.copy(revision = "0".repeat(32)), request.issued, 3 * minute, 1))
        assertTrue(book.resetTime(command, request.issued, 3 * minute, 1))
        assertTrue(tick(3 * minute).needsProfile)
        login(0, 3 * minute)
        assertEquals(29 * minute, tick(3 * minute).remaining)
        tick(3 * minute, true)
        login(1, 3 * minute)
        val reset = tick(3 * minute)
        assertEquals(0L, reset.used)
        assertEquals(40 * minute, reset.remaining)
    }

    @Test fun remoteBlockAndFailedAttemptsSurviveRestartAndDoNotStartTheClock() {
        val prefs = preferences()
        val book = ScreenLedger(prefs)
        book.replace(book.profiles.replace(listOf(first)), true)
        repeat(5) {
            assertThrows(IllegalStateException::class.java) { book.open(null, book.generation, 1_000, 1) }
        }
        val restored = ScreenLedger(prefs)
        assertThrows(IllegalStateException::class.java) { restored.attempts.checkDelay(20_000, 1) }
        assertThrows(IllegalStateException::class.java) { restored.attempts.checkDelay(22_000, 2) }
        restored.attempts.checkDelay(31_000, 1)
        restored.setAccess(DeviceAccess(1, true))
        assertThrows(IllegalStateException::class.java) {
            restored.open(restored.profiles.children.single(), restored.generation, 32_000, 1)
        }
        restored.setAccess(DeviceAccess(2, false))
        val waiting = restored.sample(start, 35_000, 1, true)
        assertTrue(waiting.needsProfile && waiting.locked)
        assertFalse(waiting.canEarn)
        assertEquals(0L, waiting.renewAt)
    }

    @Test fun bonusAndShuffleAreIsolatedAndAClosedProfileCannotAnswer() {
        val book = ScreenLedger(preferences())
        book.configure(TimeRules(minutes = 1, bonusMinutes = 4, questionsPerSeries = 1))
        book.replace(book.profiles.replace(listOf(first, second)), true)
        fun tick(t: Long, close: Boolean = false) = book.sample(start + t, t, 1, true, close)
        book.open(book.profiles.children[0], book.generation, 0, 1)
        tick(0)
        val expired = tick(minute)
        val turn = checkNotNull(expired.turn(testCatalog))
        val granted = expired.answer(turn.id, turn.exercise.correct, turn)
        book.saveAnswer(granted)
        assertTrue(tick(minute, true).needsProfile)
        assertThrows(IllegalStateException::class.java) { book.saveAnswer(granted) }
        book.open(book.profiles.children[1], book.generation, minute, 1)
        val sibling = tick(minute)
        assertEquals(0L, sibling.earned)
        assertEquals(0, book.position(sibling))
        assertThrows(IllegalStateException::class.java) { book.saveAnswer(granted) }
        tick(2 * minute, true)
        book.open(book.profiles.children[0], book.generation, 2 * minute, 1)
        val resumed = tick(2 * minute)
        assertEquals(4 * minute, resumed.remaining)
        assertEquals(1, book.position(resumed))
    }

    @Test fun oneSharedDayHasSeparateProgressBonusAndSeriesLimitOnEachDevice() {
        val rules = TimeRules(bonusMinutes = 1, questionsPerSeries = 2, seriesPerDay = 2)
        val prefs = preferences()
        var phone = ScreenLedger(prefs).apply { configure(rules) }
        val tablet = ScreenLedger(preferences()).apply { configure(rules) }
        val empty = SharedBalance("a".repeat(32), minutes = 30, renewal = start + 60 * minute)
        fun tick(book: ScreenLedger, t: Long, balance: SharedBalance = empty, active: Boolean = true) =
            book.sample(start + t, t, 1, active, shared = balance)
        fun correct(book: ScreenLedger, t: Long) {
            val budget = tick(book, t)
            val turn = checkNotNull(budget.turn(testCatalog))
            book.saveAnswer(budget.answer(turn.id, turn.exercise.correct, turn))
        }

        assertFalse(tick(phone, 0, SharedBalance(empty.id)).canEarn)
        assertFalse(tick(phone, 0, empty.copy(remaining = minute)).canEarn)
        correct(phone, 0)
        assertEquals(1, tick(phone, 0).successes)
        assertEquals(0, tick(tablet, 0).successes)
        phone = ScreenLedger(prefs)
        correct(phone, 0)
        val reward = tick(phone, 0)
        assertFalse(reward.locked)
        assertFalse(reward.needsLease)
        assertEquals(minute, reward.displayRemaining)
        assertEquals(0, tick(tablet, 0).completedSeries)
        assertTrue(tick(tablet, 0).canEarn)
        assertEquals(50_000, tick(phone, 10_000, active = false).remaining)
        phone = ScreenLedger(prefs)
        assertEquals(50_000, tick(phone, minute, SharedBalance(empty.id)).remaining)
        assertTrue(tick(phone, minute + 50_000).canEarn)
        repeat(2) { correct(phone, 2 * minute) }
        assertEquals(minute, tick(phone, 2 * minute).remaining)
        val finished = tick(phone, 3 * minute)
        assertTrue(finished.locked)
        assertFalse(finished.canEarn)
        assertEquals(2, finished.completedSeries)
        assertTrue(tick(tablet, 3 * minute).canEarn)
        assertFalse(tick(phone, 60 * minute, SharedBalance(empty.id)).canEarn)
        val tomorrow = tick(phone, 60 * minute, empty.copy(renewal = empty.renewal + 1440 * minute))
        assertEquals(0, tomorrow.completedSeries)
        assertEquals(0, tomorrow.earned)
        assertTrue(tomorrow.canEarn)
    }

    @Test fun changingSettingsAndBlockingAccessCannotResetOrSpendSharedDayRewards() {
        val book = ScreenLedger(preferences())
        val rules = TimeRules(bonusMinutes = 2, questionsPerSeries = 2)
        book.configure(rules)
        val group = SharedBalance("a".repeat(32), minutes = 30, renewal = start + 60 * minute)
        fun tick(t: Long, active: Boolean = true) = book.sample(start + t, t, 1, active, shared = group)
        fun answer() {
            val before = tick(0)
            val turn = checkNotNull(before.turn(testCatalog))
            book.saveAnswer(before.answer(turn.id, turn.exercise.correct, turn))
        }
        answer()
        book.configure(rules.copy(seriesPerDay = 3))
        assertEquals(1, tick(0).successes)
        book.configure(rules.copy(questionsPerSeries = 1))
        assertEquals(0, tick(0).successes)
        answer()
        tick(0)
        tick(10_000, active = false)
        book.setAccess(DeviceAccess(1, true))
        val blocked = tick(3 * minute)
        assertTrue(blocked.locked)
        assertFalse(blocked.needsLease)
        assertFalse(blocked.canEarn)
        book.setAccess(DeviceAccess(2, false))
        book.configure(rules.copy(bonusMinutes = 0))
        assertEquals(110_000, tick(4 * minute).remaining)
        assertEquals(1, tick(4 * minute).completedSeries)
        assertFalse(tick(6 * minute).canEarn)
        // Removing the shared plan restores the original standalone ledger.
        val local = book.sample(start + 6 * minute, 6 * minute, 1, true)
        assertEquals(0L, local.earned)
        assertEquals(30 * minute, local.remaining)
    }

    @Test fun punishmentPausesRunningBonusWithoutConsumingItOrCreditingAnExercise() {
        val book = ScreenLedger(preferences())
        book.configure(TimeRules(bonusMinutes = 2, questionsPerSeries = 1))
        val group = SharedBalance("a".repeat(32), minutes = 30, renewal = start + 60 * minute)
        val punished = group.copy(punishment = Punishment("b".repeat(32), 15, start, start + 15 * minute, 0, 0, 15))
        fun tick(t: Long, balance: SharedBalance) = book.sample(start + t, t, 1, true, shared = balance)
        val expired = tick(0, group)
        val turn = checkNotNull(expired.turn(testCatalog))
        book.saveAnswer(expired.answer(turn.id, turn.exercise.correct, turn))
        tick(0, group)
        assertTrue(tick(10_000, punished).locked)
        assertEquals(110_000L, tick(12 * minute, punished).remaining)
        val resumed = tick(15 * minute, group)
        assertEquals(110_000L, resumed.remaining)
        assertEquals(1, resumed.completedSeries)
        assertFalse(resumed.locked)
    }

    @Test fun profileBonusPausesOnLogoutAndNeverConsumesReturnedGroupTime() {
        val book = ScreenLedger(preferences())
        book.configure(TimeRules(minutes = 1, bonusMinutes = 2, questionsPerSeries = 1))
        book.replace(book.profiles.replace(listOf(first, second)), true)
        val empty = SharedBalance("a".repeat(32), minutes = 30, renewal = start + 60 * minute)
        fun tick(t: Long, balance: SharedBalance = empty, close: Boolean = false) =
            book.sample(start + t, t, 1, true, close, balance)
        book.open(book.profiles.children[0], book.generation, 0, 1)
        val expired = tick(0)
        val turn = checkNotNull(expired.turn(testCatalog))
        book.saveAnswer(expired.answer(turn.id, turn.exercise.correct, turn))
        tick(0)
        tick(10_000, close = true)
        book.open(book.profiles.children[1], book.generation, minute, 1)
        assertTrue(tick(minute).canEarn)
        tick(minute, close = true)
        book.open(book.profiles.children[0], book.generation, 2 * minute, 1)
        val returned = empty.copy(credit = 20_000, remaining = minute)
        val resumed = tick(2 * minute, returned)
        assertEquals(110_000, resumed.remaining)
        assertEquals(170_000, resumed.displayRemaining)
        assertFalse(resumed.needsLease)
        assertEquals(minute, tick(3 * minute, returned).baseRemaining)
        assertTrue(tick(4 * minute, returned).needsLease)
        assertEquals(20_000, tick(4 * minute, returned).remaining)
        assertEquals(0, tick(4 * minute, empty.copy(id = "b".repeat(32))).earned)
    }

    @Test fun appSwitchesPreserveGlobalBlocksAndSuspendNewAppsBeforeReleasingAny() {
        val actual = mutableMapOf(math to false, drawing to false, "global" to true)
        var temporary = emptySet<String>()
        val operations = mutableListOf<Boolean>()
        fun change(allowed: Set<String>?, rules: Map<String, Boolean> = emptyMap()) {
            ProfileApps(actual, temporary).apply(allowed, rules, { temporary = it }) { apps, blocked ->
                operations.add(blocked)
                apps.forEach { actual[it] = blocked }
                emptySet()
            }
        }
        change(setOf(math, "global"))
        assertEquals(setOf(drawing), temporary)
        assertEquals(true, actual["global"])
        assertFalse(ProfileApps(actual, temporary).globallyBlocked(drawing))
        actual["new"] = false
        operations.clear()
        change(setOf(drawing))
        assertEquals(listOf(true, false), operations)
        assertEquals(setOf(math, "new"), temporary)
        change(setOf(drawing), mapOf(math to true))
        change(setOf(math), mapOf(drawing to false))
        assertTrue(actual.getValue(math))
        assertTrue(actual.getValue(drawing))
        change(null)
        assertEquals(setOf(math, "global"), actual.filterValues { it }.keys)
        assertTrue(temporary.isEmpty())
    }

    @Test fun failedSuspensionDoesNotReleaseOtherApps() {
        val rules = ProfileApps(mapOf(math to false, drawing to true), setOf(drawing))
        assertThrows(IllegalStateException::class.java) {
            rules.apply(setOf(drawing), emptyMap(), {}) { _, blocked ->
                assertTrue(blocked)
                setOf(math)
            }
        }
    }

    @Test fun familyDirectoryIsSelectiveAndRestoresDormantLocalProfilesOnRemoval() {
        val prefs = preferences()
        val tablet = ScreenLedger(prefs)
        val local = tablet.profiles.replace(listOf(first))
        tablet.replace(local, true)
        val family = ChildProfiles().replace(listOf(first, second))
        fun assigned(vararg indexes: Int): ChildProfiles {
            val rows = org.json.JSONArray()
            val payload = org.json.JSONObject(family.encode())
            val source = payload.getJSONArray("children")
            for (index in indexes) rows.put(source.getJSONObject(index).put("planned", 1))
            payload.put("children", rows)
                .put("revision", java.util.UUID.randomUUID().toString().replace("-", ""))
            return ChildProfiles.fromShared(parseUpdateObject(payload.toString().toByteArray()))
        }
        val both = assigned(0, 1)
        tablet.installDirectory(both)
        assertTrue(tablet.familyManaged)
        assertTrue(tablet.needsProfile)
        assertFalse(tablet.directoryChanged(both))
        val phone = ScreenLedger(preferences())
        phone.installDirectory(assigned(0))
        val firstChild = tablet.profiles.identify("012345")!!
        assertEquals(firstChild.id, phone.profiles.identify("012345")!!.id)
        assertEquals(setOf(math), firstChild.appPolicy)
        assertTrue(firstChild.planned)
        assertNull(phone.profiles.identify("0011"))
        val sibling = tablet.profiles.identify("0011")!!
        assertEquals(setOf(drawing), sibling.appPolicy)
        assertEquals(setOf(math), tablet.profiles.catalogApps(firstChild.id))
        assertEquals(setOf(drawing), tablet.profiles.catalogApps(sibling.id))
        assertEquals(emptySet<String>(), phone.profiles.catalogApps(sibling.id))
        assertEquals(emptySet<String>(), tablet.profiles.catalogApps(null))
        val reboot = ScreenLedger(prefs)
        assertTrue(reboot.needsProfile && reboot.familyManaged)
        assertTrue(reboot.profiles.children.all { it.planned })
        reboot.installDirectory(assigned(1))
        assertEquals(emptySet<String>(), reboot.profiles.catalogApps(firstChild.id))
        assertNull(reboot.profiles.identify("012345"))
        assertEquals("Léo", reboot.profiles.identify("0011")!!.name)
        reboot.installDirectory(assigned())
        assertFalse(reboot.familyManaged)
        assertEquals(local.revision, reboot.profiles.revision)
        assertEquals(local.children.single().id, reboot.profiles.identify("012345")!!.id)
    }

    // Exercise the real key layout and editor boundaries without an Android runtime.
    private fun preferences(): SharedPreferences {
        val values = mutableMapOf<String, Any>()
        return Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, method, args ->
            when (method.name) {
                "getAll" -> values.toMap()
                "contains" -> args[0] in values
                "edit" -> {
                    val changes = mutableMapOf<String, Any?>()
                    Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences.Editor::class.java)) { editor, call, data ->
                        when (call.name) {
                            "commit", "apply" -> {
                                changes.forEach { (key, value) -> if (value == null) values.remove(key) else values[key] = value }
                                true
                            }
                            else -> {
                                changes[data[0] as String] = data.getOrNull(1)
                                editor
                            }
                        }
                    }
                }
                else -> values[args[0]] ?: args[1]
            }
        } as SharedPreferences
    }
}
