package org.familly.mdm

import org.junit.Assert.*
import org.junit.Test

class AutomaticUpdatesTest {
    private val defaults = AutomaticUpdates()
    private val blocked = defaults.next(false, 10)

    @Test fun storesNeedAnIdleChargingManagedPhoneAndParentalPermission() {
        assertTrue(defaults.allowed)
        assertTrue(defaults.permitsStoreUpdates(protected = true, interactive = false, charging = true))
        assertFalse(defaults.permitsStoreUpdates(true, true, true))
        assertFalse(defaults.permitsStoreUpdates(true, false, false))
        assertFalse(defaults.permitsStoreUpdates(false, false, true))
        assertFalse(blocked.permitsStoreUpdates(true, false, true))
        assertTrue(blocked.next(true, 9).permitsStoreUpdates(true, false, true))
    }

    @Test fun onlyNewerVersionsOfTheSameInstalledPackageWithAllCurrentSignersQualify() {
        for (name in listOf("com.google.android.gm", "com.google.android.gms",
            "com.android.vending", "com.android.chrome", "org.example.game")) {
            val installed = UpdateIdentity(name, 7, setOf("first", "second"))
            val newer = installed.copy(version = 8)
            assertTrue(defaults.permitsApk(installed, newer))
            assertFalse(blocked.permitsApk(installed, newer))
            assertFalse(defaults.permitsApk(null, newer))
            assertFalse(defaults.permitsApk(installed, newer.copy(name = "com.google.new")))
            assertFalse(defaults.permitsApk(installed, newer.copy(signers = setOf("first"))))
            assertFalse(defaults.permitsApk(installed, newer.copy(signers = setOf("other"))))
            assertFalse(defaults.permitsApk(installed, installed))
            assertFalse(defaults.permitsApk(newer, installed))
            assertFalse(defaults.permitsApk(installed.copy(signers = emptySet()), newer.copy(signers = emptySet())))
        }
    }

    @Test fun onlyTheLatestPairedCommandCanChangeUpdates() {
        val child = FamilyLink.generate()
        val parent = FamilyLink.parse(child.code)
        val allow = blocked.next(true, 10)
        assertEquals(11L, allow.version)
        val deny = parent.automaticUpdates(blocked)
        assertEquals(blocked, child.latestUpdates(listOf(deny)))
        assertNull(FamilyLink.generate().latestUpdates(listOf(deny)))
        assertNull(child.latestUpdates(listOf(deny.dropLast(10), parent.appPolicy(emptyMap(), 30))))
        assertEquals(allow, child.latestUpdates(listOf(parent.automaticUpdates(allow), deny)))
        assertThrows(IllegalArgumentException::class.java) { parent.automaticUpdates(defaults) }
        assertTrue(Regex("[0-9a-f]{32}").matches(AutomaticUpdates.MESSAGE_ID))
    }

    @Test fun olderReportsDefaultToAllowedAndCannotActAsCommands() {
        val link = FamilyLink.generate()
        val time = mapOf("minutes" to 10, "numbers" to emptyList<String>(), "level" to 1,
            "bonus" to 0, "repeat" to false)
        val settings = mapOf("time" to time, "protected" to true)
        val old = link.readDeviceState(link.deviceState(settings))
        assertEquals(true, old["autoUpdates"])
        assertEquals(0L, old["autoUpdatesVersion"])
        val token = link.deviceState(settings + mapOf("autoUpdates" to false, "autoUpdatesVersion" to 20L))
        val report = link.readDeviceState(token)
        assertEquals(false, report["autoUpdates"])
        assertEquals(20L, report["autoUpdatesVersion"])
        assertNull(link.latestUpdates(listOf(token)))
    }
}
