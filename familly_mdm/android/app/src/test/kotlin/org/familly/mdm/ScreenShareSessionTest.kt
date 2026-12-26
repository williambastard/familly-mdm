package org.familly.mdm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.net.URL
import java.security.cert.Certificate
import javax.net.ssl.HttpsURLConnection

class ScreenShareSessionTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun shortChoiceHasAFixedDeadlineAndWorksWithOlderRelays() {
        val session = ScreenShareSession(untilLock = false, startedAt = 900)
        assertEquals(120_000L, session.remaining(900))
        assertTrue(session.shouldPublish(120_899) { error("Unexpected viewer query") })
        assertTrue(session.expired(120_900))
        assertFalse(session.shouldPublish(120_900) { true })
        assertEquals(0L, session.remaining(120_901))
    }

    @Test fun extendedSharingCanPauseAndResumeAfterTwoMinutesWithoutReusingAnEarlierViewer() {
        val session = ScreenShareSession(untilLock = true, startedAt = 500)
        assertNull(session.remaining(500))
        assertFalse(session.shouldPublish(500) { false })
        assertFalse(session.shouldPublish(1_000) { error("Polled too soon") })
        assertTrue(session.shouldPublish(2_500) { true })
        assertTrue(session.shouldPublish(3_000) { error("Polled too soon") })
        assertFalse(session.shouldPublish(4_500) { false })
        assertFalse(session.expired(180_000))
        assertTrue(session.shouldPublish(180_000) { true })
        val next = ScreenShareSession(untilLock = true, startedAt = 180_001)
        assertFalse(next.shouldPublish(180_001) { false })
    }

    @Test fun viewerChecksAreAuthenticatedBoundToTheRelayAndFailClosed() {
        val base = "https://relay.example/family"
        val channel = "ac".repeat(16)
        val auth = "ef".repeat(32)
        var status = 204
        var body = ""
        var type = "text/plain"
        lateinit var connection: ViewerConnection
        val relay = FamilyRelay(folder.root.resolve("relay.conf")) { url ->
            ViewerConnection(url, status, body, type).also { connection = it }
        }
        relay.configure(base, "")
        fun watching() = relay.hasScreenViewer(channel, base, auth)
        assertFalse(watching())
        assertEquals("GET", connection.requestMethod)
        assertEquals("$base/v1/$channel/screen/viewer", connection.url.toString())
        assertEquals("Familly $auth", connection.getRequestProperty("Authorization"))
        assertFalse(connection.useCaches)
        assertFalse(connection.instanceFollowRedirects)
        assertTrue(connection.closed)
        status = 200
        body = "active"
        assertTrue(watching())
        type = "text/html"
        assertThrows(FamilyRelay.RelayError::class.java) { watching() }
        type = "text/plain"
        for (invalid in listOf("", "other", "active!")) {
            body = invalid
            assertThrows(FamilyRelay.RelayError::class.java) { watching() }
        }
        for (code in listOf(301, 401, 404, 429, 503)) {
            status = code
            assertThrows(FamilyRelay.RelayError::class.java) { watching() }
        }
        relay.configure("https://replacement.example", "")
        assertThrows(IllegalStateException::class.java) { watching() }
    }

    private class ViewerConnection(
        url: URL, private val status: Int, private val body: String, private val type: String,
    ) : HttpsURLConnection(url) {
        var closed = false
        override fun connect() = Unit
        override fun disconnect() { closed = true }
        override fun usingProxy() = false
        override fun getResponseCode() = status
        override fun getContentType() = type
        override fun getContentLengthLong() = body.length.toLong()
        override fun getInputStream() = body.byteInputStream()
        override fun getCipherSuite() = "stub"
        override fun getLocalCertificates(): Array<Certificate>? = null
        override fun getServerCertificates() = emptyArray<Certificate>()
    }
}
