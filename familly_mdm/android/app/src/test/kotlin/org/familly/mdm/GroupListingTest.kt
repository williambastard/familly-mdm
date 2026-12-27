package org.familly.mdm

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class GroupListingTest {
    @get:Rule val folder = TemporaryFolder()
    private val source = FamilyLink.generate()
    private val tablet = FamilyLink.generate()
    private val name = "org.example.game"
    private val original = JSONObject().put("source", "play").put("packageName", name)
        .put("status", "approved").put("sent", true).put("sha256", PlayStore.digest(name))

    @Test fun onlyConfirmedStoreApprovalsCanReachTheOtherDevice() {
        for ((key, value) in listOf("source" to "apk", "packageName" to "", "packageName" to "org.example.other",
            "sent" to false, "status" to "pending", "status" to "denied", "groupStore" to "play")) {
            assertThrows(IllegalArgumentException::class.java) {
                GroupListing.fromApproval(JSONObject(original.toString()).put(key, value), false, null)
            }
        }
        assertThrows(IllegalArgumentException::class.java) { GroupListing.fromApproval(original, true, null) }
    }

    @Test fun acceptsExactlyOnceWithNoLocalRequestAndNeverCreatesAnOutgoingRequest() {
        val listing = GroupListing.fromApproval(original, false, null)
        val token = tablet.groupAnswer(listing)
        val store = ApkStore(folder.root)
        assertThrows(IllegalArgumentException::class.java) { source.readGroupPlay(token, null) }
        assertThrows(IllegalArgumentException::class.java) {
            tablet.readGroupPlay(token, null, listing.issued + 7 * ChildNotice.DAY + 1)
        }
        val received = tablet.readGroupPlay(token, null)
        assertTrue(store.acceptGroup(received))
        assertFalse(ApkStore(folder.root).acceptGroup(received))
        val row = store.list().single()
        assertEquals("approved", row["status"])
        assertEquals(name, row["packageName"])
        assertEquals("play", row["source"])
        assertTrue(store.markPlayInstalled(name))
        assertFalse(store.acceptGroup(received))
        assertEquals("installed", store.list().single()["status"])
    }

    @Test fun neverUsesAnOrdinaryDecisionAsAGroupOrderOrApprovesAnApk() {
        val listing = GroupListing.fromApproval(original, false, null)
        val ordinary = tablet.answer(original.put("id", listing.id), true)
        assertThrows(IllegalArgumentException::class.java) { tablet.readGroupPlay(ordinary, null) }
        val store = ApkStore(folder.root)
        store.submit({ "apk".byteInputStream() }) { mapOf("packageName" to name) }
        store.acceptGroup(listing)
        assertEquals("pending", store.list().last()["status"])
        assertTrue(store.verifiedFile(store.list().last()["id"] as String).exists())
    }

    @Test fun managedPlayNeverGrantsApkArchiveAccess() {
        val listing = GroupListing.fromApproval(original, false, "a".repeat(64))
        val direct = JSONObject(listing.row())
        val key = "b".repeat(64)
        assertThrows(IllegalArgumentException::class.java) {
            tablet.answer(direct, true, archiveKey = key)
        }
        assertThrows(IllegalArgumentException::class.java) { tablet.groupAnswer(listing, key) }
    }

    @Test fun managedApprovalIsBoundToTheTabletsPolicyAndRequiresADistinctProof() {
        val target = "a".repeat(64)
        val listing = GroupListing.fromApproval(original, false, target)
        val answer = tablet.groupAnswer(listing)
        val report = tablet.deviceState(mapOf("managedTarget" to target))
        assertEquals(target, tablet.readDeviceState(report)["managedTarget"])
        assertEquals(listing, tablet.readGroupPlay(answer, target))
        assertThrows(IllegalArgumentException::class.java) { tablet.readGroupPlay(answer, null) }
        assertThrows(IllegalArgumentException::class.java) { tablet.readGroupPlay(answer, "b".repeat(64)) }
        assertThrows(IllegalArgumentException::class.java) {
            tablet.managedPlayProof(listing.id, "b".repeat(64), name, answer)
        }
        val (issued, proof) = tablet.managedPlayProof(listing.id, target, name, answer)
        assertEquals(listing.issued, issued)
        assertEquals(64, proof.length)
        val store = ApkStore(folder.root)
        store.acceptGroup(listing)
        assertEquals(target, store.list().single()["managedTarget"])
        assertEquals(FamilyLink.MANAGED_PLAY, store.list().single()["delivery"])
    }
}
