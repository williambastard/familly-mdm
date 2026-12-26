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
import java.nio.ByteBuffer
import java.security.cert.Certificate
import javax.net.ssl.HttpsURLConnection

class ScreenShareSessionTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun sharingWorksWithoutAWindowTokenInBothOrientations() {
        val portrait = 1600 to 2560
        val landscape = 2560 to 1600
        assertEquals(portrait, ScreenFrame.displaySize({ null }, { portrait }))
        val rotated = ScreenFrame.displaySize(
            maximum = { throw SecurityException("Requires MANAGE_APP_TOKENS permission") },
            real = { landscape }
        )
        assertEquals(landscape, rotated)
        assertEquals(600 to 960, ScreenFrame.size(portrait.first, portrait.second))
        assertEquals(960 to 600, ScreenFrame.size(landscape.first, landscape.second))
    }

    @Test fun validWindowBoundsTakePriorityAndEmptyBoundsCannotStartACapture() {
        assertEquals(1080 to 2280, ScreenFrame.displaySize({ 1080 to 2280 }, { error("Unexpected fallback") }))
        assertEquals(1600 to 2560, ScreenFrame.displaySize({ 0 to 0 }, { 1600 to 2560 }))
        assertNull(ScreenFrame.displaySize({ 0 to 2280 }, { 1600 to 0 }))
    }

    @Test fun slowUploadsNeverCreateABacklogAndQualityRecovers() {
        val pacing = ScreenPacing()
        assertEquals(50L, pacing.delay(0, true))
        assertEquals(5L, pacing.delay(45, true))
        assertEquals(0L, pacing.delay(230, true))
        assertEquals(490L, pacing.delay(10, false))
        repeat(30) { pacing.uploaded(64 * 1024, 140) }
        assertEquals(36, pacing.quality)
        repeat(30) { pacing.uploaded(64 * 1024, 38) }
        assertEquals(68, pacing.quality)
    }

    @Test fun paddedFramesReuseStorageWithoutReplayingOldPixels() {
        val input = byteArrayOf(1, 2, 3, 4, 0, 0, 0, 0, 5, 6, 7, 8)
        val first = ScreenFrame.rgba(ByteBuffer.wrap(input), 1, 2, 8)
        assertTrue(first.array().contentEquals(byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8)))
        first.position(8)
        val next = ScreenFrame.rgba(ByteBuffer.wrap(input.reversedArray()), 1, 2, 8, first)
        assertTrue(first === next)
        assertEquals(8, next.remaining())
        assertTrue(next.array().contentEquals(byteArrayOf(8, 7, 6, 5, 4, 3, 2, 1)))
    }

    @Test fun conditionalReadsDistinguishStillFramesFromTheEndOfAShare() {
        val channel = "ac".repeat(16)
        val tag = "\"" + "b".repeat(64) + "\""
        var status = 200
        var version: String? = tag
        lateinit var connection: ViewerConnection
        val relay = FamilyRelay(folder.root.resolve("relay.conf")) { url ->
            ViewerConnection(url, status, "x".repeat(40), "application/octet-stream", version)
                .also { connection = it }
        }
        relay.configure("https://relay.example", "")
        val initial = checkNotNull(relay.getScreen(channel))
        assertEquals(40, initial.frame?.size)
        assertEquals(tag, initial.tag)
        assertEquals("wait=1", connection.getRequestProperty("Prefer"))
        status = 304
        val still = checkNotNull(relay.getScreen(channel, previous = tag))
        assertEquals(tag, connection.getRequestProperty("If-None-Match"))
        assertNull(still.frame)
        assertEquals(tag, still.tag)
        version = null
        assertThrows(FamilyRelay.RelayError::class.java) { relay.getScreen(channel, previous = tag) }
        status = 204
        assertNull(relay.getScreen(channel, previous = tag))
        status = 200
        assertNull(checkNotNull(relay.getScreen(channel, previous = tag)).tag)
        assertThrows(IllegalArgumentException::class.java) { relay.getScreen(channel, previous = "bad") }
    }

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
        private val tag: String? = null,
    ) : HttpsURLConnection(url) {
        var closed = false
        override fun connect() = Unit
        override fun disconnect() { closed = true }
        override fun usingProxy() = false
        override fun getResponseCode() = status
        override fun getHeaderField(name: String) = if (name == "ETag") tag else null
        override fun getContentType() = type
        override fun getContentLengthLong() = body.length.toLong()
        override fun getInputStream() = body.byteInputStream()
        override fun getCipherSuite() = "stub"
        override fun getLocalCertificates(): Array<Certificate>? = null
        override fun getServerCertificates() = emptyArray<Certificate>()
    }
}
