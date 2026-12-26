package org.familly.mdm

import android.Manifest
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ParentModeTest {
    @Test fun familyCameraIsAvailableDuringSetupAndInBothUnlockedRoles() {
        val camera = Manifest.permission.CAMERA
        val push = Manifest.permission.POST_NOTIFICATIONS
        assertTrue(canRequestPermission(camera, configured = false, unlocked = false, parent = false))
        assertFalse(canRequestPermission(push, configured = false, unlocked = false, parent = false))
        for (parent in listOf(false, true)) {
            assertTrue(canRequestPermission(camera, configured = true, unlocked = true, parent = parent))
            assertFalse(canRequestPermission(camera, configured = true, unlocked = false, parent = parent))
            assertFalse(canRequestPermission(push, configured = true, unlocked = false, parent = parent))
        }
        assertFalse(canRequestPermission(push, configured = true, unlocked = true, parent = false))
        assertTrue(canRequestPermission(push, configured = true, unlocked = true, parent = true))
    }

    @Test fun limitedModeCanBeCorrectedWithOrWithoutHistory() {
        checkParentMode(owner = false, linked = false, requests = emptyList())
        checkParentMode(false, false, listOf(mapOf("status" to "denied")))
    }

    @Test fun managedOrLinkedPhonesAndOpenRequestsRemainInChildMode() {
        assertThrows(IllegalStateException::class.java) {
            checkParentMode(owner = true, linked = false, requests = emptyList())
        }
        assertThrows(IllegalStateException::class.java) {
            checkParentMode(owner = false, linked = true, requests = emptyList())
        }
        for (status in listOf("pending", "installing")) {
            assertThrows(IllegalStateException::class.java) {
                checkParentMode(false, false, listOf(mapOf("status" to status)))
            }
        }
    }
}
