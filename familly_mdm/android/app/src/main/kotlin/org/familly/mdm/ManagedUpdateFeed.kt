package org.familly.mdm

import org.json.JSONObject
import org.json.JSONTokener
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InterruptedIOException
import java.io.OutputStream
import java.net.URI
import java.net.URL
import java.security.DigestOutputStream
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

internal data class ManagedPackage(
    val packageName: String,
    val versionCode: Long,
    val versionName: String,
    val certificateSha256: String,
    val debuggable: Boolean,
)

internal data class ManagedRelease(
    val target: ManagedPackage,
    val sizeBytes: Long,
    val sha256: String,
    val downloadUrl: String,
) {
    fun verifyArchive(actual: ManagedPackage) {
        require(actual == target) { "L’APK ne correspond pas à la mise à jour attendue." }
    }
}

internal fun ByteArray.updateHex() = joinToString("") { "%02x".format(it) }

/** Only the configured HTTPS server can supply bytes. Trust comes from the installed APK. */
internal class ManagedUpdateFeed(
    baseUrl: String,
    private val open: (URL) -> HttpsURLConnection = { it.openConnection() as HttpsURLConnection },
) {
    private val base = URI(baseUrl).run {
        require(scheme.equals("https", true) && !host.isNullOrBlank() &&
            rawUserInfo == null && rawQuery == null && rawFragment == null &&
            !rawAuthority.endsWith(':') && (port == -1 || port in 1..65535)
        ) { "Adresse de mise à jour invalide." }
        toASCIIString().trimEnd('/')
    }

    fun fetch(current: ManagedPackage, apk: File): ManagedRelease? {
        require(!current.debuggable)
        val response = ByteArrayOutputStream()
        get("$base/version.json", 16 * 1024L, response)
        val reader = JSONTokener(response.toString("UTF-8"))
        val json = reader.nextValue() as? JSONObject ?: error("Version illisible.")
        require(reader.nextClean() == '\u0000')
        require(json.get("packageName") == current.packageName)
        require(json.get("certificateSha256") == current.certificateSha256)
        val code = json.integer("versionCode")
        require(code in 1L..Int.MAX_VALUE.toLong())
        if (code <= current.versionCode) return null

        val name = json.get("versionName") as? String ?: error("Nom de version absent.")
        require(name.isNotBlank())
        val size = json.integer("sizeBytes")
        require(size in 1L..200L * 1024 * 1024)
        val hash = json.get("sha256") as? String ?: error("Empreinte absente.")
        require(hash.matches(Regex("[0-9a-f]{64}")))
        val url = "$base/familly-mdm-$code-${hash.take(12)}.apk"
        require(json.get("downloadUrl") == url)

        val digest = MessageDigest.getInstance("SHA-256")
        DigestOutputStream(apk.outputStream(), digest).use { get(url, size, it) }
        require(apk.length() == size && digest.digest().updateHex() == hash) {
            "Taille ou empreinte de la mise à jour incorrecte."
        }
        return ManagedRelease(current.copy(versionCode = code, versionName = name), size, hash, url)
    }

    // JSONObject.getLong also accepts decimal values and numeric strings.
    private fun JSONObject.integer(key: String): Long = when (val value = get(key)) {
        is Long -> value
        is Int -> value.toLong()
        else -> error("Entier attendu pour $key.")
    }

    private fun get(url: String, limit: Long, destination: OutputStream) {
        val connection = open(URI(url).toURL())
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 10_000
            connection.readTimeout = 20_000
            connection.setRequestProperty("Accept-Encoding", "identity")
            check(connection.responseCode == 200) { "Échec du téléchargement de la mise à jour." }
            val length = connection.contentLengthLong
            require(length <= limit)
            val start = System.nanoTime()
            var total = 0L
            connection.inputStream.use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    if (Thread.currentThread().isInterrupted || System.nanoTime() - start > 240_000_000_000L) {
                        throw InterruptedIOException("Téléchargement interrompu.")
                    }
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    require(total <= limit)
                    destination.write(buffer, 0, count)
                }
            }
            require(length == -1L || total == length)
        } finally {
            connection.disconnect()
        }
    }
}
