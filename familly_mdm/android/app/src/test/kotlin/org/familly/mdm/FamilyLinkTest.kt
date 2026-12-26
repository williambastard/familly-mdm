package org.familly.mdm

import org.junit.Assert.*
import org.junit.Test

class FamilyLinkTest {
    private val child = FamilyLink.generate()
    private val parent = FamilyLink.parse(child.code.uppercase())
    private val row = mapOf("id" to "a", "sha256" to "digest", "status" to "pending", "label" to "App")
    private val request = child.request(row)
    private val now = 1_800_000_000_000L
    private fun answer(allowed: Boolean) = parent.answer(parent.readRequest(request), allowed, now)

    @Test fun deviceAccessIsPerPhoneAndReceiptsCannotActAsCommands() {
        val held = DeviceAccess(now, true)
        val released = held.next(false, now)
        val block = parent.deviceAccess(held)
        val release = parent.deviceAccess(released)
        val receipt = child.deviceAccess(held, receipt = true)
        assertTrue(Regex("[0-9a-f]{32}").matches(DeviceAccess.MESSAGE_ID))
        assertEquals(held, child.latestAccess(listOf(block)))
        assertEquals(released, child.latestAccess(listOf(release, "invalid", block, answer(true))))
        assertEquals(held, parent.latestAccess(listOf(block, receipt, release), receipt = true))
        assertNull(child.latestAccess(listOf(receipt, request, parent.appPolicy(emptyMap(), now))))
        assertNull(FamilyLink.generate().latestAccess(listOf(block)))
        assertNull(child.latestAccess(listOf(release.dropLast(12) + "aaaaaaaaaaaa")))
        assertThrows(IllegalArgumentException::class.java) { parent.deviceAccess(DeviceAccess()) }
    }

    @Test fun acceptsBothDecisionsForThePairedPhone() {
        for (allowed in listOf(true, false)) {
            assertEquals("a" to allowed, child.readAnswer(answer(allowed), listOf(row), now))
        }
        assertNotEquals(request, child.request(row))
    }

    @Test fun rejectsReplaysSubstitutionAndExpiry() {
        val token = answer(true)
        for (changed in listOf("id" to "b", "sha256" to "another", "status" to "denied")) {
            assertThrows(IllegalArgumentException::class.java) {
                child.readAnswer(token, listOf(row + changed), now)
            }
        }
        for (offset in listOf(-600_000L, 8L * 86_400_000L)) {
            assertThrows(IllegalArgumentException::class.java) {
                child.readAnswer(token, listOf(row), now + offset)
            }
        }
    }

    @Test fun rejectsWrongPhoneTamperingAndRoleConfusion() {
        val token = answer(true)
        assertThrows(IllegalArgumentException::class.java) {
            FamilyLink.generate().readAnswer(token, listOf(row), now)
        }
        assertThrows(IllegalArgumentException::class.java) {
            child.readAnswer(token.dropLast(10) + "aaaaaaaaaa", listOf(row), now)
        }
        assertThrows(IllegalArgumentException::class.java) { parent.readRequest(token) }
        assertThrows(IllegalArgumentException::class.java) { child.readAnswer(request, listOf(row), now) }
        assertThrows(IllegalArgumentException::class.java) { FamilyLink.parse(child.code.dropLast(1)) }
    }
}
