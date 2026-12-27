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
    internal val open: (URL) -> HttpsURLConnection,
) {
    companion object {
        const val DEFAULT_ORIGIN = "https://mdm.corevault.fr"
        const val DEFAULT_SYNC_SECONDS = 5
        val syncRange = 2..30
        private val ID = Regex("[0-9a-f]{32}")
        private val TAG = Regex("\"[0-9a-f]{64}\"")
        private const val MAX_MESSAGES = 32
        private const val MAX_SCREEN = 256 * 1024
        private const val MAX_BYTES = 8192
        private const val MAX_RESPONSE = 2 + MAX_MESSAGES * (6 * MAX_BYTES + 4)
        private fun validMessage(value: String) = value.length in 1..MAX_BYTES && value.all { it.code < 128 }
        private fun validToken(value: String) = value.length >= 32 && value.all { it.code in 33..126 }
    }

    constructor(context: Context) : this(File(context.noBackupFilesDir, "relay.conf"), {
        it.openConnection() as HttpsURLConnection
    })

    val server: String get() = credentials()?.base ?: DEFAULT_ORIGIN
    val configured: Boolean get() = file.isFile && credentials() != null

    internal fun authorization(server: String, auth: String): String {
        val config = checkNotNull(credentials())
        check(config.base == server)
        return config.secret?.let { "Bearer $it" } ?: "Familly $auth"
    }

    /** Enrolling on the default relay must also persist an explicit configuration. */
    internal fun configureFamily(server: String?, beforeSwitch: () -> Unit = {}): Boolean {
        val target = requireNotNull(baseUrl(server?.trim() ?: this.server)) {
            "Indiquez une adresse HTTPS sans identifiants, paramètres ni fragment."
        }
        if (configured && target == this.server) return false
        if (target != this.server) beforeSwitch()
        configure(target, "")
        return true
    }

    fun configure(server: String, token: String) {
        val base = server.trim()
        try {
            if (base.isEmpty()) {
                Files.deleteIfExists(file.toPath())
                return
            }
            val url = baseUrl(base)
            requireNotNull(url) { "Indiquez une adresse HTTPS sans identifiants, paramètres ni fragment." }
            val secret = token.takeIf { it.isNotBlank() }
                ?: credentials()?.takeIf { it.base == url }?.secret
            require(secret == null || validToken(secret)) { "Jeton du relais invalide." }

            val temp = File.createTempFile("relay", ".tmp", file.parentFile)
            try {
                temp.writeText(if (secret == null) url else "$url\n$secret")
                Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE)
            } finally {
                temp.delete()
            }
        } catch (_: IOException) {
            error("Impossible d’enregistrer la configuration du relais.")
        }
    }

    fun put(channel: String, direction: String, id: String, message: String, auth: String = channel) {
        require(ID.matches(id)) { "Identifiant du message invalide." }
        require(validMessage(message)) { "Message du relais invalide ou trop volumineux." }
        exchange("${route(channel, direction)}/$id", message, auth)
    }

    internal fun sharedTime(link: FamilyLink, server: String, request: org.json.JSONObject): org.json.JSONObject {
        val auth = link.appSecret("auth").updateHex()
        return exchange("/v1/families/time", "PUT", request.toString().toByteArray(), "application/json",
            5000, server, auth, prepare = { it.setRequestProperty("Authorization", "FamillyApps $auth") }) { connection, status ->
            if (status != 200) throw RelayError("Compteur indisponible.")
            parseUpdateObject(readBody(connection, 20000, 6_000_000_000L))
        }
    }

    // A signal can only request another authenticated exchange, never grant time.
    internal fun timeChanged(link: FamilyLink, server: String, revision: String): Boolean {
        require(revision.matches(Regex("[0-9a-f]{64}")))
        val auth = link.appSecret("auth").updateHex()
        return exchange("/v1/families/time-live/$revision", "GET", null, "application/json",
            5000, server, auth, prepare = {
                it.readTimeout = 12_000
                it.setRequestProperty("Authorization", "FamillyApps $auth")
            }) { connection, status ->
            when (status) {
                404 -> true // Removed from the family. Confirm via the regular time endpoint.
                200 -> parseUpdateObject(readBody(connection, 512, 2_000_000_000L))
                    .getString("revision") != revision
                else -> throw RelayError("Suivi du compteur indisponible.")
            }
        }
    }

    internal fun appCatalogs(link: FamilyLink, server: String, publish: ByteArray? = null): AppCatalogs? {
        require(publish == null || publish.size <= 262144)
        val auth = link.appSecret("auth").updateHex()
        return exchange("/v1/families/apps", if (publish == null) "GET" else "PUT",
            publish, "application/json", 10000, server, auth,
            prepare = { it.setRequestProperty("Authorization", "FamillyApps $auth") }) { connection, status ->
            when {
                publish != null && status == 204 -> null
                publish == null && status == 404 -> null
                publish == null && status == 200 ->
                    AppCatalogs(link, parseUpdateObject(readBody(connection, 2 * 1024 * 1024, 15_000_000_000L)))
                else -> throw RelayError("Catalogue des applications indisponible (HTTP $status).")
            }
        }
    }

    internal fun groupProfiles(link: FamilyLink, server: String, publish: ByteArray? = null): org.json.JSONObject? {
        require(publish == null || publish.size <= 262144)
        val auth = link.appSecret("auth").updateHex()
        return exchange("/v1/families/profiles", if (publish == null) "GET" else "PUT",
            publish, "application/json", 5000, server, auth,
            prepare = { it.setRequestProperty("Authorization", "FamillyApps $auth") }) { connection, status ->
            when {
                publish != null && status == 204 -> null
                publish == null && status == 404 -> null // Ungrouped device or older relay.
                publish == null && status == 200 ->
                    parseUpdateObject(readBody(connection, 262144, 6_000_000_000L))
                else -> throw RelayError("Profils du groupe indisponibles (HTTP $status).")
            }
        }
    }

    private fun managedPlayPath(link: FamilyLink, id: String): String {
        require(FamilyLink.managedRequestId.matches(id)) { "Identifiant de demande invalide." }
        return "/v1/${link.channel}/managed-play/${id.replace("-", "")}"
    }

    internal fun putManagedPlay(link: FamilyLink, id: String, target: String, name: String, answer: String) {
        check(configured) { "Configurez le relais familial pour utiliser Google Play géré." }
        val (issued, proof) = link.managedPlayProof(id, target, name, answer)
        exchange(managedPlayPath(link, id), "PUT", answer.toByteArray(Charsets.US_ASCII), "text/plain", 20_000, null,
            link.relayCredential, prepare = { connection ->
                connection.setRequestProperty("X-Familly-Package", name)
                connection.setRequestProperty("X-Familly-Issued", issued.toString())
                connection.setRequestProperty("X-Familly-Proof", proof)
            }) { _, status ->
            when (status) {
                204 -> Unit
                409 -> throw DecisionConflict()
                404 -> throw RelayError("Google Play géré est indisponible sur ce relais ou pour ce téléphone.")
                422 -> throw RelayError("La demande est absente du relais. Synchronisez d’abord le téléphone de l’enfant.")
                503 -> throw RelayError("Google Play géré est temporairement indisponible. Réessayez la synchronisation.")
                else -> throw RelayError("Échec de l’envoi à Google Play géré (HTTP $status).")
            }
        }
    }

    // Applying a policy is not proof of installation. Only Android can report success.
    internal fun managedPlayStatus(link: FamilyLink, id: String, server: String): String? =
        exchange(managedPlayPath(link, id), "GET", null, "text/plain", 3000, server, link.relayCredential) { connection, status ->
            if (status != 200 || connection.contentType?.substringBefore(';') != "text/plain") null
            else readBody(connection, 7, 3_000_000_000L).toString(Charsets.US_ASCII)
                .takeIf { it == "queued" || it == "applied" || it == "failed" }
        }

    fun get(channel: String, direction: String, auth: String = channel,
            server: String? = null, onTag: (String?) -> Unit = {}): List<String> =
        exchange(route(channel, direction), "GET", null, "text/plain", 7000, server, auth) { connection, status ->
            if (status != 200) throw RelayError("Réponse inattendue du relais (HTTP $status).")
            readMessages(connection).also { onTag(connection.getHeaderField("ETag")?.takeIf(TAG::matches)) }
        }

    // The signal never contains a command. Only the authenticated mailbox can supply one.
    // A missing endpoint means the server predates Pub/Sub and requires periodic reads.
    internal fun subscribe(channel: String, direction: String, auth: String, server: String,
                           tag: String?, seconds: Int): String? {
        require(seconds in syncRange && (tag == null || TAG.matches(tag)))
        return exchange(route(channel, direction, subscribe = true), "GET", null, "text/plain", 7000, server, auth,
            prepare = { connection ->
                connection.readTimeout = (seconds + 7) * 1000
                connection.setRequestProperty("Prefer", "wait=$seconds")
                if (tag != null) connection.setRequestProperty("If-None-Match", tag)
            }) { connection, status ->
            when (status) {
                304 -> tag ?: throw RelayError()
                204 -> connection.getHeaderField("ETag")?.takeIf { TAG.matches(it) && it != tag }
                    ?: throw RelayError()
                404, 429 -> null
                else -> throw RelayError("Réponse inattendue du relais (HTTP $status).")
            }
        }
    }

    /** A null installation ID removes just this parent's subscription. */
    internal fun push(channel: String, device: String, installation: String?, auth: String = channel) {
        require(ID.matches(channel) && ID.matches(device))
        require(installation == null || installation == "poll")
        exchange("/v1/$channel/push/$device", installation?.let { "redis:$it" } ?: "off", auth)
    }

    internal fun pollPush(channel: String, device: String, auth: String = channel): Boolean {
        require(ID.matches(channel) && ID.matches(device))
        return exchange("/v1/$channel/push/$device", "GET", null, "text/plain", 7000, null, auth) { _, status ->
            when (status) {
                200 -> true
                204 -> false
                503 -> throw PushUnavailable()
                else -> throw RelayError("Réponse inattendue du relais (HTTP $status).")
            }
        }
    }

    private fun route(channel: String, direction: String, subscribe: Boolean = false): String {
        require(ID.matches(channel) && (direction == "requests" || direction == "answers")) {
            "Canal de communication invalide."
        }
        return if (subscribe) "/v1/$channel/pub/sub/$direction" else "/v1/$channel/$direction"
    }

    private class Credentials(val base: String, val secret: String?)

    private fun credentials(): Credentials? {
        if (!file.exists()) return Credentials(DEFAULT_ORIGIN, null)
        val lines = try {
            file.readLines()
        } catch (_: IOException) {
            error("Impossible de lire la configuration du relais.")
        }
        if (lines.size !in 1..2 || lines.size == 2 && !validToken(lines[1])) return null
        return Credentials(baseUrl(lines[0]) ?: return null, lines.getOrNull(1))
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

    internal fun putScreen(channel: String, frame: ByteArray, server: String, auth: String = channel) {
        require(frame.size in 37..MAX_SCREEN)
        screen(channel, "PUT", frame, server, auth)
    }

    internal fun clearScreen(channel: String, server: String, auth: String = channel) {
        screen(channel, "DELETE", null, server, auth)
    }

    internal data class ScreenRead(val frame: ByteArray?, val tag: String?)

    internal fun getScreen(channel: String, auth: String = channel, previous: String? = null) =
        screen(channel, "GET", null, null, auth, previous)

    internal fun hasScreenViewer(channel: String, server: String, auth: String): Boolean {
        require(ID.matches(channel)) { "Téléphone inconnu." }
        return exchange("/v1/$channel/screen/viewer", "GET", null, "text/plain", 3000, server, auth) { connection, status ->
            when (status) {
                204 -> false
                200 -> {
                    if (connection.contentType?.substringBefore(';') != "text/plain" ||
                        !readBody(connection, 6, 3_000_000_000L).contentEquals("active".toByteArray())) throw RelayError()
                    true
                }
                404 -> throw RelayError("Mettez à jour le relais pour le partage prolongé ou choisissez 2 minutes.")
                else -> throw RelayError("Partage indisponible sur ce relais (HTTP $status).")
            }
        }
    }

    private fun screen(channel: String, method: String, frame: ByteArray?, server: String?, auth: String,
                       previous: String? = null): ScreenRead? {
        require(ID.matches(channel)) { "Téléphone inconnu." }
        require(previous == null || TAG.matches(previous))
        return exchange("/v1/$channel/screen", method, frame, "application/octet-stream", 3000, server, auth,
            prepare = { connection ->
                if (method == "GET") {
                    connection.setRequestProperty("Prefer", "wait=1")
                    if (previous != null) connection.setRequestProperty("If-None-Match", previous)
                }
            }) { connection, status ->
            val tag = connection.getHeaderField("ETag")?.takeIf(TAG::matches)
            when {
                status == 204 -> null
                status == 304 && previous != null && previous == tag -> ScreenRead(null, tag)
                status == 404 || status == 413 -> throw RelayError("Mettez à jour le relais pour le partage d’écran.")
                method == "GET" && status == 200 && connection.contentType?.substringBefore(';') == "application/octet-stream" ->
                    ScreenRead(readBody(connection, MAX_SCREEN, 5_000_000_000L).also {
                        if (it.size < 37) throw RelayError()
                    }, tag)
                else -> throw RelayError("Partage indisponible sur ce relais (HTTP $status).")
            }
        }
    }

    private fun exchange(path: String, message: String, auth: String) =
        exchange(path, "PUT", message.toByteArray(Charsets.US_ASCII),
            "text/plain", 7000, null, auth) { connection, status ->
            when {
                status == 503 && "/push/" in path -> throw PushUnavailable()
                status == 409 && "/answers/" in path -> throw DecisionConflict()
                status == 204 -> Unit
                else -> throw RelayError("Réponse inattendue du relais (HTTP $status).")
            }
        }

    private fun <T> exchange(
        path: String, method: String, body: ByteArray?, type: String, timeout: Int, expectedServer: String?, auth: String,
        prepare: (HttpsURLConnection) -> Unit = {},
        response: (HttpsURLConnection, Int) -> T,
    ): T {
        require(auth.matches(Regex("[0-9a-f]{32}|[0-9a-f]{64}"))) { "Association invalide." }
        val config = credentials() ?: error("Configurez d’abord le relais.")
        check(expectedServer == null || config.base == expectedServer) { "Le relais a changé." }
        try {
            val connection = open(URI(config.base + path).toURL())
            try {
                connection.instanceFollowRedirects = false
                connection.useCaches = false
                connection.connectTimeout = timeout
                connection.readTimeout = timeout
                connection.requestMethod = method
                connection.setRequestProperty(
                    "Authorization", config.secret?.let { "Bearer $it" } ?: "Familly $auth"
                )
                prepare(connection)
                if (body != null) {
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", type)
                    connection.setFixedLengthStreamingMode(body.size)
                    connection.outputStream.use { it.write(body) }
                }
                val status = connection.responseCode
                if (status == 403 && "/managed-play/" in path) {
                    throw RelayError("Le relais a refusé cette autorisation. Vérifiez la configuration de Google Play géré.")
                }
                if (status == 401 || status == 403) throw RelayError("Le relais a refusé le jeton.")
                return response(connection, status)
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

    private fun readBody(connection: HttpsURLConnection, limit: Int, deadlineNanos: Long): ByteArray {
        if (connection.contentLengthLong > limit) throw RelayError()
        val response = ByteArrayOutputStream()
        val start = System.nanoTime()
        connection.inputStream.use { stream ->
            val buffer = ByteArray(8192)
            while (true) {
                if (System.nanoTime() - start > deadlineNanos) throw SocketTimeoutException()
                val n = stream.read(buffer)
                if (n == -1) break
                if (response.size() + n > limit) throw RelayError()
                response.write(buffer, 0, n)
            }
        }
        return response.toByteArray()
    }

    private fun readMessages(connection: HttpsURLConnection): List<String> {
        val messages = mutableListOf<String>()
        val bytes = readBody(connection, MAX_RESPONSE, 15_000_000_000L)
        JsonReader(bytes.inputStream().reader(Charsets.US_ASCII)).use { reader ->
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

    internal class DecisionConflict : RelayError("Un autre parent a déjà répondu à cette demande.")

    internal open class RelayError(message: String = "Réponse du relais invalide ou trop volumineuse.") :
        IllegalStateException(message)

}
