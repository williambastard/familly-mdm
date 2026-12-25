package org.familly.mdm

import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.InterruptedIOException
import java.io.OutputStream
import java.net.URI
import java.net.URL
import javax.net.ssl.HttpsURLConnection

internal fun ByteArray.updateHex() = joinToString("") { "%02x".format(it) }

/** Both update feeds use fixed paths below the configured MDM origin. */
internal class UpdateServer(
    baseUrl: String,
    private val open: (URL) -> HttpsURLConnection = { it.openConnection() as HttpsURLConnection },
) {
    val base = URI(baseUrl).run {
        require(scheme.equals("https", true) && !host.isNullOrBlank() &&
            rawUserInfo == null && rawQuery == null && rawFragment == null &&
            !rawAuthority.endsWith(':') && (port == -1 || port in 1..65535)
        ) { "Adresse de mise à jour invalide." }
        toASCIIString().trimEnd('/')
    }

    fun metadata(path: String): JSONObject {
        val response = ByteArrayOutputStream()
        get(path, 16 * 1024L, response)
        return parseUpdateObject(response.toByteArray())
    }

    fun get(path: String, limit: Long, destination: OutputStream) {
        require(path.startsWith('/') && !path.contains(".."))
        val connection = open(URI(base + path).toURL())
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
