package org.familly.mdm

import org.junit.Assert.*
import org.junit.Test

class FamilyImportTest {
    private val a = FamilyLink.generate()
    private val b = FamilyLink.generate()
    private fun device(link: FamilyLink) = mapOf(
        "code" to link.code.uppercase(), "channel" to link.channel, "name" to " Téléphone ",
    )

    @Test fun importsCanonicalCodesAndKeepsUnlistedChildren() {
        val plan = FamilyImport(setOf(a.channel), listOf(device(b) + ("platform" to "ios")), emptyList<String>())
        val child = plan.additions.single()
        assertTrue(plan.removals.isEmpty())
        assertEquals(b.code, child.link.code)
        assertTrue(child.link.code.matches(Regex("[0-9a-f]{4}(-[0-9a-f]{4}){8}")))
        assertEquals("ios", child.platform)
        assertEquals("Téléphone", child.name)
    }

    @Test fun onlyExplicitRemovalsCanFreeOneOfTenSlots() {
        val existing = List(9) { FamilyLink.generate().channel }.toSet() + a.channel
        val devices = listOf(device(b))
        assertThrows(IllegalArgumentException::class.java) {
            FamilyImport(existing, devices, emptyList<String>())
        }
        val plan = FamilyImport(existing, devices, listOf(a.channel, FamilyLink.generate().channel))
        assertEquals(setOf(a.channel), plan.removals)
        assertNull(plan.additions.single().platform)
        val repeat = FamilyImport(existing - a.channel + b.channel, devices, listOf(a.channel))
        assertTrue(repeat.removals.isEmpty())
    }

    @Test fun invalidBatchFailsBeforeChangingAnyPhones() {
        for (invalid in listOf(
            device(a), device(b) + ("channel" to a.channel), device(b) + ("code" to "invalid"),
            device(b) + ("name" to " "), device(b) + ("platform" to "unknown")
        )) {
            assertThrows(IllegalArgumentException::class.java) {
                FamilyImport(emptySet(), listOf(device(a), invalid), emptyList<String>())
            }
        }
        for (invalid in listOf("local", "wrong", a.channel)) {
            assertThrows(IllegalArgumentException::class.java) {
                FamilyImport(setOf(a.channel), listOf(device(a)), listOf(invalid))
            }
        }
    }
}
