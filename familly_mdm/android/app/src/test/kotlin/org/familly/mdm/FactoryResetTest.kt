package org.familly.mdm

import org.junit.Assert.*
import org.junit.Test

class FactoryResetTest {
    private val child = FamilyLink.generate()
    private val parent = FamilyLink.parse(child.code)
    private val now = 1_800_000_000_000L
    private val nonce = FamilyLink.newResetNonce()
    private val command = parent.factoryReset(nonce, now)

    @Test fun capabilityOnlyComesFromAnAuthenticatedManagedDeviceReport() {
        val settings = mapOf("protected" to true, "time" to mapOf(
            "minutes" to 30, "numbers" to emptyList<String>(), "level" to 0,
            "bonus" to 0, "repeat" to false))
        fun report(extra: Map<String, Any>) =
            parent.readDeviceState(child.deviceState(settings + extra))["resetNonce"]
        assertNull(report(emptyMap()))
        assertNull(report(mapOf("resetNonce" to "invalid")))
        assertNull(report(mapOf("resetNonce" to nonce, "platform" to "ios")))
        assertNull(report(mapOf("resetNonce" to nonce, "managedTarget" to "a".repeat(64))))
        assertEquals(nonce, report(mapOf("resetNonce" to nonce)))
        assertThrows(IllegalArgumentException::class.java) { parent.factoryReset("") }
        assertTrue(FamilyLink.RESET_SLOT.matches(Regex("[0-9a-f]{32}")))
        assertNotEquals('4', FamilyLink.RESET_SLOT[12])
    }

    @Test fun acceptsTheCryptoKitEnvelopeProducedByParentInbox() {
        val phone = FamilyLink.parse("0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
        val message = "F1.be45cb2605bf36bebde684841a28f0fd." +
            "JpyxbWLExYxjKst-qt9jfq_xucEej4rn7k5o72Aaax8zpRR2bs5qkh4TCwQAx6X8" +
            "NCIKNgdf0PWAZjkf4udgQu29ZnLNmxy6WvlKf7aOvgVVYAF3vZBr-OHrBYB4-gs"
        assertTrue(phone.consumeFactoryReset(listOf(message), "1f".repeat(16), now) { true })
    }

    @Test fun onlyThisPairAndThisUseCanTriggerTheAction() {
        val wrong = listOf("invalid", command.dropLast(12) + "aaaaaaaaaaaa",
            parent.deviceAccess(DeviceAccess(now, true)), parent.factoryReset(FamilyLink.newResetNonce(), now),
            parent.deviceState(mapOf("nonce" to nonce, "issued" to now)),
            FamilyLink.generate().factoryReset(nonce, now))
        assertFalse(child.consumeFactoryReset(wrong, nonce, now) { error("Unexpected consumption") })
        var stored: String? = nonce
        var writes = 0
        fun consume() = child.consumeFactoryReset(wrong + command + command, stored, now) {
            writes++
            stored = null
            true
        }
        assertTrue(consume())
        assertFalse(consume())
        stored = FamilyLink.newResetNonce()
        assertFalse(consume())
        assertEquals(1, writes)
    }

    @Test fun failedStorageAndExpiredOrFutureCommandsCannotAuthorizeAReset() {
        assertThrows(IllegalStateException::class.java) {
            child.consumeFactoryReset(listOf(command), nonce, now) { false }
        }
        for (elapsed in listOf(-10_001L, 300_000L, 86_400_000L)) {
            var consumed = false
            assertFalse(child.consumeFactoryReset(listOf(command), nonce, now + elapsed) {
                consumed = true
                true
            })
            assertTrue(consumed)
        }
        assertTrue(child.consumeFactoryReset(listOf(command), nonce, now + 299_999) { true })
    }
}
