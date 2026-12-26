package org.familly.mdm

import javax.crypto.KeyGenerator
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class FamilyStorageTest {
    @get:Rule val folder = TemporaryFolder()
    private val file by lazy { folder.root.resolve("family.bin") }
    private val generator = KeyGenerator.getInstance("AES")
    private val key = generator.generateKey()
    private val storage by lazy { FamilyStorage(file) { key } }

    @Test fun encryptedRoundTripNewIvAndRemoval() {
        val json = """{"family":"un secret de famille","child":"Léa"}"""
        assertNull(storage.read())
        assertFalse(storage.enrolled)
        storage.write(json)
        val encrypted = file.readBytes()
        assertFalse(String(encrypted).contains("un secret de famille"))
        assertTrue(storage.enrolled)
        assertEquals(json, FamilyStorage(file) { create -> assertFalse(create); key }.read())
        storage.write(json)
        assertFalse(encrypted.contentEquals(file.readBytes()))
        assertEquals(json, storage.read())
        storage.write("")
        assertNull(storage.read())
        assertFalse(storage.enrolled)
        assertFalse(file.exists())
    }

    @Test fun utf8LimitAndFailedWriteProtectExistingData() {
        val json = "é".repeat(60_000)
        storage.write(json)
        assertThrows(IllegalArgumentException::class.java) {
            storage.write(json + "x") { error("Invalid data must not change relay settings") }
        }
        assertThrows(IllegalStateException::class.java) {
            FamilyStorage(file) { error("Unavailable") }.write("other")
        }
        assertEquals(json, storage.read())
    }

    @Test fun wrongKeyAndCorruptionNeverFallBackToEmptyFamily() {
        storage.write("secret")
        assertThrows(IllegalStateException::class.java) {
            FamilyStorage(file) { generator.generateKey() }.read()
        }
        val data = file.readBytes()
        data[0] = (data[0].toInt() xor 1).toByte()
        file.writeBytes(data)
        assertThrows(IllegalStateException::class.java) { storage.read() }
        assertTrue(storage.enrolled)
    }
}
