package org.familly.mdm

import android.content.Context
import android.os.Build
import android.util.JsonReader
import android.util.JsonToken
import java.io.File
import java.io.InterruptedIOException
import java.security.MessageDigest
import java.util.jar.JarFile

internal data class FdroidRelease(
    val packageName: String,
    val apkName: String,
    val versionCode: Long,
    val sha256: String,
    val signer: String,
    val size: Long,
)

/** Call on a download worker. Neither a package lookup nor a search term leaves the device. */
internal class FdroidIndex(context: Context) {
    private val cache = File(context.cacheDir, "fdroid-index-v1.jar")

    private companion object {
        // https://f-droid.org/en/docs/Running_a_Mirror/
        const val CERTIFICATE = "43238d512c1e5eb2d6569f4a3afbf5523418b82e0a3ed1552770abb9a9c9ccab"
        const val MAX_JAR = 48L * 1024 * 1024
        const val MAX_JSON = 192L * 1024 * 1024
        const val MAX_APK = 200L * 1024 * 1024
        const val DAY = 86_400_000L
        const val INVALID = "Catalogue F-Droid invalide."
        val digest = Regex("[0-9a-f]{64}")
        val lock = Any()
        var current: Catalog? = null
    }

    // Keep only one compatible release per package, never the JSON or all the variants.
    private class Catalog(
        val file: File,
        val modified: Long,
        val expires: Long,
        val releases: Map<String, FdroidRelease>,
    )

    fun find(packageName: String): FdroidRelease? {
        if (!PlayStore.validPackage(packageName)) return null
        return synchronized(lock) { catalog().releases[packageName] }
    }

    private fun catalog(): Catalog {
        val now = System.currentTimeMillis()
        val modified = cache.lastModified()
        if (cache.isFile && now - modified in 0L until DAY) {
            current?.let {
                if (it.file == cache && it.modified == modified && now < it.expires) return it
            }
            try {
                return read(cache).also { current = it }
            } catch (e: InterruptedIOException) {
                throw e
            } catch (_: Exception) {
                // Corrupt, expired or no longer trusted. Redownload once.
            }
        }
        current = null
        cache.delete()
        val temp = File(cache.parentFile, cache.name + ".part")
        try {
            temp.outputStream().use {
                UpdateServer("https://f-droid.org").get("/repo/index-v1.jar", MAX_JAR, it)
            }
            val catalog = read(temp)
            check(temp.renameTo(cache)) { "Impossible d’enregistrer le catalogue F-Droid." }
            current = catalog
            return catalog
        } finally {
            temp.delete()
        }
    }

    private fun read(file: File): Catalog {
        check(file.length() in 1..MAX_JAR) { INVALID }
        return JarFile(file, true).use { jar ->
            check(jar.size() in 4..16) { INVALID }
            val entries = jar.entries().asSequence().toList()
            val index = checkNotNull(entries.singleOrNull { it.name == "index-v1.json" }) { INVALID }
            check(index.size in 1..MAX_JSON && entries.all {
                it === index || it.name.startsWith("META-INF/") && it.size in 0..65_536L
            }) { INVALID }

            // JarFile exposes the signer only after reading the entire entry. Authenticate
            // the actual JSON entry before letting the parser inspect any untrusted text.
            jar.getInputStream(index).use { input ->
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    check(count > 0 && total <= index.size) { INVALID }
                }
                check(total == index.size) { INVALID }
            }
            val certificate = checkNotNull(index.certificates?.singleOrNull()) { INVALID }
            val fingerprint = MessageDigest.getInstance("SHA-256").digest(certificate.encoded)
                .joinToString("") { "%02x".format(it) }
            check(fingerprint == CERTIFICATE) { "Signature du catalogue F-Droid incorrecte." }
            JsonReader(jar.getInputStream(index).bufferedReader(Charsets.UTF_8)).use {
                it.parse(file.lastModified())
            }
        }
    }

    private inline fun JsonReader.fields(read: (String) -> Unit) {
        beginObject()
        while (hasNext()) read(nextName())
        endObject()
    }

    private fun JsonReader.parse(modified: Long): Catalog {
        val suggestions = HashMap<String, Suggestion>()
        val releases = HashMap<String, FdroidRelease>()
        var expires = 0L
        var appsRead = false
        var packagesRead = false
        fields { key ->
            when (key) {
                "repo" -> {
                    check(expires == 0L) { INVALID }
                    expires = expiration()
                }
                "apps" -> {
                    check(!appsRead) { INVALID }
                    beginArray()
                    while (hasNext()) {
                        if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
                        readSuggestion(suggestions)
                    }
                    endArray()
                    appsRead = true
                }
                "packages" -> {
                    // The official v1 publisher writes apps before packages.
                    check(appsRead && !packagesRead) { INVALID }
                    fields { name ->
                        if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
                        val suggestion = suggestions.remove(name)
                        if (suggestion == null) skipValue()
                        else select(name, suggestion)?.let { releases[name] = it }
                    }
                    packagesRead = true
                }
                else -> skipValue()
            }
        }
        check(peek() == JsonToken.END_DOCUMENT && packagesRead && expires > 0) { INVALID }
        check(System.currentTimeMillis() < expires) { "Catalogue F-Droid expiré." }
        return Catalog(cache, modified, expires, releases)
    }

    private fun JsonReader.expiration(): Long {
        var address = ""
        var timestamp = 0L
        var days = 14L
        fields { key ->
            when (key) {
                "address" -> address = nextString()
                "timestamp" -> timestamp = nextLong()
                "maxage" -> days = nextLong()
                else -> skipValue()
            }
        }
        val now = System.currentTimeMillis()
        check(address == "https://f-droid.org/repo" && days > 0 &&
            timestamp in 1..now + 5 * 60_000L) { INVALID }
        val expiry = timestamp + minOf(days, 14L) * DAY
        check(now < expiry) { "Catalogue F-Droid expiré." }
        return expiry
    }

    private class Suggestion(val code: Long, val version: String)

    private fun JsonReader.readSuggestion(suggestions: MutableMap<String, Suggestion>) {
        var name = ""
        var code = 0L
        var version = ""
        var unsafe = false
        fields { key ->
            when (key) {
                "packageName" -> name = nextString()
                "suggestedVersionCode" -> code = nextString().toLongOrNull() ?: 0L
                "suggestedVersionName" -> version = nextString()
                "antiFeatures" -> unsafe = vulnerable()
                else -> skipValue()
            }
        }
        if (!unsafe && code > 0L && PlayStore.validPackage(name)) {
            suggestions[name] = Suggestion(code, version)
        }
    }

    private fun JsonReader.vulnerable(): Boolean {
        var unsafe = false
        beginArray()
        while (hasNext()) {
            if (nextString().equals("KnownVuln", ignoreCase = true)) unsafe = true
        }
        endArray()
        return unsafe
    }

    private fun JsonReader.abiRank(): Int {
        var best = Int.MAX_VALUE
        beginArray()
        if (!hasNext()) best = 0 // No native code.
        while (hasNext()) {
            val rank = Build.SUPPORTED_ABIS.indexOf(nextString())
            if (rank >= 0) best = minOf(rank, best)
        }
        endArray()
        return best
    }

    private fun JsonReader.select(name: String, suggestion: Suggestion): FdroidRelease? {
        var best: FdroidRelease? = null
        var bestRank = Int.MAX_VALUE
        beginArray()
        while (hasNext()) {
            var id = ""
            var apk = ""
            var code = 0L
            var version = ""
            var minSdk = 1
            var maxSdk = Int.MAX_VALUE
            var rank = 0
            var sha256 = ""
            var hashType = ""
            var signer = ""
            var size = 0L
            var unsafe = false
            fields { key ->
                when (key) {
                    "packageName" -> id = nextString()
                    "apkName" -> apk = nextString()
                    "versionCode" -> code = nextLong()
                    "versionName" -> version = nextString()
                    "minSdkVersion" -> minSdk = nextInt()
                    "maxSdkVersion" -> maxSdk = nextInt()
                    "nativecode" -> rank = abiRank()
                    "hash" -> sha256 = nextString().lowercase()
                    "hashType" -> hashType = nextString()
                    "signer" -> signer = nextString().lowercase()
                    "size" -> size = nextLong()
                    "antiFeatures" -> unsafe = vulnerable()
                    else -> skipValue()
                }
            }
            if (unsafe || id != name || code <= 0 || minSdk < 1 ||
                Build.VERSION.SDK_INT !in minSdk..maxSdk || rank == Int.MAX_VALUE ||
                hashType != "sha256" || !digest.matches(sha256) || !digest.matches(signer) ||
                size !in 1..MAX_APK) continue
            // Reproducible upstream builds can include the first seven hex digits of the signer.
            val base = "${name}_$code"
            if (apk != "$base.apk" && apk != "${base}_${signer.take(7)}.apk") continue
            // VLC, for example, has distinct version codes per ABI for one stable version.
            if (code != suggestion.code && (version.isEmpty() || version != suggestion.version)) continue
            if (rank < bestRank || rank == bestRank && code == suggestion.code &&
                best?.versionCode != suggestion.code) {
                best = FdroidRelease(name, apk, code, sha256, signer, size)
                bestRank = rank
            }
        }
        endArray()
        return best
    }
}
