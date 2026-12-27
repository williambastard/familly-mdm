package org.familly.mdm

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The family credential is opaque to Android and must never be returned by snapshot(). */
internal class FamilyStorage(
    private val file: File,
    private val key: (create: Boolean) -> SecretKey,
) {
    constructor(context: Context, notices: Boolean = false) : this(
        File(context.noBackupFilesDir, if (notices) "notices.bin" else "family.bin"),
        { create -> deviceKey(create, if (notices) "org.familly.mdm.notices.v1" else ALIAS) },
    )

    companion object {
        private const val ALIAS = "org.familly.mdm.family.v1"
        private const val STORE = "AndroidKeyStore"
        private const val LIMIT = 120_000
        private const val IV_BYTES = 12
        private const val TAG_BYTES = 16

        // A family administrator on a supervised Android needs a separate
        // invitation and key. Never replace the device's child membership.
        fun parentConsole(context: Context) =
            FamilyStorage(File(context.noBackupFilesDir, "parent-console.bin")) { create ->
                deviceKey(create, "org.familly.mdm.parent-console.v1")
            }

        fun archiveReceipt(file: File) = FamilyStorage(file) { create ->
            deviceKey(create, "org.familly.mdm.archive-removal.v1")
        }

        private fun deviceKey(create: Boolean, alias: String): SecretKey {
            val store = KeyStore.getInstance(STORE).apply { load(null) }
            (store.getKey(alias, null) as? SecretKey)?.let { return it }
            check(create)
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
            generator.init(KeyGenParameterSpec.Builder(alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build())
            return generator.generateKey()
        }
    }

    val enrolled get() = file.isFile

    fun read(): String? {
        if (!enrolled) return null
        try {
            val overhead = IV_BYTES + TAG_BYTES
            check(file.length() in (overhead + 1L)..(overhead + LIMIT).toLong())
            val data = file.readBytes()
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(false),
                GCMParameterSpec(TAG_BYTES * 8, data, 0, IV_BYTES))
            return String(cipher.doFinal(data, IV_BYTES, data.size - IV_BYTES), Charsets.UTF_8)
        } catch (_: Exception) {
            error("Impossible de déchiffrer les données de la famille sur cet appareil.")
        }
    }

    fun write(json: String, beforeSave: () -> Unit = {}) {
        val data = json.toByteArray(Charsets.UTF_8)
        require(data.size <= LIMIT) { "Les données de la famille sont trop volumineuses." }
        beforeSave()
        try {
            if (data.isEmpty()) {
                Files.deleteIfExists(file.toPath())
                return
            }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key(true))
            check(cipher.iv.size == IV_BYTES)
            val encrypted = cipher.iv + cipher.doFinal(data)
            val temp = File.createTempFile("family", ".tmp", file.parentFile)
            try {
                temp.writeBytes(encrypted)
                Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE)
            } finally {
                temp.delete()
            }
        } catch (_: Exception) {
            error("Impossible d’enregistrer les données de la famille sur cet appareil.")
        }
    }
}
