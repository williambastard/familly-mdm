package org.familly.mdm

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.URL
import java.security.cert.Certificate
import javax.net.ssl.HttpsURLConnection

class AppSyncTest {
    @get:Rule val folder = TemporaryFolder()
    private val phone = FamilyLink.parse("0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
    private val tablet = FamilyLink.parse("1011-1213-1415-1617-1819-1a1b-1c1d-1e1f-fc2e")
    // Produced by Dart FamilyApi.edit with the test pairing codes above.
    private val alone = "tpD8dlSW33nRNwjBXgrc9lKraYWUbI4Pj_hfhNUvYV_apZL2E9WDMWPYXmvXzzrER_BoNsI0uBGidUaE3CRHtb4Y02cBPgCGSWyLDP_9znYK8nuI8d0xIxTE2GmKTjFKCt2Aes99wqCNEpCwsmt1bLMxzEWuw4LoIzuWgevBpPeXX03AnxD5kWwdz4pzZHbKiwQG6vLDrxwbYDcXN1kWcYGRpRly4r2-HqkR4C7yhIYcBHnvo6G0NBh1fYNnYJCJr81oaOoRpMaPGyYOQ5RLrnwodyJOWdOP"
    private val added = "gX9Dk9Hmi4VX8J_98RXnbf9RpOM7NCHGDaqmqkOoQrK1vGA5JjCt94DYQxsvWty9H6i1VFBoR0L1MX9ucP7pFcdUKHmtORHXF26ALcBpjYC7lds1TvkeXK_i1n_EgcVdp0vKhWzS7_m8-YM0bF6ffHCNAyuGDQvdORIsxVyD7WbXTuSCkXJ1PbZW2k6DQ8gcgbXLflRVA-r8QorenJvRnZzqleTUnwuAtLPztWqc5TrM9MkWyx2TbsOtxXZ4LRcokpS_TEjKkkvxBF3DHEm0E5q0FAYGjkoanUecBIyDHX20T_GQIBRSuahLcNxB9y5LcnQDj3asRteAO8yHieDpUeGVqxlXdWXqOZGWXcoYOQ7Q_y9jLCRWk9Yg4w"
    private val app = CatalogApp("org.example.game", 303, "f".repeat(64), 1000)
    private fun response(grant: String, catalogs: Map<String, String> = emptyMap()) =
        JSONObject().put("grant", grant).put("catalogs", JSONObject(catalogs))

    @Test fun laterTabletGetsExistingBaseAndSplitsWithoutAnotherApprovalOrUpload() {
        val source = AppCatalogs(phone, response(alone))
        val catalog = JSONObject(String(source.publish(listOf(app)))).getString("catalog")
        val target = AppCatalogs(tablet, response(added, mapOf(source.member to catalog)))
        assertTrue(target.version > source.version)
        assertEquals(source.scope, target.scope)
        assertTrue(source.candidates().isEmpty())
        assertEquals(listOf(source.member to app), target.candidates())
        val relay = FamilyRelay(folder.newFile()) { url -> Connection(url) }
        val server = "https://relay.example"
        relay.configure(server, "")
        val sender = ApkArchiveClient(server, phone, source.archiveKey(source.member, app), relay, app.installedAt)
        val receiver = ApkArchiveClient(server, tablet, target.archiveKey(source.member, app), relay, app.installedAt)
        assertEquals(sender.endpoint.slot, receiver.endpoint.slot)
        val files = listOf(folder.newFile("base.apk"), folder.newFile("split.apk"))
        files[0].writeBytes(ByteArray(4 * 1024 * 1024 - 20) { it.toByte() })
        files[1].writeBytes(ByteArray(100) { (it + 12).toByte() })
        assertNull(receiver.latest())
        val release = ArchiveRelease(app.name, app.version, app.signer, files, app.installedAt)
        assertTrue(sender.upload(release))
        assertEquals(3, store.size)
        val info = requireNotNull(receiver.latest())
        assertTrue(app.matches(info))
        assertFalse(app.copy(signer = "b".repeat(64)).matches(info))
        assertFalse(app.copy(version = 1).matches(info))
        assertFalse(app.copy(name = "org.example.other").matches(info))
        assertFalse(info.envelope.contains(app.name))
        val copy = receiver.download(info, folder.newFolder())
        assertEquals(2, copy.files.size)
        files.forEachIndexed { index, file -> assertArrayEquals(file.readBytes(), copy.files[index].readBytes()) }
        val paused = folder.newFolder()
        assertThrows(IllegalStateException::class.java) { receiver.download(info, paused) { false } }
        assertTrue(paused.listFiles()!!.isEmpty())
        val last = store.entries.single { it.key.endsWith("/1") }.value
        last[12] = (last[12] + 1).toByte()
        assertThrows(IOException::class.java) { receiver.download(info, paused) }
        assertTrue(paused.listFiles()!!.isEmpty())
    }

    @Test fun sharedProfilesUseTheGroupKeyAndAreBoundToTheirVersionAndPurpose() {
        val a = AppCatalogs(phone, response(alone))
        val b = AppCatalogs(tablet, response(added))
        val roster = ChildProfiles().replace(listOf(mapOf("name" to "Léa", "pin" to "0044",
            "minutes" to 24, "allowed" to listOf(app.name)))).rejected("Local only")
        val body = JSONObject(String(a.publishProfiles(roster, 0)))
        assertEquals(alone, body.getString("grant"))
        assertEquals(0, body.getInt("version"))
        val token = body.getString("profiles")
        assertFalse(body.toString().contains("verifier"))
        assertFalse(body.toString().contains("Léa"))
        assertFalse(roster.shared().has("error"))
        val copy = b.readProfiles(token, 1)
        assertEquals(roster.summary() - "error", copy.summary())
        assertEquals(24, copy.identify("0044")!!.minutes)
        assertThrows(Exception::class.java) { b.readProfiles(token, 2) }
        assertThrows(Exception::class.java) { b.readProfiles(token.drop(2), 1) }
        val catalog = JSONObject(String(a.publish(listOf(app)))).getString("catalog")
        assertThrows(Exception::class.java) { b.readProfiles(catalog, 1) }
        assertThrows(Exception::class.java) { AppCatalogs(tablet, response(added, mapOf(a.member to token))) }
        for ((key, value) in listOf("id" to "../", "minutes" to 0, "name" to "", "verifier" to "bad")) {
            val invalid = roster.shared()
            invalid.getJSONArray("children").getJSONObject(0).put(key, value)
            assertThrows(Exception::class.java) { ChildProfiles.fromShared(invalid) }
        }
    }

    @Test fun grantsAndCatalogsAreBoundToTheirRecipientAndPublisher() {
        val a = AppCatalogs(phone, response(alone))
        val b = AppCatalogs(tablet, response(added))
        val token = JSONObject(String(a.publish(listOf(app)))).getString("catalog")
        assertThrows(Exception::class.java) { AppCatalogs(tablet, response(alone)) }
        assertThrows(Exception::class.java) { AppCatalogs(phone, response(added)) }
        assertThrows(Exception::class.java) { AppCatalogs(tablet, response(added, mapOf(b.member to token))) }
        assertThrows(Exception::class.java) { AppCatalogs(tablet, response(added, mapOf(a.member to token.drop(2)))) }
        assertThrows(Exception::class.java) { AppCatalogs(phone, response(alone, mapOf(b.member to token))) }
        for (name in listOf("org.familly.mdm", "org.familly.mdm.parent", PlayStore.STORE,
                GoogleSupervision.SYSTEM, GoogleSupervision.SERVICES, "com.android.camera")) {
            assertFalse(syncablePackage(name))
        }
    }

    @Test fun aBlockWinsEvenWhenTheGrantAndDevicePolicyArriveOutOfOrder() {
        val selected = setOf(app.name)
        val others = setOf("org.example.other")
        assertTrue(syncPermitted(app.name, null, null, emptySet()))
        assertTrue(syncPermitted(app.name, selected, selected, others))
        assertFalse(syncPermitted(app.name, emptySet(), null, emptySet()))
        assertFalse(syncPermitted(app.name, null, emptySet(), emptySet()))
        assertFalse(syncPermitted(app.name, others, selected, emptySet()))
        assertFalse(syncPermitted(app.name, selected, others, emptySet()))
        assertFalse(syncPermitted(app.name, selected, selected, selected))
    }

    @Test fun refusalAndRemovalSurviveClearingHistoryAndRestart() {
        val queue = PlayRequests(folder.root)
        assertTrue(queue.allowsSync(app.name))
        queue.submitPlay(app.name)
        assertFalse(queue.allowsSync(app.name))
        assertTrue(queue.transition(queue.list().first()["id"] as String, "pending", "denied"))
        queue.clearHistory()
        assertFalse(PlayRequests(folder.root).allowsSync(app.name))
        queue.submitPlay(app.name)
        assertTrue(queue.transition(queue.list().first()["id"] as String, "pending", "approved"))
        assertTrue(queue.allowsSync(app.name))
        queue.withdraw(app.name)
        queue.clearHistory()
        assertFalse(PlayRequests(folder.root).allowsSync(app.name))
        assertTrue(queue.allowsSync("org.example.another"))
    }

    private val store = mutableMapOf<String, ByteArray>()
    private inner class Connection(url: URL) : HttpsURLConnection(url) {
        private val data = ByteArrayOutputStream()
        private val path = url.path.substringAfter("/apks/")
        override fun connect() = Unit
        override fun disconnect() = Unit
        override fun usingProxy() = false
        override fun getOutputStream() = data
        override fun getResponseCode(): Int {
            assertFalse(instanceFollowRedirects)
            assertNotNull(getRequestProperty("X-Familly-Archive"))
            assertEquals(app.installedAt.toString(), getRequestProperty("X-Familly-Approval"))
            if (requestMethod == "PUT") {
                assertEquals("Familly " + phone.relayCredential, getRequestProperty("Authorization"))
                store[path] = data.toByteArray()
                return 201
            }
            assertEquals("Familly " + tablet.relayCredential, getRequestProperty("Authorization"))
            return if (path in store) 200 else 404
        }
        override fun getContentType() = if ('/' in path) "application/octet-stream" else "application/json"
        override fun getContentLengthLong() = store.getValue(path).size.toLong()
        override fun getInputStream() = store.getValue(path).inputStream()
        override fun getCipherSuite() = "stub"
        override fun getLocalCertificates(): Array<Certificate>? = null
        override fun getServerCertificates() = emptyArray<Certificate>()
    }
}
