package org.familly.mdm

import java.io.IOException
import java.util.UUID
import javax.crypto.KeyGenerator
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ArchiveRemovalTest {
    @get:Rule val folder = TemporaryFolder()
    private val key = KeyGenerator.getInstance("AES").generateKey()
    private val name = "org.example.game"
    private val id = UUID.randomUUID().toString()
    private val endpoint = ArchiveEndpoint("https://relay.example", "a".repeat(32), ByteArray(32), 100)
    private fun receipts() = ArchiveReceipts(folder.root) { file -> FamilyStorage(file) { key } }

    @Test fun offlineRetrySurvivesProcessRestartWithOriginalDateAndOrigin() {
        receipts().remember(name, id, endpoint) { "Familly private-credential" }
        assertEquals(setOf(id), receipts().queue(name, 123))
        assertTrue(receipts().queue(name, 234).isEmpty())
        assertFalse(receipts().contains(name))
        val queued = folder.root.listFiles()!!.single()
        assertFalse(queued.readText().contains("private-credential"))
        assertFalse(queued.name.contains(name))
        receipts().drain { _, _ -> throw IOException("offline") }
        receipts().clearActive()
        assertTrue(receipts().hasPending(endpoint.slot))
        assertEquals(setOf(id), receipts().pendingIds())
        val sent = mutableListOf<Long>()
        receipts().drain { text, removed ->
            val proof = JSONObject(text)
            assertFalse(proof.has("archiveKey"))
            assertEquals("https://relay.example", proof.getString("server"))
            assertEquals("Familly private-credential", proof.getString("authorization"))
            assertEquals(100L, proof.getLong("issued"))
            sent.add(removed)
        }
        assertEquals(listOf(123L), sent)
        assertFalse(receipts().hasPending())
        assertFalse(queued.exists())
    }

    @Test fun deleteAllOriginsOfOnePackageAndPreserveNewGrantAndOtherPackages() {
        val receipts = receipts()
        val signed = ArchiveEndpoint("https://relay.example", "a".repeat(32), ByteArray(32) { 1 }, 110)
        val second = UUID.randomUUID().toString()
        val renewed = UUID.randomUUID().toString()
        receipts.remember(name, id, endpoint) { "one" }
        receipts.remember(name, second, signed) { "two" }
        receipts.remember("org.example.other", UUID.randomUUID().toString(), signed) { "other" }
        assertEquals(setOf(id, second), receipts.queue(name, 123))
        receipts.remember(name, renewed, endpoint) { "new" }
        receipts.forget(name, id)
        val sent = mutableSetOf<String>()
        receipts.drain { text, _ -> sent.add(JSONObject(text).getString("authorization")) }
        assertEquals(setOf("one", "two"), sent)
        assertTrue(receipts.contains("org.example.other"))
        assertEquals(setOf(renewed), receipts.queue(name, 500))
    }

    @Test fun peerRevocationForgetsOnlyThatGrantAndNeverSchedulesAnotherDeletion() {
        val receipts = receipts()
        receipts.remember(name, id, endpoint) { "first" }
        receipts.forget(name, id)
        assertFalse(receipts.contains(name))
        assertTrue(receipts.queue(name, 123).isEmpty())
        assertFalse(receipts.hasPending())
    }

    @Test fun endpointRejectsMissingApprovalAndUnsafeOrigins() {
        for (server in listOf("http://example.org", "https://user@example.org", "https://example.org?q=1")) {
            assertThrows(IllegalArgumentException::class.java) {
                ArchiveEndpoint(server, "a".repeat(32), ByteArray(32), 100)
            }
        }
        assertThrows(IllegalArgumentException::class.java) {
            ArchiveEndpoint("https://example.org", "a".repeat(32), ByteArray(32), 0)
        }
    }
}
