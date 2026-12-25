package org.familly.mdm

import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest

/** Only a complete, validated edition can replace the one used by the generator. */
internal class ExerciseStore(private val cache: File, bundled: ByteArray, private val expanded: Boolean = false) {
    private companion object {
        const val DIGEST_BYTES = 32
    }

    private val schema = if (expanded) 2L else 1L
    private val path = "/exercises/v$schema"
    private val maxBytes = if (expanded) ExerciseBank.MAX_BYTES else ExerciseCatalog.MAX_BYTES

    private fun parse(bytes: ByteArray, verifySheets: Boolean = false) =
        if (expanded) ExerciseCatalog.parseArchive(bytes, validate = verifySheets) else ExerciseCatalog.parse(bytes)

    data class Edition(val catalog: ExerciseCatalog, val digest: String, val size: Int, val downloaded: Boolean)

    @Volatile var active: Edition = load(bundled)
        private set

    private fun digest(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes)

    private fun load(bundled: ByteArray): Edition {
        val fallback = Edition(parse(bundled), digest(bundled).updateHex(), bundled.size, false)
        if (!cache.isFile || cache.length() !in (DIGEST_BYTES + 1L)..(DIGEST_BYTES + maxBytes.toLong())) {
            return fallback
        }
        // Keep the digest together with the bytes so a crash cannot separate the two.
        return try {
            val file = cache.readBytes()
            val data = file.copyOfRange(DIGEST_BYTES, file.size)
            val hash = digest(data)
            require(hash.contentEquals(file.copyOfRange(0, DIGEST_BYTES)))
            val catalog = parse(data)
            if (catalog.version > fallback.catalog.version) Edition(catalog, hash.updateHex(), data.size, true)
            else fallback
        } catch (_: Exception) {
            fallback
        }
    }

    // Only writers synchronize. Readers keep using the previous immutable edition during I/O.
    @Synchronized
    fun update(server: UpdateServer): Boolean {
        val metadata = server.metadata("$path/manifest.json")
        require(metadata.length() == 4 && metadata.integer("schema") == schema)
        val version = metadata.integer("version")
        val size = metadata.integer("sizeBytes")
        val expected = metadata.get("sha256") as? String ?: error("Empreinte absente.")
        require(size in 1L..maxBytes.toLong() && expected.matches(Regex("[0-9a-f]{64}")))
        val current = active
        require(version >= current.catalog.version) { "Base d’exercices obsolète." }
        if (version == current.catalog.version) {
            require(expected == current.digest && size == current.size.toLong()) {
                "Version de la base d’exercices déjà utilisée."
            }
            return false
        }

        val output = ByteArrayOutputStream(size.toInt())
        server.get(if (expanded) "$path/catalog.zip" else "$path/catalog.json", size, output)
        val data = output.toByteArray()
        val hash = digest(data)
        require(data.size.toLong() == size && hash.updateHex() == expected)
        val catalog = parse(data, verifySheets = true)
        require(catalog.version == version)

        val temp = File.createTempFile("exercises-", ".tmp", cache.parentFile)
        try {
            temp.outputStream().use {
                it.write(hash)
                it.write(data)
                it.fd.sync()
            }
            check(!Thread.currentThread().isInterrupted)
            Files.move(temp.toPath(), cache.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
            active = Edition(catalog, expected, data.size, true)
            return true
        } finally {
            temp.delete()
        }
    }
}
