package org.familly.mdm

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PlayStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val store by lazy { ApkStore(folder.root) }
    private val name = "org.example.dessin"
    private val link = "https://play.google.com/store/apps/details?id=$name"
    private val child = FamilyLink.generate()
    private val parent = FamilyLink.parse(child.code)

    @Test fun manualInstallAndUpdateUsePlayEvenWithANewerArchive() {
        assertEquals("open", playListingAction(null, null, false, false))
        assertEquals("open", playListingAction(null, 42L, true, false))
        assertEquals("update", playListingAction(41L, 42L, true, false))
        assertEquals("check", playListingAction(42L, 42L, true, false))
        assertEquals("check", playListingAction(42L, null, true, false))
        assertNull(playListingAction(41L, 42L, false, false))
        assertEquals("renew", playListingAction(41L, 42L, true, true))
        assertEquals("renew", playListingAction(null, 42L, true, true))
    }

    @Test fun onlyTheOtherDevicesReceiveAnAutomaticPlayBackup() {
        val key = "a".repeat(64)
        store.submitPlay(name)
        val row = store.list().single()
        val request = parent.readRequest(child.request(row))
        val answer = parent.answer(request, true, archiveKey = key)
        assertFalse(receivesPlayArchive(child.archiveGrant(answer)))
        assertEquals(row["id"] to true, child.readAnswer(answer, listOf(row)))
        val tablet = FamilyLink.generate()
        val extra = GroupListing.fromApproval(request.put("status", "approved").put("sent", true), false, null)
        assertTrue(receivesPlayArchive(tablet.archiveGrant(tablet.groupAnswer(extra, key))))
        val direct = parent.answer(request, true, archiveKey = key, archiveReceiver = true)
        assertTrue(receivesPlayArchive(child.archiveGrant(direct)))
        assertThrows(IllegalArgumentException::class.java) { child.readGroupPlay(direct, null) }
        assertThrows(IllegalArgumentException::class.java) { parent.answer(request, true, archiveReceiver = true) }
        assertThrows(IllegalArgumentException::class.java) {
            parent.answer(request, false, archiveKey = key, archiveReceiver = true)
        }
        assertThrows(IllegalArgumentException::class.java) {
            parent.answer(request.put("source", "apk"), true, archiveKey = key, archiveReceiver = true)
        }
    }

    @Test fun onlyCanonicalPlayLinksIdentifyAnApp() {
        assertEquals(name, PlayStore.packageFromLink("Dessin\n$link&hl=fr&referrer=other%20text"))
        assertEquals(name, PlayStore.packageFromLink("market://details?id=$name"))
        for (invalid in listOf(
            name, "http://play.google.com/store/apps/details?id=$name", "$link&id=org.other.app",
            "$link\n$link", "$link#other", "$link%2F..", "$link&%69d=org.other.app",
            link.replace("play.google.com", "play.google.com.example.org"),
            link.replace("play.google.com", "play.google.com@example.org"),
            link.replace(name, "org.familly.mdm"), link.replace(name, "invalid"),
        )) assertNull(invalid, PlayStore.packageFromLink(invalid))
    }

    @Test fun onlyPlayInstallClicksAreReportedAndUnknownClicksCannotBeApproved() {
        assertNull(PlayStore.clickedPackage("org.example", listOf("Installer", link)))
        for (other in listOf("Mettre à jour", "Acheter", "Désinstaller", "Rechercher", "Uninstall")) {
            assertNull(PlayStore.clickedPackage(PlayStore.STORE, listOf(other, link)))
        }
        assertEquals(name, PlayStore.clickedPackage(PlayStore.STORE, listOf("INSTALL", link)))
        val unknown = requireNotNull(PlayStore.clickedPackage(PlayStore.STORE, listOf("Installer", "Dessin")))
        assertEquals("", unknown)
        store.submitPlay(unknown)
        val row = store.list().single()
        val id = row["id"] as String
        val request = parent.readRequest(child.request(row))
        assertThrows(IllegalArgumentException::class.java) { parent.answer(request, true) }
        assertFalse(store.transition(id, "pending", "approved"))
        assertEquals(id to false, child.readAnswer(parent.answer(request, false), listOf(row)))
        assertTrue(store.transition(id, "pending", "denied"))
    }

    @Test fun decisionsBindTheExactListingAndNeverBecomeAnApkInstall() {
        store.submitPlay(name)
        val row = ApkStore(folder.root).list().single()
        val id = row["id"] as String
        assertEquals(0L, row["size"])
        assertEquals("play", row["source"])
        assertTrue(folder.root.listFiles()!!.none { it.extension == "apk" })
        assertThrows(IllegalStateException::class.java) { store.verifiedFile(id) }
        assertFalse(store.transition(id, "pending", "installing"))
        assertThrows(IllegalArgumentException::class.java) { store.submitPlay(name) }
        assertThrows(IllegalArgumentException::class.java) {
            parent.readRequest(child.request(row + ("packageName" to "org.other.app")))
        }
        val answer = parent.answer(parent.readRequest(child.request(row)), true)
        assertEquals(id to true, child.readAnswer(answer, store.list()))
        assertTrue(store.transition(id, "pending", "approved"))
        assertFalse(store.transition(id, "pending", "denied"))
        store.submitPlay(name)
        assertThrows(IllegalArgumentException::class.java) { child.readAnswer(answer, store.list()) }
        store.clearHistory()
        assertEquals("pending", store.list().single()["status"])
    }

    @Test fun sharesTheSameQueueLimitsWithApks() {
        store.submit({ "abc".byteInputStream() }) { mapOf("packageName" to name) }
        val id = store.list().single()["id"] as String
        assertFalse(store.transition(id, "pending", "approved"))
        assertThrows(IllegalArgumentException::class.java) { store.submitPlay(name) }
        repeat(7) { store.submitPlay("$name$it") }
        assertThrows(IllegalStateException::class.java) { store.submitPlay("com.example.extra") }
        assertTrue(store.verifiedFile(id).isFile)
    }
}
