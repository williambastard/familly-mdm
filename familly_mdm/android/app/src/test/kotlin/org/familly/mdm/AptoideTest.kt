package org.familly.mdm

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.Rule
import org.junit.rules.TemporaryFolder

class AptoideTest {
    @get:Rule val folder = TemporaryFolder()
    private val name = "org.example.game"
    private val example = """{"id":123,"package":"org.example.game","name":"Dessin","store":{"name":"apps"},
        "file":{"vercode":21,"vername":"2.1","filesize":128,
        "signature":{"sha1":"${"aa:".repeat(19)}aa"},"malware":{"rank":"TRUSTED"},
        "path":"https://pool.apk.aptoide.com/apps/dessin-21.apk"}}"""

    @Test fun onlyTrustedStandaloneApksFromTheExpectedStoreAndHost() {
        val valid = Aptoide.release(JSONObject(example))
        assertEquals(21L, valid.code)
        assertEquals("/apps/dessin-21.apk", valid.path)
        assertFalse(valid.row().containsKey("path"))
        for (link in listOf("https://pool.apk.aptoide.com.evil.example/apps/game.apk",
            "http://pool.apk.aptoide.com/apps/game.apk", "https://pool.apk.aptoide.com/apps/../game.apk",
            "https://pool.apk.aptoide.com/apps/file.aab", "https://pool.apk.aptoide.com/user/file.apk",
            "https://pool.apk.aptoide.com/apps/file.apk?link=external")) {
            val data = JSONObject(example)
            data.getJSONObject("file").put("path", link)
            assertThrows(IllegalArgumentException::class.java) { Aptoide.release(data) }
        }
        for (text in listOf(example.replace("TRUSTED", "UNKNOWN"), example.replace("128", "209715201"),
            example.replace(name, PlayStore.STORE), example.replace(name, GoogleSupervision.HELPER),
            example.replace(name, "org.familly.mdm"), example.replace("apps", "personal"))) {
            assertThrows(IllegalArgumentException::class.java) { Aptoide.release(JSONObject(text)) }
        }
        for (field in listOf("obb", "aab", "pay"))
            assertThrows(IllegalArgumentException::class.java) { Aptoide.release(JSONObject(example).put(field, JSONObject())) }
    }

    @Test fun onlyTheDedicatedStoreRequestAcceptsTheOfficialPackage() {
        val store = JSONObject(example).put("package", Aptoide.STORE)
        val file = store.getJSONObject("file").put("vercode", 13014)
        val item = Aptoide.release(store, store = true)
        assertEquals("cm.aptoide.pt", item.name)
        assertEquals(13014L, item.code)
        assertThrows(IllegalArgumentException::class.java) { Aptoide.release(store) }
        assertThrows(IllegalArgumentException::class.java) { Aptoide.release(JSONObject(example), store = true) }
        file.put("vercode", 13013)
        assertThrows(IllegalArgumentException::class.java) { Aptoide.release(store, store = true) }
        file.put("vercode", 13015).put("path", "https://example.com/apps/store.apk")
        assertThrows(IllegalArgumentException::class.java) { Aptoide.release(store, store = true) }
    }

    @Test fun sharingOnlyPrefillsTheSearch() {
        assertEquals("dessin", Aptoide.sharedSearch("Dessin https://dessin.fr.aptoide.com/app"))
        assertNull(Aptoide.sharedSearch("https://dessin.fr.aptoide.com.bad.site/app"))
        assertNull(Aptoide.sharedSearch("https://other.example@dessin.fr.aptoide.com/app"))
        assertNull(Aptoide.sharedSearch("https://dessin.fr.aptoide.com/files/app.apk"))
    }

    @Test fun activationIsVersionedAndPreservedByOtherSettings() {
        val link = FamilyLink.generate()
        val on = AutomaticUpdates().withAptoide(true, 10)
        val blocked = on.next(false, 11)
        assertTrue(blocked.aptoide)
        assertFalse(blocked.allowed)
        val off = blocked.withAptoide(false, 11)
        assertFalse(off.aptoide)
        assertFalse(off.allowed)
        val messages = listOf(off, on, blocked).map(link::automaticUpdates)
        assertEquals(off, link.latestUpdates(messages))
        assertNull(FamilyLink.generate().latestUpdates(messages))
    }

    @Test fun aFileNeedsItsOwnDecisionAndCancellingLeavesNoApk() {
        val store = ApkStore(folder.root)
        val link = FamilyLink.generate()
        val metadata = mapOf("packageName" to name,"label" to "Dessin","version" to "2.1",
            "signerSha256" to "a".repeat(64), "apkOrigin" to "aptoide")
        assertThrows(IllegalStateException::class.java) {
            store.submit({ "abc".byteInputStream() }, name, { false }) { metadata }
        }
        assertTrue(store.list().isEmpty())
        assertFalse(folder.root.listFiles()!!.any { it.extension == "apk" })
        val id = store.submit({ "abc".byteInputStream() }, name) { metadata }
        val row = store.list().single()
        val request = link.readRequest(link.request(row))
        assertEquals("aptoide", request.getString("apkOrigin"))
        val key = "b".repeat(64)
        val answer = link.answer(request, true, archiveKey = key)
        assertEquals(id to true, link.readAnswer(answer, listOf(row)))
        assertEquals(row["sha256"], link.archiveGrant(answer).getString("sha256"))
        val peer = FamilyLink.generate()
        val grant = peer.archiveGrant(peer.archiveAnswer(request, key))
        assertEquals("aptoide", grant.getString("apkOrigin"))
        assertEquals(row["sha256"], grant.getString("sha256"))
        assertEquals(row["signerSha256"], grant.getString("archiveSigner"))
        assertThrows(IllegalArgumentException::class.java) {
            link.readAnswer(answer, listOf(row + ("sha256" to PlayStore.digest(name))))
        }
        assertTrue(store.transition(id,"pending","denied"))
        assertFalse(folder.root.listFiles()!!.any { it.extension == "apk" })
    }
}
