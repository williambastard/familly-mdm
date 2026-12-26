package org.familly.mdm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors

class ApkStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val store by lazy { ApkStore(folder.root) }

    private fun submit(name: String = "org.example.app"): String {
        store.submit({ "abc".byteInputStream() }) { mapOf("packageName" to name) }
        return store.list().first()["id"] as String
    }

    @Test fun preservesSnapshotAcrossInstancesAndDetectsContentChanges() {
        val id = submit()
        val restored = ApkStore(folder.root)
        val row = restored.list().single()
        assertEquals(3L, row["size"])
        assertEquals("pending", row["status"])
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", row["sha256"])
        val file = restored.verifiedFile(id)
        assertEquals("abc", file.readText())
        file.writeText("aBc")
        assertThrows(IllegalStateException::class.java) { store.verifiedFile(id) }
        assertThrows(IllegalStateException::class.java) { store.verifiedFile("../requests") }
    }

    @Test fun rejectedImportsDoNotRetainFilesOrReplaceRequests() {
        assertThrows(IllegalArgumentException::class.java) {
            store.submit({ "abc".byteInputStream() }) { throw IllegalArgumentException() }
        }
        assertThrows(IllegalArgumentException::class.java) {
            store.submit({ "".byteInputStream() }) { error("empty files must never be inspected") }
        }
        val first = submit()
        assertThrows(IllegalArgumentException::class.java) { submit() }
        assertEquals(first, store.list().single()["id"])
        assertEquals(1, folder.root.listFiles()!!.count { it.extension == "apk" })
    }

    @Test fun apkFromSharedListingMustMatchAndGetsItsOwnApproval() {
        val name = "org.example.game"
        assertThrows(IllegalArgumentException::class.java) {
            store.submit({ "abc".byteInputStream() }, name) { mapOf("packageName" to "org.other.app") }
        }
        assertTrue(store.list().isEmpty())
        assertTrue(folder.root.listFiles()!!.none { it.extension == "apk" })
        store.submit({ "abc".byteInputStream() }, name) { mapOf("packageName" to name) }
        val row = store.list().single()
        assertEquals("pending", row["status"])
        assertFalse(row["sha256"] == PlayStore.digest(name))
        assertTrue(store.verifiedFile(row["id"] as String).exists())
    }

    @Test fun backgroundAnswersInstallOnlyTheApprovedApkAndConsumeEachDecisionOnce() {
        val link = FamilyLink.generate()
        val apk = submit()
        val other = submit("org.example.other")
        store.submitPlay("org.example.game")
        val play = store.list().first()["id"] as String
        val answers = store.list().map {
            link.answer(link.readRequest(link.request(it)), it["id"] != other)
        }
        val applied = mutableListOf<String>()
        repeat(2) {
            applyDecisions(link, listOf("invalid") + answers + answers, store.list()) { id, approve ->
                applied.add(id)
                val next = when {
                    !approve -> "denied"
                    id == play -> "approved"
                    else -> {
                        assertEquals("abc", store.verifiedFile(id).readText())
                        "installing"
                    }
                }
                assertTrue(store.transition(id, "pending", next))
            }
        }
        assertEquals(listOf(play, other, apk), applied)
        assertEquals(listOf("approved", "denied", "installing"), store.list().map { it["status"] })
    }

    @Test fun invalidatedApkDoesNotBlockAnotherApproval() {
        val link = FamilyLink.generate()
        val good = submit()
        val bad = submit("org.example.other")
        val answers = store.list().map { link.answer(link.readRequest(link.request(it)), true) }
        store.verifiedFile(bad).writeText("xyz")
        assertThrows(IllegalStateException::class.java) {
            applyDecisions(link, answers, store.list()) { id, _ ->
                store.verifiedFile(id)
                assertTrue(store.transition(id, "pending", "installing"))
            }
        }
        assertEquals("installing", store.list().first { it["id"] == good }["status"])
    }

    @Test fun aDecisionConsumesTheRequestAndClearingHistoryKeepsPendingRequests() {
        val id = submit()
        val file = store.verifiedFile(id)
        assertFalse(store.transition(id, "pending", "installed"))
        assertTrue(store.transition(id, "pending", "installing"))
        assertFalse(store.transition(id, "pending", "denied"))
        assertThrows(IllegalStateException::class.java) { store.verifiedFile(id) }
        assertTrue(store.transition(id, "installing", "installed"))
        assertFalse(file.exists())
        assertFalse(store.transition(id, "installed", "pending"))
        val nextId = submit()
        store.clearHistory()
        assertEquals(nextId, store.list().single()["id"])
        assertTrue(store.verifiedFile(nextId).exists())
    }

    @Test fun concurrentDecisionsHaveOnlyOneWinner() {
        val id = submit()
        val start = CountDownLatch(1)
        val executor = Executors.newFixedThreadPool(2)
        try {
            val decisions = listOf("denied", "installing").map { status ->
                executor.submit<Boolean> {
                    start.await()
                    ApkStore(folder.root).transition(id, "pending", status)
                }
            }
            start.countDown()
            assertEquals(1, decisions.count { it.get() })
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun pendingCapacityIsFreedOnDenial() {
        val ids = List(8) { submit("org.example.app$it") }
        assertThrows(IllegalStateException::class.java) { submit() }
        val file = store.verifiedFile(ids.first())
        assertTrue(store.transition(ids.first(), "pending", "denied"))
        assertFalse(file.exists())
        submit()
        assertEquals(8, store.list().count { it["status"] == "pending" })
    }
}
