package org.familly.mdm

import android.util.JsonReader
import android.util.JsonToken
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.io.InterruptedIOException
import java.net.URI
import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.HttpsURLConnection

internal data class ArchiveRelease(
    val name: String,
    val version: Long,
    val signer: String,
    val files: List<File>,
    val installedAt: Long = 0L,
)

internal data class ArchiveInfo(
    val name: String,
    val version: Long,
    val signer: String,
    val size: Long,
    internal val envelope: String,
)

/** One random 32-byte secret per family and package. Only a separate derived
 * credential goes to the relay, along with public transfer metadata. */
internal class ApkArchiveClient(
    private val server: String, private val link: FamilyLink, private val secret: ByteArray,
    private val relay: FamilyRelay,
) {
    private companion object {
        const val CHUNK = 4 * 1024 * 1024
        const val MAX_CHUNKS = 128
        const val MAX_FILES = 128
        const val MAX_SIZE = 512L * 1024 * 1024
        const val MAX_MANIFEST = 64 * 1024
        const val MAX_ROOT = MAX_MANIFEST + 1024
        const val NONCE = 12
        const val OVERHEAD = NONCE + 16
        const val DOMAIN = "familly/apks/v1"
        const val INVALID = "Archive d’application invalide."
        const val REVOKED = "Le transfert de cette application n’est plus autorisé."
        val random = SecureRandom()
        val hex32 = Regex("[0-9a-f]{32}")
        val hex64 = Regex("[0-9a-f]{64}")
        val positive = Regex("[1-9][0-9]{0,18}")
        val base64 = Regex("[A-Za-z0-9_-]+")
        val encoder = Base64.getUrlEncoder().withoutPadding()
        fun sha256() = MessageDigest.getInstance("SHA-256")
        fun chunks(size: Long) = ((size + CHUNK - 1) / CHUNK).toInt()
    }

    private data class Transfer(val version: Long, val upload: String, val count: Int)
    private data class Part(val size: Long, val digest: ByteArray)
    private data class Manifest(val info: ArchiveInfo, val transfer: Transfer, val parts: List<Part>)

    init {
        require(secret.size == 32 && hex32.matches(link.channel)) { INVALID }
    }

    private fun derive(purpose: String) = Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(secret, "HmacSHA256"))
        doFinal("$DOMAIN/$purpose".toByteArray(Charsets.UTF_8))
    }

    private val key = SecretKeySpec(derive("encryption"), "AES")
    private val credential = derive("authentication")
    private val archiveHeader = credential.updateHex()
    private val slot = sha256().digest(credential).updateHex().take(32)
    private val root = URI(server).run {
        require(scheme.equals("https", true) && !host.isNullOrBlank() && rawUserInfo == null &&
            rawQuery == null && rawFragment == null && !rawAuthority.endsWith(':') &&
            (port == -1 || port in 1..65535)) { "Adresse du relais invalide." }
        toASCIIString().trimEnd('/') + "/v1/${link.channel}/apks/$slot"
    }

    // The slot identifies the family and package across different authorized channels.
    private fun cipher(mode: Int, nonce: ByteArray, transfer: Transfer, piece: String): Cipher {
        val aad = "$DOMAIN\n$slot\n${transfer.version}\n${transfer.upload}\n${transfer.count}\n$piece"
        return Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(mode, key, GCMParameterSpec(128, nonce, 0, NONCE))
            updateAAD(aad.toByteArray(Charsets.UTF_8))
        }
    }

    private fun seal(bytes: ByteArray, length: Int, transfer: Transfer, piece: String): ByteArray {
        val nonce = ByteArray(NONCE).also(random::nextBytes)
        val result = ByteArray(length + OVERHEAD)
        nonce.copyInto(result)
        val encrypted = cipher(Cipher.ENCRYPT_MODE, nonce, transfer, piece)
            .doFinal(bytes, 0, length, result, NONCE)
        check(encrypted + NONCE == result.size) { INVALID }
        return result
    }

    private fun open(bytes: ByteArray, transfer: Transfer, piece: String): ByteArray {
        check(bytes.size > OVERHEAD) { INVALID }
        return try {
            cipher(Cipher.DECRYPT_MODE, bytes, transfer, piece)
                .doFinal(bytes, NONCE, bytes.size - NONCE)
        } catch (_: GeneralSecurityException) {
            throw IOException(INVALID)
        }
    }

    fun latest(): ArchiveInfo? {
        val bytes = exchange() ?: return null
        return manifest(String(bytes, Charsets.UTF_8)).info
    }

    fun upload(release: ArchiveRelease, stillAllowed: () -> Boolean = { true }): Boolean {
        require(PlayStore.validPackage(release.name) && release.version > 0 &&
            hex64.matches(release.signer.lowercase()) && release.files.size in 1..MAX_FILES) { INVALID }
        val files = release.files.toList()
        val sizes = files.map {
            val size = it.length()
            require(it.isFile && size in 1L..MAX_SIZE) { INVALID }
            size
        }
        val total = sizes.sum()
        require(total in 1L..MAX_SIZE) { INVALID }
        val transfer = Transfer(release.version, ByteArray(16).also(random::nextBytes).updateHex(), chunks(total))
        val parts = ArrayList<Part>(files.size)
        val buffer = ByteArray(minOf(CHUNK.toLong(), total).toInt())
        var index = 0
        var used = 0
        // Pack across file boundaries. Only the very last chunk may be short.
        for ((i, file) in files.withIndex()) {
            val hash = sha256()
            file.inputStream().use { input ->
                var remaining = sizes[i]
                while (remaining > 0) {
                    val read = input.read(buffer, used, minOf(remaining.toInt(), buffer.size - used))
                    check(read > 0) { INVALID }
                    hash.update(buffer, used, read)
                    used += read
                    remaining -= read
                    if (used == buffer.size || i == files.lastIndex && remaining == 0L) {
                        val body = seal(buffer, used, transfer, index.toString())
                        check(stillAllowed()) { REVOKED }
                        if (exchange("/${transfer.upload}/$index", body) == null) return false
                        index++
                        used = 0
                    }
                }
                check(input.read() == -1) { INVALID }
            }
            parts += Part(sizes[i], hash.digest())
        }
        check(index == transfer.count && used == 0) { INVALID }
        val plain = ByteArrayOutputStream()
        // V1 binary manifest. ASCII strings have a two-byte length. File order
        // is base first, then splits. No device file paths are serialized.
        DataOutputStream(plain).use { output ->
            output.writeUTF(release.name)
            output.writeUTF(release.signer.lowercase())
            output.writeInt(parts.size)
            for (part in parts) {
                output.writeLong(part.size)
                output.write(part.digest)
            }
        }
        val manifest = encoder.encodeToString(seal(plain.toByteArray(), plain.size(), transfer, "manifest"))
        check(manifest.length < MAX_MANIFEST) { INVALID }
        val body = JSONObject().put("version", transfer.version).put("upload", transfer.upload)
            .put("chunks", transfer.count).put("manifest", manifest)
            .toString().toByteArray(Charsets.UTF_8)
        check(body.size < MAX_ROOT) { INVALID }
        // The root PUT is the only commit. A competing newer upload can win here.
        check(stillAllowed()) { REVOKED }
        return exchange(body = body) != null
    }

    private fun JsonReader.number(): Long {
        check(peek() == JsonToken.NUMBER) { INVALID }
        val value = nextString()
        check(positive.matches(value)) { INVALID }
        return value.toLong()
    }

    private fun JsonReader.text(): String {
        check(peek() == JsonToken.STRING) { INVALID }
        return nextString()
    }

    private fun manifest(envelope: String): Manifest {
        try {
            check(envelope.length in 1..MAX_ROOT) { INVALID }
            var version = 0L
            var upload = ""
            var count = 0L
            var encoded = ""
            JsonReader(envelope.reader()).use { json ->
                val fields = mutableSetOf("version", "upload", "chunks", "manifest")
                json.beginObject()
                while (json.hasNext()) {
                    val field = json.nextName()
                    check(fields.remove(field)) { INVALID }
                    when (field) {
                        "version" -> version = json.number()
                        "upload" -> upload = json.text()
                        "chunks" -> count = json.number()
                        "manifest" -> encoded = json.text()
                    }
                }
                json.endObject()
                check(fields.isEmpty() && json.peek() == JsonToken.END_DOCUMENT) { INVALID }
            }
            check(hex32.matches(upload) && count in 1L..MAX_CHUNKS.toLong() &&
                encoded.length < MAX_MANIFEST && base64.matches(encoded)) { INVALID }
            val transfer = Transfer(version, upload, count.toInt())
            val ciphertext = Base64.getUrlDecoder().decode(encoded)
            check(encoder.encodeToString(ciphertext) == encoded) { INVALID }
            // GCM authenticates version, upload and count from the server with the manifest.
            val plain = open(ciphertext, transfer, "manifest")
            return DataInputStream(plain.inputStream()).use { input ->
                val name = input.readUTF()
                val signer = input.readUTF()
                val fileCount = input.readInt()
                check(PlayStore.validPackage(name) && hex64.matches(signer) &&
                    fileCount in 1..MAX_FILES) { INVALID }
                var size = 0L
                val parts = List(fileCount) {
                    val length = input.readLong()
                    check(length in 1L..MAX_SIZE - size) { INVALID }
                    size += length
                    Part(length, ByteArray(32).also { input.readFully(it) })
                }
                check(input.read() == -1 && chunks(size) == transfer.count) { INVALID }
                Manifest(ArchiveInfo(name, version, signer, size, envelope), transfer, parts)
            }
        } catch (_: Exception) {
            throw IOException(INVALID)
        }
    }

    fun download(info: ArchiveInfo, directory: File, stillAllowed: () -> Boolean = { true }): ArchiveRelease {
        // Reauthenticate the snapshot even if a caller copied it or switched accounts.
        val archive = manifest(info.envelope)
        require(archive.info == info) { INVALID }
        check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        val files = ArrayList<File>(archive.parts.size)
        var complete = false
        try {
            var index = 0
            var buffer = ByteArray(0)
            var offset = 0
            for ((i, part) in archive.parts.withIndex()) {
                val file = File(directory, if (i == 0) "base.apk" else "split_$i.apk")
                check(file.createNewFile()) { "Fichier d’installation déjà présent." }
                files += file
                val hash = sha256()
                file.outputStream().use { output ->
                    var remaining = part.size
                    while (remaining > 0) {
                        if (offset == buffer.size) {
                            check(index < archive.transfer.count) { INVALID }
                            val length = minOf(CHUNK, info.size.toInt() - index * CHUNK)
                            val path = "/${archive.transfer.upload}/$index"
                            check(stillAllowed()) { REVOKED }
                            val body = checkNotNull(exchange(path, expected = length + OVERHEAD)) { INVALID }
                            buffer = open(body, archive.transfer, index.toString())
                            check(buffer.size == length) { INVALID }
                            offset = 0
                            index++
                        }
                        val n = minOf(remaining.toInt(), buffer.size - offset)
                        output.write(buffer, offset, n)
                        hash.update(buffer, offset, n)
                        offset += n
                        remaining -= n
                    }
                }
                check(file.length() == part.size && MessageDigest.isEqual(hash.digest(), part.digest)) { INVALID }
            }
            check(offset == buffer.size && index == archive.transfer.count) { INVALID }
            check(stillAllowed()) { REVOKED }
            complete = true
            return ArchiveRelease(info.name, info.version, info.signer, files)
        } finally {
            if (!complete) files.forEach { it.delete() }
        }
    }

    // null means only a missing root on GET or a version conflict on PUT.
    private fun exchange(path: String = "", body: ByteArray? = null, expected: Int? = null): ByteArray? {
        val type = if (path.isEmpty()) "application/json" else "application/octet-stream"
        val connection = URI(root + path).toURL().openConnection() as HttpsURLConnection
        val start = System.nanoTime()
        fun checkTime() {
            if (Thread.currentThread().isInterrupted || System.nanoTime() - start > 120_000_000_000L) {
                throw InterruptedIOException("Transfert d’application interrompu.")
            }
        }
        try {
            checkTime()
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 10_000
            connection.readTimeout = 30_000
            connection.requestMethod = if (body == null) "GET" else "PUT"
            connection.setRequestProperty("Authorization", relay.authorization(server, link.relayCredential))
            connection.setRequestProperty("X-Familly-Archive", archiveHeader)
            connection.setRequestProperty("Accept-Encoding", "identity")
            connection.setRequestProperty("Accept", type)
            if (body != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", type)
                connection.setFixedLengthStreamingMode(body.size)
                connection.outputStream.use { output ->
                    var offset = 0
                    while (offset < body.size) {
                        checkTime()
                        val count = minOf(64 * 1024, body.size - offset)
                        output.write(body, offset, count)
                        offset += count
                    }
                }
            }
            val status = connection.responseCode
            if (body != null) {
                if (status == 409) return null
                if (status == 201 || status == 204) return ByteArray(0)
            } else if (path.isEmpty() && status == 404) return null
            if (body != null || status != 200) throw archiveHttpIssue(status)
            val max = expected ?: MAX_ROOT
            val declared = connection.contentLengthLong
            check(connection.contentType?.substringBefore(';')?.trim() == type &&
                (declared == -1L || declared in 1L..max.toLong() &&
                    (expected == null || declared == expected.toLong()))) { INVALID }
            val result = ByteArray(max)
            var used = 0
            connection.inputStream.use { input ->
                while (used < max) {
                    checkTime()
                    val n = input.read(result, used, max - used)
                    if (n < 0) break
                    check(n > 0) { INVALID }
                    used += n
                }
                checkTime()
                check(input.read() == -1) { INVALID }
            }
            check(used > 0 && (declared == -1L || declared == used.toLong()) &&
                (expected == null || used == expected)) { INVALID }
            return if (used == max) result else result.copyOf(used)
        } catch (e: ArchiveIssue) {
            throw e
        } catch (e: InterruptedIOException) {
            throw e
        } catch (_: IOException) {
            // Avoid propagating a private relay URL in an exception message.
            throw IOException("Échec du transfert d’application avec le relais.")
        } finally {
            connection.disconnect()
        }
    }
}
