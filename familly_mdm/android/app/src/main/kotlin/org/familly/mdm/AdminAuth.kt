package org.familly.mdm

import android.content.Context
import android.os.SystemClock
import android.provider.Settings
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec

/** Password checks run on the worker. User input and locking must never wait for the relay. */
class AdminAuth internal constructor(
    private val file: File,
    private val elapsed: () -> Long,
    private val boot: Int,
    private val autoLock: () -> Boolean = { true },
    private val isParent: () -> Boolean = { false },
) {
    constructor(context: Context, isParent: () -> Boolean = { false }) : this(
        File(context.noBackupFilesDir, "admin.bin"),
        SystemClock::elapsedRealtime,
        Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1),
        { context.getSharedPreferences("device", Context.MODE_PRIVATE).getBoolean("parentAutoLock", true) },
        isParent,
    )

    private companion object {
        const val PARENT_IDLE_MS = 30_000L
        const val CHILD_ADMIN_MS = 120_000L
    }

    private var expiresAt = 0L
    private var parentSession = false
    @Volatile private var generation = 0L

    val configured: Boolean get() = file.exists()
    val unlocked: Boolean get() = synchronized(this) { elapsed() < expiresAt }
    val adminRemainingMs: Long get() = synchronized(this) { (expiresAt - elapsed()).coerceAtLeast(0L) }

    @Synchronized
    fun parentRemaining(activity: Boolean = false): Long {
        val now = elapsed()
        if (!parentSession || now >= expiresAt) return 0
        // -1 is an open session with manual locking. It is never persisted.
        if (expiresAt == Long.MAX_VALUE) return -1
        if (activity) expiresAt = now + PARENT_IDLE_MS
        return expiresAt - now
    }

    @Synchronized
    fun refreshSessionPolicy() {
        requireUnlocked()
        open(generation)
    }

    // Called exclusively from the system prompt's success callback.
    @Synchronized
    fun unlockWithDevice(enabled: Boolean) {
        check(enabled && configured && isParent()) { "Déverrouillage indisponible." }
        open(generation)
    }

    @Synchronized
    fun lock() {
        generation++
        parentSession = false
        expiresAt = 0L
    }

    fun requireUnlocked() {
        check(unlocked) { "Session verrouillée. Saisissez votre mot de passe." }
    }

    fun create(password: String, saveRole: () -> Unit = {}) {
        val start = generation
        check(!configured) { "Le compte administrateur existe déjà." }
        val account = newAccount(password)
        checkGeneration(start)
        // The account file marks setup complete. Never create it without its role.
        saveRole()
        checkGeneration(start)
        save(account)
        open(start)
    }

    fun unlock(password: String) {
        val start = generation
        val account = verify(password)
        if (account.failures != 0) save(account.copy(failures = 0, lastFailure = 0))
        open(start)
    }

    fun confirmFactoryReset(password: String, confirmation: String) {
        val start = generation
        requireUnlocked()
        require(confirmation == "EFFACER") { "Saisissez EFFACER pour confirmer." }
        verify(password)
        // Never reopen or extend a session that expired during password verification.
        checkGeneration(start)
        requireUnlocked()
    }

    fun changePassword(current: String, replacement: String) {
        val start = generation
        requireUnlocked()
        verify(current)
        val account = newAccount(replacement)
        checkGeneration(start)
        requireUnlocked()
        save(account)
        open(start)
    }

    private fun checkGeneration(start: Long) {
        check(generation == start) { "Session interrompue. Reconnectez-vous." }
    }

    @Synchronized
    private fun open(start: Long) {
        // A lock during the slow derivation must win, including after a quick resume.
        checkGeneration(start)
        parentSession = isParent()
        expiresAt = when {
            !parentSession -> elapsed() + CHILD_ADMIN_MS
            autoLock() -> elapsed() + PARENT_IDLE_MS
            else -> Long.MAX_VALUE
        }
    }

    private data class Account(
        val salt: ByteArray,
        val verifier: ByteArray,
        val failures: Int = 0,
        val lastFailure: Long = 0,
        val bootCount: Int = 0,
    )

    private fun newAccount(password: String): Account {
        require(password.length in 10..128 && password.isNotBlank()) {
            "Choisissez un mot de passe de 10 à 128 caractères."
        }
        val salt = ByteArray(16).also(SecureRandom()::nextBytes)
        return Account(salt, derivePassword(password, salt))
    }

    private fun verify(password: String): Account {
        check(configured) { "Créez le compte administrateur." }
        val account = load()
        val now = elapsed()
        if (account.failures >= 5) {
            val delay = (30_000L shl (account.failures - 5)).coerceAtMost(600_000L)
            // After a reboot, count from boot. Changing the wall clock cannot skip a delay.
            val since = if (account.bootCount == boot && account.lastFailure <= now) account.lastFailure else 0
            val remaining = delay - (now - since)
            check(remaining <= 0) {
                "Trop de tentatives. Réessayez dans ${(remaining + 999) / 1000} s."
            }
        }
        if (password.length in 10..128 &&
            MessageDigest.isEqual(account.verifier, derivePassword(password, account.salt))
        ) return account

        lock()
        val failures = (account.failures + 1).coerceAtMost(10)
        save(account.copy(failures = failures, lastFailure = elapsed(), bootCount = boot))
        throw SecurityException("Mot de passe incorrect.")
    }

    private fun load(): Account = try {
        DataInputStream(file.inputStream().buffered()).use { input ->
            check(input.readInt() == 1) { "Format du compte administrateur inconnu." }
            val salt = ByteArray(16).also(input::readFully)
            val hash = ByteArray(32).also(input::readFully)
            val failures = input.readInt()
            check(failures in 0..10) { "Compte administrateur illisible." }
            Account(salt, hash, failures, input.readLong(), input.readInt())
        }
    } catch (e: IOException) {
        throw IllegalStateException("Lecture du compte administrateur impossible.", e)
    }

    private fun save(account: Account) {
        val temp = File(file.parentFile, "${file.name}.tmp")
        try {
            temp.outputStream().use { stream ->
                val output = DataOutputStream(stream.buffered())
                output.writeInt(1) // Version 1 fixes the salt size, algorithm and work factor.
                output.write(account.salt)
                output.write(account.verifier)
                output.writeInt(account.failures)
                output.writeLong(account.lastFailure)
                output.writeInt(account.bootCount)
                output.flush()
                stream.fd.sync()
            }
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE)
        } catch (e: IOException) {
            throw IllegalStateException("Enregistrement du compte administrateur impossible.", e)
        } finally {
            temp.delete()
        }
    }
}

internal fun derivePassword(password: String, salt: ByteArray): ByteArray {
    val chars = password.toCharArray()
    val spec = PBEKeySpec(chars, salt, 600_000, 256)
    chars.fill('\u0000')
    return try {
        SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
    } finally {
        spec.clearPassword()
    }
}
