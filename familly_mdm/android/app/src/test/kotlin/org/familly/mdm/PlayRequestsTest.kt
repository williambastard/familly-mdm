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

class PlayRequestsTest {
    @get:Rule val folder = TemporaryFolder()
    private val store by lazy { PlayRequests(folder.root) }

    private fun submit(name: String = "org.example.app"): String {
        store.submitPlay(name)
        return store.list().first()["id"] as String
    }

    private fun listing(name: String, issued: Long) = GroupListing(
        UUID.randomUUID().toString(), "play", name, PlayStore.digest(name), issued, null,
    )

    @Test fun fileRequestsDoNotBlockNewStoreRequestsAfterUpgrade() {
        val name = "org.example.game"
        val id = UUID.randomUUID().toString()
        val legacy = mapOf("id" to id, "status" to "pending", "packageName" to name,
            "createdAt" to 123L, "size" to 3L, "sha256" to "a".repeat(64), "apkOrigin" to "legacy")
        folder.root.resolve("requests.json").writeText(JSONArray(listOf(legacy)).toString())
        assertTrue(store.list().isEmpty())
        assertFalse(store.transition(id, "pending", "approved"))
        val fresh = submit(name)
        assertTrue(store.transition(fresh, "pending", "approved"))
        assertEquals("play", store.list().single()["source"])
    }

    @Test fun repeatedResponsesAndDifferentAppsNeverExtendTheSameWindow() {
        val first = submit()
        assertTrue(store.transition(first, "pending", "approved"))
        store.startPlayWindow(first, "1:123", "missing")
        assertFalse(store.transition(first, "pending", "denied"))
        assertThrows(IllegalStateException::class.java) { store.startPlayWindow(first, "1:456", "missing") }
        val fresh = submit()
        assertTrue(store.transition(fresh, "pending", "denied"))
        assertThrows(IllegalStateException::class.java) { store.startPlayWindow(first, "1:123", "missing") }
        assertThrows(IllegalStateException::class.java) { store.startPlayWindow(fresh, "1:123", "missing") }
    }

    @Test fun concurrentDecisionsHaveOnlyOneWinner() {
        val id = submit()
        val start = CountDownLatch(1)
        val executor = Executors.newFixedThreadPool(2)
        try {
            val decisions = listOf("denied", "approved").map { status ->
                executor.submit<Boolean> {
                    start.await()
                    PlayRequests(folder.root).transition(id, "pending", status)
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
        assertTrue(store.transition(ids.first(), "pending", "denied"))
        submit()
        assertEquals(8, store.list().count { it["status"] == "pending" })
    }

    @Test fun uninstallClosesPlayWindowAndRevokesAllEarlierDecisionsAndPendingRequests() {
        val name = "org.example.app"
        val installed = listing(name, 100)
        val approved = listing(name, 200)
        assertTrue(store.acceptGroup(installed))
        assertTrue(store.transition(installed.id, "approved", "installed"))
        assertTrue(store.acceptGroup(approved))
        store.startPlayWindow(approved.id, "1:123", "missing")
        store.submitPlay(name)
        val pending = store.list().first()["id"] as String
        store.withdraw(name)

        assertTrue(store.list().all {
            it["status"] == "withdrawn" && it["withdrawn"] == "true" &&
                "playUntil" !in it && "playFor" !in it
        })
        assertFalse(store.transition(pending, "pending", "approved"))
        assertFalse(store.transition(approved.id, "approved", "installed"))
        assertThrows(IllegalStateException::class.java) { store.startPlayWindow(approved.id, "1:456", "missing") }
        store.submitPlay(name)
        val fresh = store.list().first()["id"] as String
        assertTrue(store.transition(fresh, "pending", "approved"))
        store.startPlayWindow(fresh, "1:789", "missing")
        assertTrue(store.transition(fresh, "approved", "installed"))
    }

    @Test fun uninstallCutoffSurvivesHistoryClearingAndOutOfOrderGroupDeliveries() {
        val name = "org.example.app"
        store.withdraw(name, 200)
        store.withdraw(name, 100)
        store.clearHistory()
        val restored = PlayRequests(folder.root)
        assertFalse(restored.acceptGroup(listing(name, 200)))
        assertTrue(restored.list().isEmpty())
        assertTrue(restored.acceptGroup(listing(name, 201)))
        restored.withdraw(name, 199)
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
        store.clearHistory()
        assertFalse(PlayRequests(folder.root).acceptGroup(old))
        assertTrue(store.acceptGroup(listing(name, 101)))
    }

    @Test fun managedPlayIsBoundToItsPolicyAndCannotOpenALocalWindow() {
        val managed = listing("org.example.app", 100).copy(target = "a".repeat(64))
        assertTrue(store.acceptGroup(managed))
        assertThrows(IllegalStateException::class.java) { store.startPlayWindow(managed.id, "1:123", "missing") }
        store.withdraw(managed.name)
        assertTrue(store.transition(managed.id, "approved", "installed"))
    }
}
