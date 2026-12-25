package org.familly.mdm

import android.content.Context
import android.util.JsonReader
import android.util.JsonToken
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.SocketTimeoutException
import java.net.URI
import java.net.URISyntaxException
import java.net.URL
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import javax.net.ssl.HttpsURLConnection

/** Call from the background worker. Requests and decisions stay encrypted. */
class FamilyRelay internal constructor(
    private val file: File,
    private val open: (URL) -> HttpsURLConnection,
) {
    constructor(context: Context) : this(File(context.noBackupFilesDir, "relay.conf"), {
        it.openConnection() as HttpsURLConnection
    })

    val server: String get() = credentials()?.base.orEmpty()
    val configured: Boolean get() = credentials() != null

    fun configure(server: String, token: String) {
        val base = server.trim()
        try {
            if (base.isEmpty()) {
                Files.deleteIfExists(file.toPath())
                return
            }
            val url = baseUrl(base)
            requireNotNull(url) { "Indiquez une adresse HTTPS sans identifiants, paramètres ni fragment." }
            val secret = if (token.isBlank()) {
                credentials()?.takeIf { it.base == url }?.secret
            } else token
            require(secret != null && validToken(secret)) {
                "Saisissez un jeton d’au moins 32 caractères ASCII visibles, sans espace."
            }

            val temp = File.createTempFile("relay", ".tmp", file.parentFile)
            try {
                temp.writeText("$url\n$secret")
                Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE)
            } finally {
                temp.delete()
            }
        } catch (_: IOException) {
            error("Impossible d’enregistrer la configuration du relais.")
        }
    }

    fun put(channel: String, direction: String, id: String, message: String) {
        require(ID.matches(id)) { "Identifiant du message invalide." }
        require(validMessage(message)) { "Message du relais invalide ou trop volumineux." }
        exchange("${route(channel, direction)}/$id", message)
    }

    fun get(channel: String, direction: String): List<String> =
        exchange(route(channel, direction), null)

    /** A null installation ID removes just this parent's subscription. */
    internal fun push(channel: String, device: String, installation: String?) {
        require(ID.matches(channel) && ID.matches(device))
        require(installation == null || Regex("[A-Za-z0-9_-]{22}").matches(installation))
        exchange("/v1/$channel/push/$device", installation?.let { "fcm:$it" } ?: "off")
    }

    private fun route(channel: String, direction: String): String {
        require(ID.matches(channel) && (direction == "requests" || direction == "answers")) {
            "Canal de communication invalide."
        }
        return "/v1/$channel/$direction"
    }

    private class Credentials(val base: String, val secret: String)

    private fun credentials(): Credentials? {
        if (!file.exists()) return null
        val lines = try {
            file.readLines()
        } catch (_: IOException) {
            error("Impossible de lire la configuration du relais.")
        }
        if (lines.size != 2 || !validToken(lines[1])) return null
        return Credentials(baseUrl(lines[0]) ?: return null, lines[1])
    }

    private fun baseUrl(value: String): String? {
        val uri = try {
            URI(value)
        } catch (_: URISyntaxException) {
            return null
        }
        if (!uri.scheme.equals("https", true) || uri.host.isNullOrEmpty() ||
            uri.rawUserInfo != null || uri.rawQuery != null || uri.rawFragment != null ||
            (uri.port != -1 && uri.port !in 1..65535)
        ) return null
        return uri.toASCIIString().trimEnd('/')
    }

    private fun exchange(path: String, message: String?): List<String> {
        val config = credentials() ?: error("Configurez d’abord le relais.")
        try {
            val connection = open(URI(config.base + path).toURL())
            try {
                connection.instanceFollowRedirects = false
                connection.useCaches = false
                connection.connectTimeout = 7_000
                connection.readTimeout = 7_000
                connection.setRequestProperty("Authorization", "Bearer ${config.secret}")
                if (message != null) {
                    connection.requestMethod = "PUT"
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "text/plain")
                    val body = message.toByteArray(Charsets.US_ASCII)
                    connection.setFixedLengthStreamingMode(body.size)
                    connection.outputStream.use { it.write(body) }
                }
                val status = connection.responseCode
                if (status == 401 || status == 403) throw RelayError("Le relais a refusé le jeton.")
                if (status == 503 && "/push/" in path) throw PushUnavailable()
                if (message != null && status == 204) return emptyList()
                if (message == null && status == 200) return readMessages(connection)
                throw RelayError("Réponse inattendue du relais (HTTP $status).")
            } finally {
                connection.disconnect()
            }
        } catch (e: RelayError) {
            throw e
        } catch (_: SocketTimeoutException) {
            error("Le relais n’a pas répondu à temps.")
        } catch (_: Exception) {
            // Network and parser exceptions may include private URLs or response text.
            error("Échec de la communication avec le relais. Vérifiez le réseau et l’adresse HTTPS.")
        }
    }

    private fun readMessages(connection: HttpsURLConnection): List<String> {
        if (connection.contentLengthLong > MAX_RESPONSE) throw RelayError()
        val response = ByteArrayOutputStream()
        val start = System.nanoTime()
        connection.inputStream.use { stream ->
            val buffer = ByteArray(8192)
            while (true) {
                if (System.nanoTime() - start > 15_000_000_000L) throw SocketTimeoutException()
                val n = stream.read(buffer)
                if (n == -1) break
                if (response.size() + n > MAX_RESPONSE) throw RelayError()
                response.write(buffer, 0, n)
            }
        }
        val messages = mutableListOf<String>()
        JsonReader(response.toString("US-ASCII").reader()).use { reader ->
            reader.beginArray()
            while (reader.hasNext()) {
                if (messages.size == MAX_MESSAGES || reader.peek() != JsonToken.STRING) throw RelayError()
                val value = reader.nextString()
                if (!validMessage(value)) throw RelayError()
                messages.add(value)
            }
            reader.endArray()
            if (reader.peek() != JsonToken.END_DOCUMENT) throw RelayError()
        }
        return messages
    }

    internal class PushUnavailable : RelayError("Notifications Android indisponibles sur ce relais.")

    internal open class RelayError(message: String = "Réponse du relais invalide ou trop volumineuse.") :
        IllegalStateException(message)

    private companion object {
        val ID = Regex("[0-9a-f]{32}")
        const val MAX_MESSAGES = 32
        const val MAX_BYTES = 8192
        // A JSON-escaped ASCII byte takes at most six characters.
        const val MAX_RESPONSE = 2 + MAX_MESSAGES * (6 * MAX_BYTES + 4)
        fun validMessage(value: String) = value.length in 1..MAX_BYTES && value.all { it.code < 128 }
        fun validToken(value: String) = value.length >= 32 && value.all { it.code in 33..126 }
    }
}
