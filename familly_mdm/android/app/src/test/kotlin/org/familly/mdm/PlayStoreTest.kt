package org.familly.mdm

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PlayStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val store by lazy { PlayRequests(folder.root) }
    private val name = "org.example.dessin"
    private val link = "https://play.google.com/store/apps/details?id=$name"
    private val child = FamilyLink.generate()
    private val parent = FamilyLink.parse(child.code)

    @Test fun playClickConsentSurvivesUpgradeWithoutOverridingANewerChoice() {
        fun consent(vararg entries: Pair<String, Boolean>): Boolean {
            val settings = mapOf(*entries)
            return playClickConsent { key, fallback -> settings[key] ?: fallback }
        }
        assertFalse(consent())
        assertFalse(consent("playClicks" to false))
        assertTrue(consent("playClicks" to true))
        assertFalse(consent("playClicks" to true, "playRequestClicks" to false))
        assertTrue(consent("playClicks" to false, "playRequestClicks" to true))
    }

    @Test fun onlyTheMissingApprovedAppIsReadyToInstall() {
        assertEquals("open", playListingAction(false, false, false))
        assertEquals("check", playListingAction(true, true, false))
        assertNull(playListingAction(true, false, false))
        assertEquals("renew", playListingAction(false, true, true))
        assertNull(playListingAction(true, true, true))
    }

    @Test fun bothDevicesGetIndependentManualApprovalsForTheSameListing() {
        store.submitPlay(name)
        val row = store.list().single()
        val request = parent.readRequest(child.request(row))
        val answer = parent.answer(request, true)
        val (id, allowed) = child.readAnswer(answer, listOf(row))
        assertTrue(allowed && store.transition(id, "pending", "approved"))
        val tablet = FamilyLink.generate()
        val extra = GroupListing.fromApproval(request.put("status", "approved").put("sent", true), false, null)
        val peer = PlayRequests(folder.newFolder("tablet"))
        assertTrue(peer.acceptGroup(tablet.readGroupPlay(tablet.groupAnswer(extra), null)))
        for (queue in listOf(store, peer)) {
            val item = queue.list().single()
            assertEquals("approved", item["status"])
            assertEquals(name, item["packageName"])
            assertNull(item["playUntil"])
        }
        store.startPlayWindow(id, "1:123", "missing")
        assertNull(peer.list().single()["playUntil"])
        peer.startPlayWindow(extra.id, "2:456", "missing")
        assertEquals("1:123", store.list().single()["playUntil"])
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
        assertEquals("", PlayStore.clickedPackage(PlayStore.STORE, listOf("Installer", link, link + "2")))
        assertThrows(IllegalArgumentException::class.java) { store.submitPlay(unknown) }
        assertTrue(store.list().isEmpty())
    }

    @Test fun combinedInstallLabelsUseOnlyAnUnambiguousLinkFromThatClick() {
        for (label in listOf("Installer, Dessin", "Installer\nDessin", "INSTALL Dessin", "Installer : Dessin")) {
            assertEquals("", PlayStore.clickedPackage(PlayStore.STORE, listOf(label)))
            assertEquals(name, PlayStore.clickedPackage(PlayStore.STORE, listOf(label, link)))
            assertNull(PlayStore.clickedPackage("org.example", listOf(label, link)))
        }
        assertEquals(name, PlayStore.clickedPackage(PlayStore.STORE, listOf("Installer $link", "market://details?id=$name")))
        assertEquals("", PlayStore.clickedPackage(PlayStore.STORE, listOf("Installer", name)))
        assertEquals("", PlayStore.clickedPackage(PlayStore.STORE, listOf("Installer", link, "https://example.org")))
        assertEquals("", PlayStore.clickedPackage(PlayStore.STORE, listOf("Installer", link, "${link}2")))
        for (label in listOf("Désinstaller Dessin", "Réinstaller", "Installation", "Uninstall Dessin", "Comment installer")) {
            assertNull(PlayStore.clickedPackage(PlayStore.STORE, listOf(label, link)))
        }
    }

    @Test fun unidentifiedTapReachesParentOnlyOnceAndCanNeverAuthorizeAnInstall() {
        store.reportUnidentifiedClick()
        val restored = PlayRequests(folder.root)
        assertThrows(IllegalArgumentException::class.java) { restored.reportUnidentifiedClick() }
        val alert = restored.list().single()
        val id = alert["id"] as String
        val request = parent.readRequest(child.request(alert))
        assertEquals("", request.getString("packageName"))
        assertThrows(IllegalArgumentException::class.java) { parent.answer(request, true) }
        assertFalse(restored.transition(id, "pending", "approved"))
        assertThrows(IllegalStateException::class.java) { restored.startPlayWindow(id, "1:123", "missing") }

        restored.submitPlay(name)
        val listing = store.list().first()
        assertNotEquals(id, listing["id"])
        val denial = parent.answer(request, false)
        assertEquals(id to false, child.readAnswer(denial, store.list()))
        assertTrue(store.transition(id, "pending", "denied"))
        assertEquals("pending", store.list().first()["status"])
        val answer = parent.answer(parent.readRequest(child.request(listing)), true)
        assertEquals(listing["id"] to true, child.readAnswer(answer, store.list()))
        assertTrue(store.transition(listing["id"] as String, "pending", "approved"))
        assertEquals("denied", store.list().last()["status"])
    }

    @Test fun singleUnknownAlertDoesNotBlockPreciseRequests() {
        store.reportUnidentifiedClick()
        repeat(8) { store.submitPlay("org.example.app$it") }
        assertThrows(IllegalStateException::class.java) { store.submitPlay(name) }
        assertThrows(IllegalArgumentException::class.java) { store.reportUnidentifiedClick() }
        assertEquals(1, store.list().count { it["packageName"] == "" })
    }

    @Test fun decisionsBindTheExactListingAndNeverBecomeAnApkInstall() {
        store.submitPlay(name)
        val row = PlayRequests(folder.root).list().single()
        val id = row["id"] as String
        assertEquals(0L, row["size"])
        assertEquals("play", row["source"])
        assertTrue(folder.root.listFiles()!!.none { it.extension == "apk" })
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

}
