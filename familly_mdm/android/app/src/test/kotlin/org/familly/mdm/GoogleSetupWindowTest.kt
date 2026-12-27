package org.familly.mdm

import android.content.Intent
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class GoogleSetupWindowTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun onlyAnExplicitGoogleSessionHasAnAlarmDeadlineAndItCannotBeExtended() {
        val access = DeviceAccess()
        val session = ParentConfiguration(25_000L, access, googleSetup = true)
        assertNull(ParentConfiguration(25_000L, access).googleDeadline)
        val afterChecks = 35_000L
        assertEquals(325_000L, session.googleDeadline)
        assertEquals(session.googleDeadline, afterChecks + session.remaining(afterChecks, true, access))
        assertEquals(0L, session.remaining(325_000L, true, access))
        assertEquals(0L, session.remaining(afterChecks, false, access))
        assertEquals(0L, session.remaining(afterChecks, true, access.next(true, afterChecks)))
    }

    @Test fun unplugAndUnlockSignalsDoNotEndInteractiveSignIn() {
        for (signal in listOf(Intent.ACTION_SCREEN_ON, Intent.ACTION_USER_PRESENT, Intent.ACTION_POWER_DISCONNECTED)) {
            assertFalse(closeStoreOnSignal(signal, googleSetup = true))
            assertTrue(closeStoreOnSignal(signal, googleSetup = false))
        }
        assertFalse(closeStoreOnSignal(Intent.ACTION_POWER_CONNECTED, googleSetup = true))
        assertTrue(closeStoreOnSignal(Intent.ACTION_SHUTDOWN, googleSetup = false))
        assertTrue(closeStoreOnSignal(Intent.ACTION_SHUTDOWN, googleSetup = true))
        assertTrue(closeStoreOnSignal(Intent.ACTION_SCREEN_OFF, googleSetup = true))
        assertFalse(closeStoreOnSignal(Intent.ACTION_SCREEN_OFF, googleSetup = false))
    }

    @Test fun installerAndGoogleSetupCannotClaimTheSameWindow() {
        var google = false
        val gate = InstallationGate { google }
        var installs = 0
        assertTrue(gate.tryInstall {
            assertTrue(gate.busy)
            installs++
        })
        assertFalse(gate.busy)
        google = true
        assertFalse(gate.tryInstall { installs++ })
        assertEquals(1, installs)
        google = false
        assertThrows(IllegalStateException::class.java) {
            gate.tryInstall { error("Installation interrupted") }
        }
        assertFalse(gate.busy)
        assertTrue(gate.tryInstall { installs++ })
        assertEquals(2, installs)
    }

    @Test fun playAnswersDoNotStartAnInstallationDuringAccountSetup() {
        val store = PlayRequests(folder.root)
        val link = FamilyLink.generate()
        store.submitPlay("org.example.play")
        store.submitPlay("org.example.other")
        val answers = store.list().map {
            link.answer(link.readRequest(link.request(it)), it["packageName"] == "org.example.play")
        }
        repeat(2) {
            applyDecisions(link, answers, store.list()) { id, allowed ->
                assertTrue(store.transition(id, "pending", if (allowed) "approved" else "denied"))
            }
        }
        assertEquals(listOf("denied", "approved"), store.list().map { it["status"] })
        assertTrue(store.list().none { it.containsKey("playUntil") })
    }
}
