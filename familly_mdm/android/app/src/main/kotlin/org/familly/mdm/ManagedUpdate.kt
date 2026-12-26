package org.familly.mdm

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.util.Log
import java.io.File
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean

/** Both Android roles check the manifest. Only the protected device owner may install the APK. */
internal class ManagedUpdate(private val context: Context) {
    private val policy = FamilyPolicy(context)
    private val pm = context.packageManager
    private val installer = pm.packageInstaller
    private val feed = ManagedUpdateFeed(BuildConfig.UPDATE_ORIGIN)

    companion object {
        private val running = AtomicBoolean()
        private val checkLock = Any()

        fun available(policy: FamilyPolicy) =
            BuildConfig.UPDATE_ORIGIN.isNotEmpty() && !BuildConfig.DEBUG && !policy.debug

        private fun status(context: Context) =
            context.getSharedPreferences("app_updates", Context.MODE_PRIVATE)

        fun snapshot(context: Context): Map<String, Any> {
            val prefs = status(context).all
            // A result for the old APK is no longer meaningful after an installation.
            if (prefs["installedCode"] != BuildConfig.VERSION_CODE) return emptyMap()
            return mapOf(
                "checkedAt" to (prefs["checkedAt"] ?: 0L),
                "failed" to (prefs["failed"] == true),
                "availableVersion" to (prefs["availableVersion"] ?: ""),
            )
        }
    }

    fun checkForUpdate() {
        check(available(policy)) { "Vérification indisponible sur cette version." }
        checkManifest(installed())
    }

    // Serialize only the manifest requests. A manual check never waits for an APK download.
    private fun checkManifest(current: ManagedPackage): ManagedRelease? = synchronized(checkLock) {
        val result = status(context).edit().putInt("installedCode", BuildConfig.VERSION_CODE)
        try {
            val release = feed.check(current)
            val version = release?.target?.let { "${it.versionName} (${it.versionCode})" }
            result.putBoolean("failed", false).putString("availableVersion", version)
            release
        } catch (e: Exception) {
            Log.w("FamillyUpdate", "Vérification impossible (${e.javaClass.simpleName}).")
            result.putBoolean("failed", true).remove("availableVersion")
            null
        } finally {
            result.putLong("checkedAt", System.currentTimeMillis()).apply()
        }
    }

    @Suppress("DEPRECATION")
    fun run(manual: Boolean = false) {
        if (!manual && ScreenTimeService.googleSetup) return
        if (!available(policy) || !running.compareAndSet(false, true)) return
        try {
            val current = installed()
            val release = checkManifest(current) ?: return
            if (Thread.currentThread().isInterrupted || !policy.enabled ||
                (!manual && !policy.automaticUpdates.allowed)) return

            // Only our own package can be the target of an update session. Leave approvals alone.
            for (info in installer.mySessions) {
                if (info.appPackageName != context.packageName) continue
                if (info.isCommitted || info.isActive) return
                installer.abandonSession(info.sessionId)
            }

            val apk = File(context.cacheDir, "familly-mdm-update.apk")
            try {
                feed.download(release, apk)
                val archive = requireNotNull(pm.getPackageArchiveInfo(apk.path, PackageManager.GET_SIGNING_CERTIFICATES))
                require(archive.splitNames.isNullOrEmpty())
                release.verifyArchive(archive.identity())
                if (Thread.currentThread().isInterrupted || installed() != current ||
                    (!manual && !policy.automaticUpdates.allowed)) return
                // Google sign-in may have started while the APK was downloading.
                val attempted = policy.tryInstall {
                    if (policy.guarded) install(release, apk, manual)
                }
                check(attempted || !manual) { "Mise à jour différée pendant la connexion Google." }
            } finally {
                apk.delete()
            }
        } finally {
            running.set(false)
        }
    }

    @Suppress("DEPRECATION")
    private fun installed() = pm.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
        .identity()

    private fun PackageInfo.identity(): ManagedPackage {
        // Check the one current signer, never a signing-history entry or a subset of signers.
        val signer = requireNotNull(signingInfo?.apkContentsSigners?.singleOrNull())
        val cert = MessageDigest.getInstance("SHA-256").digest(signer.toByteArray()).updateHex()
        val flags = requireNotNull(applicationInfo).flags
        require(flags and ApplicationInfo.FLAG_TEST_ONLY == 0)
        return ManagedPackage(packageName, longVersionCode, requireNotNull(versionName), cert,
            flags and ApplicationInfo.FLAG_DEBUGGABLE != 0)
    }

    private fun install(release: ManagedRelease, apk: File, manual: Boolean) {
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(context.packageName)
            setSize(release.sizeBytes)
            setInstallReason(PackageManager.INSTALL_REASON_POLICY)
            if (Build.VERSION.SDK_INT >= 31) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
        }
        val id = policy.openSession(params)
        try {
            installer.openSession(id).use { session ->
                // Verify the exact bytes written to Android, even if the cached file changed.
                val digest = MessageDigest.getInstance("SHA-256")
                session.openWrite("base.apk", 0, release.sizeBytes).use { output ->
                    DigestInputStream(apk.inputStream(), digest).use { input ->
                        check(input.copyTo(output, 64 * 1024) == release.sizeBytes)
                    }
                    check(digest.digest().updateHex() == release.sha256)
                    session.fsync(output)
                }
                check(!Thread.currentThread().isInterrupted && policy.guarded &&
                    (manual || policy.automaticUpdates.allowed))
                val callback = Intent(context, ManagedUpdateResultReceiver::class.java)
                    .setData(Uri.parse("familly://update/$id"))
                // Android fills in the session ID and status on this explicit, private callback.
                val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                val result = PendingIntent.getBroadcast(context, id, callback,
                    mutable or PendingIntent.FLAG_UPDATE_CURRENT)
                session.commit(result.intentSender)
            }
        } catch (e: Exception) {
            runCatching { installer.abandonSession(id) }
            throw e
        }
    }

}
