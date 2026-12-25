package org.familly.mdm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class TimeoutCallsTest {
    private val allowed = listOf("0612345678", "+442079460000")

    @Test fun normalizePreservesCountryAndTrunkPrefixes() {
        assertEquals(allowed, TimeoutCalls.normalize(listOf(
            " 06 12 34 56 78", "06.12.34.56.78", "", "  ",
            "+44 (20) 7946-0000", "+44\u202f20\u00a07946 0000",
        )))
        assertEquals(emptyList<String>(), TimeoutCalls.normalize(emptyList()))
    }

    @Test fun rejectServiceCodesPostDialSequencesAndMalformedNumbers() {
        for (invalid in listOf(
            "*21*0612345678#", "0612345678,123", "0612345678;999", "06p12345678",
            "tel:0612345678", "0612345678@host", "0612345678%23", "0612345678\n999",
            "+0123456789", "+33+612345678", "1234567890123456", "12", "...", "+", "１２３",
        )) {
            assertThrows(IllegalArgumentException::class.java) {
                TimeoutCalls.normalize(allowed + invalid)
            }
            assertThrows(IllegalArgumentException::class.java) {
                TimeoutCalls.approvedNumber(invalid, allowed)
            }
        }
    }

    @Test fun childCanOnlyPlaceExactlyTheApprovedNumber() {
        assertEquals("0612345678", TimeoutCalls.approvedNumber("06 12 34 56 78", allowed))
        assertEquals("+442079460000", TimeoutCalls.approvedNumber("+44 20 7946 0000", allowed))
        for (other in listOf("", "0612345679", "00612345678", "2079460000", "+33612345678")) {
            assertThrows(IllegalArgumentException::class.java) {
                TimeoutCalls.approvedNumber(other, allowed)
            }
        }
    }

    @Test fun telecomMatchesOnlyExactOrConvertedParentNumbers() {
        fun permits(number: String) = TimeoutCalls.permits("tel", number, allowed) {
            if (it == "0612345678") "+33612345678" else null
        }
        assertTrue(permits("0612345678"))
        assertTrue(permits("+33612345678"))
        assertTrue(permits("+442079460000"))
        assertFalse(permits("+44612345678"))
        assertFalse(permits("0612345678#"))
        assertFalse(permits("2079460000"))
        assertFalse(TimeoutCalls.permits("sip", "0612345678", allowed) { null })
        assertFalse(TimeoutCalls.permits("tel", null, allowed) { null })
    }

    @Test fun emptyListBlocksButOutsideTimeoutCallsStayUnchanged() {
        assertFalse(TimeoutCalls.permits("tel", "0612345678", emptyList()) { null })
        assertTrue(TimeoutCalls.permits("tel", "0612345678", null) { null })
        assertTrue(TimeoutCalls.permits("sip", "caller@example.org", null) { null })
    }
}
