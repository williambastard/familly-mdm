package org.familly.mdm

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.net.URL
import java.security.cert.Certificate
import javax.net.ssl.HttpsURLConnection

class FamilyRelayTest {
    @get:Rule val folder = TemporaryFolder()
    private val base = "https://relay.example:8443/family"
    private val token = "x".repeat(32)
    private val id = "13ab".repeat(8)
    private val config by lazy { folder.root.resolve("relay.conf") }
    private lateinit var connection: TestConnection
    private var status = 204
    private var etag: String? = null
    private fun relay() = FamilyRelay(config) { url ->
        TestConnection(url, status, etag).also { connection = it }
    }

    @Test fun secretCanOnlyBeReusedWithTheSameBase() {
        relay().configure("$base/", token)
        assertEquals(base, relay().server)
        relay().configure(base, "")
        assertEquals("$base\n$token", config.readText())
        relay().configure("$base/other", "")
        assertEquals("$base/other", relay().server)
        assertEquals("$base/other", config.readText())
        relay().configure("", "")
        assertFalse("Deleted relay configuration was reported as active (exists=${config.exists()})", relay().configured)
        assertEquals(FamilyRelay.DEFAULT_ORIGIN, relay().server)
        assertFalse(config.exists())
    }

    @Test fun familyJoinEnablesDefaultAndPreservesAnAlreadyConfiguredRelay() {
        val relay = relay()
        assertFalse(relay.configured)
        assertTrue(relay.configureFamily(null))
        assertTrue(relay.configured)
        assertEquals(FamilyRelay.DEFAULT_ORIGIN, config.readText())
        relay.configure(base, token)
        assertFalse(relay.configureFamily("$base/") { error("same server") })
        assertEquals("$base\n$token", config.readText())
        for (invalid in listOf("", "http://example.test", "$base#private")) {
            assertThrows(IllegalArgumentException::class.java) {
                relay.configureFamily(invalid) { error("invalid server") }
            }
        }
        var switched = false
        assertTrue(relay.configureFamily("$base/other") { switched = true })
        assertTrue(switched)
        assertEquals("$base/other", config.readText())
        relay.put(id, "requests", id, "envelope", "b".repeat(64))
        assertEquals("Familly " + "b".repeat(64), connection.getRequestProperty("Authorization"))
    }

    @Test fun decisionConflictIsReportedToInboxAndNeverMistakenForSuccess() {
        status = 409
        assertThrows(FamilyRelay.DecisionConflict::class.java) {
            relay().put(id, "answers", "1234567812344234a234123456789012", "other-envelope")
        }
        assertTrue(connection.closed)
        val error = assertThrows(FamilyRelay.RelayError::class.java) {
            relay().put(id, "requests", id, "request")
        }
        assertFalse(error is FamilyRelay.DecisionConflict)
    }

    @Test fun disallowInsecureUrlsAndInvalidAuthorizationHeaders() {
        for (url in listOf("http://relay.example", "https://user:pass@relay.example", "$base?", "$base#f")) {
            assertThrows(IllegalArgumentException::class.java) { relay().configure(url, token) }
        }
        for (invalid in listOf(token.drop(1), "$token ", "$token\n", "${token}é")) {
            assertThrows(IllegalArgumentException::class.java) { relay().configure(base, invalid) }
        }
        assertFalse(config.exists())
        relay().configure(base, "")
        assertEquals(base, config.readText())
    }

    @Test fun fixedLengthAuthenticatedPutToExactRoute() {
        relay().configure("$base/", token)
        val body = "a".repeat(8192)
        relay().put(id, "requests", id, body)
        assertEquals("$base/v1/$id/requests/$id", connection.url.toString())
        assertEquals("PUT", connection.requestMethod)
        assertEquals("Bearer $token", connection.getRequestProperty("Authorization"))
        assertEquals("text/plain", connection.getRequestProperty("Content-Type"))
        assertEquals(body.length, connection.sentLength)
        assertEquals(body, connection.sent.toString("US-ASCII"))
        assertFalse(connection.instanceFollowRedirects)
        assertFalse(connection.useCaches)
        assertTrue(connection.closed)
    }

    @Test fun registerRefreshAndUnsubscribeOnlyThisDevice() {
        relay().configure(base, token)
        val device = "beef".repeat(8)
        for (installation in listOf("poll", "poll", null)) {
            relay().push(id, device, installation)
            assertEquals("$base/v1/$id/push/$device", connection.url.toString())
            assertEquals("PUT", connection.requestMethod)
            assertEquals("Bearer $token", connection.getRequestProperty("Authorization"))
            assertEquals("text/plain", connection.getRequestProperty("Content-Type"))
            assertEquals(if (installation == null) "off" else "redis:poll", connection.sent.toString("US-ASCII"))
            assertEquals(connection.sent.size(), connection.sentLength)
            assertFalse(connection.instanceFollowRedirects)
            assertTrue(connection.closed)
        }
    }

    @Test fun pushRejectsBadIdentifiersAndDistinguishesUnavailableProvider() {
        relay().configure(base, token)
        assertThrows(IllegalArgumentException::class.java) { relay().push("../$id", id, null) }
        assertThrows(IllegalArgumentException::class.java) { relay().push(id, id.uppercase(), null) }
        assertThrows(IllegalArgumentException::class.java) { relay().push(id, id, "off") }
        assertThrows(IllegalArgumentException::class.java) { relay().push(id, id, "x".repeat(21) + "\n") }
        assertFalse(::connection.isInitialized)
        status = 503
        val error = assertThrows(FamilyRelay.PushUnavailable::class.java) { relay().push(id, id, "poll") }
        assertFalse(error.message.orEmpty().contains(token))
        assertTrue(connection.closed)
    }

    @Test fun rejectInvalidPathsAndMessagesBeforeOpeningConnection() {
        relay().configure(base, token)
        for (invalid in listOf("a", id.uppercase(), "../$id")) {
            assertThrows(IllegalArgumentException::class.java) { relay().get(invalid, "requests") }
            assertThrows(IllegalArgumentException::class.java) { relay().put(id, "answers", invalid, "a") }
        }
        assertThrows(IllegalArgumentException::class.java) { relay().get(id, "requests/") }
        for (body in listOf("", "é", "x".repeat(8193))) {
            assertThrows(IllegalArgumentException::class.java) { relay().put(id, "requests", id, body) }
        }
        assertFalse(::connection.isInitialized)
    }

    @Test fun listensOnlyOnTheOriginalAuthenticatedRelayForBothDirections() {
        val tag = "\"" + "b".repeat(64) + "\""
        val client = relay()
        client.configure(base, "")
        val auth = "a".repeat(64)
        status = 304
        for (invalid in listOf("$tag\n", "old", "a".repeat(64))) {
            assertThrows(IllegalArgumentException::class.java) {
                client.subscribe(id, "answers", auth, base, invalid, 5)
            }
        }
        for (invalid in listOf(0, 1, 31)) {
            assertThrows(IllegalArgumentException::class.java) {
                client.subscribe(id, "requests", auth, base, tag, invalid)
            }
        }
        assertThrows(IllegalArgumentException::class.java) {
            client.subscribe(id, "push", auth, base, tag, 5)
        }
        assertThrows(IllegalStateException::class.java) {
            client.subscribe(id, "answers", auth, "https://other.example", tag, 5)
        }
        assertFalse(::connection.isInitialized)
        for ((box, seconds) in listOf("requests" to 2, "answers" to 30)) {
            assertEquals(tag, client.subscribe(id, box, auth, base, tag, seconds))
            assertEquals("$base/v1/$id/pub/sub/$box", connection.url.toString())
            assertEquals("Familly $auth", connection.getRequestProperty("Authorization"))
            assertEquals("wait=$seconds", connection.getRequestProperty("Prefer"))
            assertEquals(tag, connection.getRequestProperty("If-None-Match"))
            assertTrue(connection.readTimeout > seconds * 1000)
            assertTrue(connection.closed)
        }
        assertThrows(IllegalStateException::class.java) {
            client.subscribe(id, "answers", auth, base, null, 5)
        }
        status = 204
        etag = "bad tag"
        assertThrows(IllegalStateException::class.java) {
            client.subscribe(id, "answers", auth, base, null, 5)
        }
        etag = tag
        assertEquals(tag, client.subscribe(id, "answers", auth, base, null, 5))
        for (code in listOf(404, 429)) {
            status = code
            assertEquals(null, client.subscribe(id, "requests", auth, base, tag, 5))
        }
    }

    @Test fun rejectRedirectsAuthFailuresAndUnboundedResponses() {
        relay().configure(base, token)
        for (code in listOf(302, 401, 200)) {
            status = code
            val error = assertThrows(IllegalStateException::class.java) { relay().get(id, "answers") }
            assertFalse(error.message.orEmpty().contains(token))
            assertEquals("$base/v1/$id/answers", connection.url.toString())
            assertEquals("GET", connection.requestMethod)
            assertEquals("Bearer $token", connection.getRequestProperty("Authorization"))
            assertFalse(connection.instanceFollowRedirects)
            assertTrue(connection.closed)
        }
    }

    private class TestConnection(url: URL, private val status: Int, private val etag: String?) : HttpsURLConnection(url) {
        val sent = ByteArrayOutputStream()
        val sentLength get() = fixedContentLength
        var closed = false
        override fun connect() = Unit
        override fun disconnect() { closed = true }
        override fun usingProxy() = false
        override fun getOutputStream() = sent
        override fun getResponseCode() = status
        override fun getHeaderField(name: String): String? = if (name == "ETag") etag else null
        override fun getContentLengthLong() = Long.MAX_VALUE
        override fun getInputStream(): Nothing = throw AssertionError("Unexpected response read")
        override fun getCipherSuite() = "stub"
        override fun getLocalCertificates(): Array<Certificate>? = null
        override fun getServerCertificates() = emptyArray<Certificate>()
    }
}
