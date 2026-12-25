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
import java.io.File
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean

/** Background worker for the device owner's own signed APK. The receiver gets the final result. */
internal class ManagedUpdate(private val context: Context) {
    private val policy = FamilyPolicy(context)
    private val pm = context.packageManager
    private val installer = pm.packageInstaller

    @Suppress("DEPRECATION")
    fun run(baseUrl: String) {
        if (policy.debug || !policy.guarded || !running.compareAndSet(false, true)) return
        try {
            // Only our own package can be the target of an update session. Leave approvals alone.
            for (info in installer.mySessions) {
                if (info.appPackageName != context.packageName) continue
                if (info.isCommitted || info.isActive) return
                installer.abandonSession(info.sessionId)
            }

            val current = installed()
            val apk = File(context.cacheDir, "familly-mdm-update.apk")
            try {
                val release = ManagedUpdateFeed(baseUrl).fetch(current, apk) ?: return
                val archive = requireNotNull(pm.getPackageArchiveInfo(apk.path, PackageManager.GET_SIGNING_CERTIFICATES))
                require(archive.splitNames.isNullOrEmpty())
                release.verifyArchive(archive.identity())
                if (Thread.currentThread().isInterrupted || !policy.guarded || installed() != current) return
                install(release, apk)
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

    private fun install(release: ManagedRelease, apk: File) {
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
                check(!Thread.currentThread().isInterrupted && policy.guarded)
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

    private companion object {
        val running = AtomicBoolean()
    }
}
