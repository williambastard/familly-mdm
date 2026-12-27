package org.familly.mdm

import java.net.URL
import java.security.cert.Certificate
import javax.net.ssl.HttpsURLConnection
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ManagedUpdateFeedTest {
    @get:Rule val folder = TemporaryFolder()
    private val apk by lazy { folder.root.resolve("update.apk") }
    private val base = "https://updates.example:8443/android"
    private val digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private val url = "$base/familly-mdm-2-ba7816bf8f01.apk"
    private val current = ManagedPackage("org.familly.mdm", 1L, "1.0", "ab".repeat(32), false)
    private val requests = mutableListOf<UpdateResponse>()

    private fun manifest() = JSONObject()
        .put("packageName", current.packageName)
        .put("versionCode", 2)
        .put("versionName", "1.1")
        .put("certificateSha256", current.certificateSha256)
        .put("sizeBytes", 3)
        .put("sha256", digest)
        .put("downloadUrl", url)

    private fun feed(json: String = manifest().toString(), body: String = "abc",
                     status: Int = 200, apkStatus: Int = 200, length: Long = -1L) =
        ManagedUpdateFeed("$base/") { endpoint ->
            when (endpoint.toString()) {
                "$base/version.json" -> UpdateResponse(endpoint, json, status, -1L)
                url -> UpdateResponse(endpoint, body, apkStatus, length)
                else -> throw AssertionError("Unexpected URL: $endpoint")
            }.also { requests.add(it) }
        }

    @Test fun checksAvailabilityWithoutDownloadingTheApk() {
        val release = requireNotNull(feed().check(current))
        assertEquals(current.copy(versionCode = 2L, versionName = "1.1"), release.target)
        assertEquals(listOf("$base/version.json"), requests.map { it.url.toString() })
        assertTrue(requests.single().closed)
    }

    @Test fun distinguishesFailedChecksFromNoUpdate() {
        assertThrows(IllegalStateException::class.java) { feed(status = 503).check(current) }
        assertThrows(IllegalArgumentException::class.java) {
            feed().check(current.copy(certificateSha256 = "cd".repeat(32)))
        }
        assertTrue(requests.all { it.url.toString() == "$base/version.json" })
    }

    @Test fun parentChecksOnlyItsOwnFeedAndApk() {
        val parent = current.copy(packageName = "org.familly.mdm.parent")
        val parentUrl = url.replace("familly-mdm-", "familly-parent-")
        val metadata = manifest()
        val source = ManagedUpdateFeed(base) { endpoint ->
            assertEquals("$base/version-parent.json", endpoint.toString())
            UpdateResponse(endpoint, metadata.toString(), 200, -1L)
        }
        assertThrows(IllegalArgumentException::class.java) { source.check(parent) }
        metadata.put("packageName", parent.packageName)
        assertThrows(IllegalArgumentException::class.java) { source.check(parent) }
        metadata.put("downloadUrl", parentUrl)
        assertEquals(parentUrl, source.check(parent)?.downloadUrl)
    }

    @Test fun downloadsOnlyTheAdvertisedVersionAndChecksItsIdentity() {
        val source = feed()
        val release = requireNotNull(source.check(current))
        source.download(release, apk)
        assertEquals(listOf("$base/version.json", url), requests.map { it.url.toString() })
        assertTrue(requests.all { it.closed && !it.instanceFollowRedirects && !it.useCaches })
        assertEquals("abc", apk.readText())
        assertEquals(digest, release.sha256)
        assertEquals(3L, release.sizeBytes)
        assertEquals(url, release.downloadUrl)
        val target = ManagedPackage(current.packageName, 2L, "1.1", current.certificateSha256, false)
        release.verifyArchive(target)
        for (invalid in listOf(
            target.copy(packageName = "org.familly.sample"), target.copy(versionCode = 3L),
            target.copy(versionName = "1.2"), target.copy(certificateSha256 = "cd".repeat(32)),
            target.copy(debuggable = true),
        )) {
            assertThrows(Exception::class.java) { release.verifyArchive(invalid) }
        }
    }

    @Test fun neverDownloadsEqualOrOlderVersions() {
        for (code in listOf(2L, 3L)) {
            assertNull(feed().check(current.copy(versionCode = code)))
        }
        assertEquals(2, requests.size)
        assertTrue(requests.all { it.url.toString() == "$base/version.json" })
    }

    @Test fun skipsNetworkOnDebugInstallations() {
        assertThrows(IllegalArgumentException::class.java) {
            feed().check(current.copy(debuggable = true))
        }
        assertTrue(requests.isEmpty())
    }

    @Test fun rejectsUnsafeOriginsBeforeAnyRequest() {
        for (origin in listOf("http://updates.example", "https://user@updates.example",
            "https://updates.example:65536", "$base?debug", "$base#fragment")) {
            assertThrows(Exception::class.java) {
                ManagedUpdateFeed(origin) { throw AssertionError("Unexpected connection") }.check(current)
            }
        }
    }

    @Test fun rejectsUntrustedMetadataBeforeDownloading() {
        for ((key, value) in listOf(
            "downloadUrl" to url.replace("updates.example", "other.example"),
            "downloadUrl" to "$base/latest.apk", "downloadUrl" to "$url?other",
            "sha256" to digest.dropLast(1), "certificateSha256" to "cd".repeat(32),
            "packageName" to "org.familly.sample", "versionCode" to "2", "versionCode" to 2.5,
            "versionCode" to 2147483648L, "versionName" to "", "versionName" to 1,
            "versionName" to "1.1\n2", "versionName" to "1".repeat(101),
            "sizeBytes" to 0, "sizeBytes" to "3", "sizeBytes" to 209_715_201,
        )) {
            assertThrows(Exception::class.java) {
                feed(manifest().put(key, value).toString()).check(current)
            }
        }
        assertTrue(requests.all { it.url.toString() == "$base/version.json" })
    }

    @Test fun rejectsRedirectsOversizedResponsesTruncationAndDigestMismatch() {
        for (source in listOf(
            feed(status = 302), feed(apkStatus = 302), feed(status = 503),
            feed(json = manifest().toString() + " ".repeat(16 * 1024)),
            feed(json = manifest().toString() + "{}"), feed(length = 1),
            feed(length = Long.MAX_VALUE), feed(body = "abcd"), feed(body = "ab"), feed(body = "xyz"),
        )) {
            assertThrows(Exception::class.java) {
                source.download(requireNotNull(source.check(current)), apk)
            }
        }
        assertTrue(requests.all { it.closed && !it.instanceFollowRedirects })
    }
}

internal class UpdateResponse(url: URL, private val body: ByteArray, val status: Int, val length: Long) :
    HttpsURLConnection(url) {
    constructor(url: URL, text: String, status: Int, length: Long) : this(url, text.encodeToByteArray(), status, length)
    var closed = false
    override fun connect() = Unit
    override fun disconnect() { closed = true }
    override fun usingProxy() = false
    override fun getResponseCode() = status
    override fun getContentLengthLong() = length
    override fun getInputStream() = body.inputStream()
    override fun getCipherSuite() = "stub"
    override fun getLocalCertificates(): Array<Certificate>? = null
    override fun getServerCertificates() = emptyArray<Certificate>()
}
