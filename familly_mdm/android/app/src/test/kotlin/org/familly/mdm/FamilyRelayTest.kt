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
    private fun relay() = FamilyRelay(config) { url ->
        TestConnection(url, status).also { connection = it }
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

    @Test fun waitsOnlyForAuthenticatedAnswersOnTheOriginalRelay() {
        val tag = "\"" + "b".repeat(64) + "\""
        val client = relay()
        client.configure(base, "")
        val auth = "a".repeat(64)
        status = 304
        assertThrows(IllegalArgumentException::class.java) {
            client.waitForAnswers(id, auth, base, "$tag\n")
        }
        assertThrows(IllegalStateException::class.java) {
            client.waitForAnswers(id, auth, "https://other.example", tag)
        }
        assertFalse(::connection.isInitialized)
        assertEquals(FamilyRelay.Answers(emptyList(), tag), client.waitForAnswers(id, auth, base, tag))
        assertEquals("$base/v1/$id/answers", connection.url.toString())
        assertEquals("Familly $auth", connection.getRequestProperty("Authorization"))
        assertEquals("wait=20", connection.getRequestProperty("Prefer"))
        assertEquals(tag, connection.getRequestProperty("If-None-Match"))
        assertTrue(connection.readTimeout > 20_000)
        assertTrue(connection.closed)
        assertThrows(IllegalStateException::class.java) { client.waitForAnswers(id, auth, base, null) }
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

    private class TestConnection(url: URL, private val status: Int) : HttpsURLConnection(url) {
        val sent = ByteArrayOutputStream()
        val sentLength get() = fixedContentLength
        var closed = false
        override fun connect() = Unit
        override fun disconnect() { closed = true }
        override fun usingProxy() = false
        override fun getOutputStream() = sent
        override fun getResponseCode() = status
        override fun getContentLengthLong() = Long.MAX_VALUE
        override fun getInputStream(): Nothing = throw AssertionError("Unexpected response read")
        override fun getCipherSuite() = "stub"
        override fun getLocalCertificates(): Array<Certificate>? = null
        override fun getServerCertificates() = emptyArray<Certificate>()
    }
}
