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

    @Test fun dartFamilyDirectoryUnlocksOnlyItsAssignedProfileAndCatalog() {
        // FamilyApi.edit for the phone above, PIN 0123 with salt bytes 0..15.
        val directory = "Kox_74KjqKrVVA1gdtNBzVq3ta-rgUIUhi-S70WUeaBrNkCuoYVJkxDiSq2Cgk1bk3eFOe9L0PqI4AYz4cr4MAyUPh5hfTrDHFMzGjfmYs1N5LCui6qvODCdXsnj9waVCLmq48INvaRU4q8XjrWpblQ5xXR65eyicKMFasBIrw2fmkc-4FwLLUe50_YYp4BrGfWmrrvCpbchu0XB1vL8R4H62mhtR9bCPzs7NxdUXdNAJH0rdxE5BnOiQMmoSQQsH5KymsBSICYb7asBzUpcUnMM5xZjliPIXh0RJqhdArvi-YtCERF8pM650Z-hqwE12jolYTmLSUjG9Ri4oGsrmlkTRWYIqwzVeRp4P6kRNRCE0rQNfumXLMUisSn7MkkesYdLTiYGMumQV6_sr-NO3EqhKt79_D-futd0ItyzlKf_qKHyE3ZTw1GSexVncxYfj_4nC3RbO1hess2CvZhg_C2jFa8cBkvNSD4X_NfFvmrqOQXY2U45zSsSMgO7OK-hTEnNAgPvHt0Jie_Ls4wbxW7Ri5m_boDXnXn3I9-434m73GbV47yvWsHC2AjSRXVz9WCZeH1OaP83S5OBbbzfzTLogDrA-QLi-wgm20Yiaefe4Tz-wEwYpS2q2pipVZS4"
        val grant = "0_nqcs_OL-YH9WQ1j_UqbIf1a7SSTtWG7zJKWhlPysgAmKxqOk55RXn3HnsCV4qMRFa23gYN8P1BO1POdKNKicW0TSPmoeMP9iTqPQMWozvEqqToQX9Ra8KbpMTTt36pheAFVoHjli237PHdcGKkJPfOxCOs0fnaIso5Atr7qqmsn3lcCLu-wEIhAdZZSbTdFOnZXtSOkSiTMMQPUOTPNaULAAuN9Jqj2sNsNo54jInXepXLUV_PZeY1U9Ha02aYtZrRvoch3n5IXGiv6E4c7R3UKUplyxTm3DOMMgDWaXb8wjS4GTFK-AnYuKnu1xXLuNCC2HFX1dvsHBKz-M_96K3g3H82uHvJj-BNF42I-EJX0d2JhhRZpd3L5l3uAbbA1jxzcTKw5NQb0z0d_hCz2yJ6qmfxGy-bTOOZu_H6SZ2JUgL_oYxJp7PWryd0NavyMNVYvZw"
        val profiles = checkNotNull(AppCatalogs(phone, response(directory)).directory)
        assertEquals("5a3b2c2e8e87c8a0eef13c6c603a9dc4", profiles.revision)
        val lea = checkNotNull(profiles.identify("0123"))
        assertEquals("Léa", lea.name)
        assertTrue(lea.planned)
        assertEquals(setOf("org.example.draw"), lea.appPolicy)
        val catalog = AppCatalogs(phone, response(grant), lea.id)
        assertEquals(lea.id, catalog.budget)
        assertEquals(lea.appPolicy, catalog.allowed)
        assertThrows(Exception::class.java) { AppCatalogs(tablet, response(directory)) }
        assertThrows(Exception::class.java) { AppCatalogs(phone, response(grant), "0".repeat(32)) }
    }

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
