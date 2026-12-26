package org.familly.mdm

import org.junit.Assert.assertEquals
import org.junit.Test

class ParentConfigurationTest {
    private val start = 25_000L
    private val block = DeviceAccess(42, true)
    private val configuration = ParentConfiguration(start, block)

    @Test fun anExistingBlockCanBePausedForAtMostFiveMinutes() {
        assertEquals(300_000L, configuration.remaining(start, true, block))
        assertEquals(1L, configuration.remaining(start + 299_999L, true, block))
        assertEquals(0L, configuration.remaining(start + 300_000L, true, block))
        assertEquals(0L, configuration.remaining(start - 1, true, block))
    }

    @Test fun screenOffOrAnotherBlockEndsTheExceptionEvenWhenAlreadyBlocked() {
        assertEquals(0L, configuration.remaining(start + 1, false, block))
        assertEquals(0L, configuration.remaining(start + 1, true, block.next(true, 43)))
        val unblocked = ParentConfiguration(start, DeviceAccess())
        assertEquals(0L, unblocked.remaining(start + 1, true, block))
    }

    @Test fun releasingRemoteAccessDoesNotExtendConfiguration() {
        assertEquals(240_000L, configuration.remaining(start + 60_000L, true, block.next(false, 43)))
    }
}
