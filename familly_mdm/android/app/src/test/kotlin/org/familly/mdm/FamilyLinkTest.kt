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
