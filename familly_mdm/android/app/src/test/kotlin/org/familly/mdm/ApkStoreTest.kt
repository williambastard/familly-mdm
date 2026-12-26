package org.familly.mdm

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors

class ApkStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val store by lazy { ApkStore(folder.root) }

    private fun submit(name: String = "org.example.app"): String {
        store.submit({ "abc".byteInputStream() }) { mapOf("packageName" to name) }
        return store.list().first()["id"] as String
    }

    private fun listing(name: String, issued: Long) = GroupListing(
        UUID.randomUUID().toString(), "play", name, PlayStore.digest(name), issued, null,
    )

    private fun archive(name: String, issued: Long) = mapOf(
        "id" to UUID.randomUUID().toString(), "packageName" to name, "label" to name,
        "archiveGroup" to "true", "createdAt" to issued, "sha256" to "a".repeat(64),
        "signerSha256" to "b".repeat(64), "version" to "1", "size" to 3L,
    )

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

    @Test fun uninstallRevokesPrivateApksAndLateAnswersButAllowsANewRequest() {
        val name = "org.example.app"
        val other = submit("org.example.other")
        for (status in listOf("pending", "installing")) {
            val id = submit(name)
            val file = store.verifiedFile(id)
            if (status == "installing") assertTrue(store.transition(id, "pending", status, automatic = true))
            store.withdraw(name)
            assertFalse(file.exists())
            assertThrows(IllegalStateException::class.java) { store.verifiedFile(id) }
            assertFalse(store.transition(id, "pending", "installing"))
            assertFalse(store.transition(id, "installing", "installed"))
            assertThrows(IllegalStateException::class.java) {
                store.commitInstalling(id) { throw AssertionError("A withdrawn session must not be committed") }
            }
            val row = ApkStore(folder.root).list().first()
            assertEquals("withdrawn", row["status"])
            assertEquals("true", row["withdrawn"])
            assertTrue(row["message"].toString().contains("nouvel accord"))
        }
        val fresh = submit(name)
        store.clearHistory()
        assertEquals(listOf(fresh, other), store.list().map { it["id"] })
        assertTrue(store.verifiedFile(other).exists())
        assertTrue(store.transition(fresh, "pending", "installing"))
        var committed = false
        store.commitInstalling(fresh) { committed = true }
        assertTrue(committed)
    }

    @Test fun uninstallClosesPlayWindowAndRevokesAllEarlierDecisionsAndPendingRequests() {
        val name = "org.example.app"
        val installed = listing(name, 100)
        val approved = listing(name, 200)
        assertTrue(store.acceptGroup(installed))
        assertTrue(store.markPlayInstalled(name))
        assertTrue(store.acceptGroup(approved))
        store.startPlayWindow(approved.id, "1:123", "missing")
        store.submitPlay(name)
        val pending = store.list().first()["id"] as String
        store.withdraw(name)

        assertTrue(store.list().all {
            it["status"] == "withdrawn" && it["withdrawn"] == "true" &&
                "playUntil" !in it && "playFor" !in it
        })
        assertFalse(store.markPlayInstalled(name))
        assertFalse(store.transition(pending, "pending", "approved"))
        assertFalse(store.transition(approved.id, "approved", "installed"))
        assertThrows(IllegalStateException::class.java) { store.startPlayWindow(approved.id, "1:456", "missing") }
        store.submitPlay(name)
        val fresh = store.list().first()["id"] as String
        assertTrue(store.transition(fresh, "pending", "approved"))
        store.startPlayWindow(fresh, "1:789", "missing")
        assertTrue(store.markPlayInstalled(name))
    }

    @Test fun uninstallCutoffSurvivesHistoryClearingAndOutOfOrderGroupDeliveries() {
        val name = "org.example.app"
        store.withdraw(name, 200)
        store.withdraw(name, 100)
        store.clearHistory()
        val restored = ApkStore(folder.root)
        assertFalse(restored.acceptGroup(listing(name, 200)))
        restored.acceptArchive(archive(name, 199))
        assertTrue(restored.list().isEmpty())
        assertTrue(restored.acceptGroup(listing(name, 201)))
        restored.withdraw(name, 199)
        assertEquals("approved", restored.list().single()["status"])
        restored.clearHistory()
        restored.acceptArchive(archive(name, 200))
        assertTrue(restored.list().isEmpty())
        restored.acceptArchive(archive(name, 202))
        assertEquals("approved", restored.list().single()["status"])
        assertTrue(restored.acceptGroup(listing("org.example.other", 100)))
    }

    @Test fun oldFlaggedApprovalCannotBeReactivatedOrReplayedAfterAnUpgrade() {
        val name = "org.example.app"
        val old = listing(name, 100)
        val row = old.row() + mapOf(
            "status" to "approved", "withdrawn" to "true", "playUntil" to "1:123", "playFor" to "missing",
        )
        folder.root.resolve("requests.json").writeText(JSONArray(listOf(row)).toString())
        val restored = store.list().single()
        assertEquals("withdrawn", restored["status"])
        assertFalse("playUntil" in restored)
        assertFalse(store.markPlayInstalled(name))
        store.clearHistory()
        assertFalse(ApkStore(folder.root).acceptGroup(old))
        assertTrue(store.acceptGroup(listing(name, 101)))
    }

    @Test fun remoteBackupRemovalOnlyRevokesTheNamedGrantEvenAfterClearingHistory() {
        val name = "org.example.app"
        val older = listing(name, 100)
        val current = listing(name, 200)
        assertTrue(store.acceptGroup(older))
        assertTrue(store.acceptGroup(current))
        store.startPlayWindow(current.id, "1:123", "missing")
        store.withdrawGrant(current.id)
        assertEquals(listOf("withdrawn", "approved"), store.list().map { it["status"] })
        assertFalse(store.markPlayInstalled(name))
        assertThrows(IllegalStateException::class.java) { store.startPlayWindow(current.id, "1:456", "missing") }
        store.clearHistory()

        val restored = ApkStore(folder.root)
        assertFalse(restored.acceptGroup(current))
        val apk = archive(name, 150)
        restored.acceptArchive(apk)
        val id = apk["id"] as String
        assertTrue(restored.transition(id, "approved", "installed"))
        restored.withdrawGrant(id)
        val row = restored.list().single()
        assertEquals("withdrawn", row["status"])
        assertFalse(row["message"].toString().contains("désinstallée"))
        restored.clearHistory()
        restored.acceptArchive(apk)
        assertTrue(restored.list().isEmpty())
        assertTrue(restored.acceptGroup(listing(name, 300)))
    }

    @Test fun uninstallAndRemoteRemovalLeaveSupervisionAndManagedPlayAlone() {
        val managed = listing("org.example.app", 100).copy(target = "a".repeat(64))
        assertTrue(store.acceptGroup(managed))
        store.acceptSupervision(GoogleSupervision.HELPER, available = false, requested = true)
        for (row in store.list()) {
            store.withdraw(row["packageName"] as String)
            store.withdrawGrant(row["id"] as String)
        }
        assertTrue(store.list().all { it["status"] == "approved" && "withdrawn" !in it })
        assertTrue(store.transition(managed.id, "approved", "installed"))
    }
}
