package org.familly.mdm

import org.junit.Assert.assertThrows
import org.junit.Test

class ParentModeTest {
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
