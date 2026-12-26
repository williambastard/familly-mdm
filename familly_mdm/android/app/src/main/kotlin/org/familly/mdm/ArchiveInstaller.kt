package org.familly.mdm

import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.IntentSender
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import java.io.File
import java.security.MessageDigest
import java.util.zip.ZipFile

/** Only package code crosses devices. User data and app permissions stay local. */
internal class ArchiveInstaller(private val context: Context) {
    private val pm = context.packageManager
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = ComponentName(context, FamilyAdminReceiver::class.java)
    private val policy = FamilyPolicy(context)

    private fun checkTarget(name: String, flags: Int) {
        require(PlayStore.validPackage(name) &&
            canManageApp(name, flags, context.packageName, name in GoogleSupervision.packages) &&
            name != PlayStore.STORE && name != GoogleSupervision.SERVICES &&
            name != "com.google.android.apps.work.clouddpc" &&
            flags and ApplicationInfo.FLAG_TEST_ONLY == 0) {
            "Cette application ne peut pas être transférée."
        }
    }

    private fun PackageInfo.signer(): String {
        val signature = requireNotNull(signingInfo?.apkContentsSigners?.singleOrNull()) {
            "Une seule signature Android valide est requise."
        }
        return MessageDigest.getInstance("SHA-256").digest(signature.toByteArray()).updateHex()
    }

    @Suppress("DEPRECATION")
    fun installed(name: String): ArchiveRelease? {
        checkTarget(name, 0)
        // Include hidden and retained records so they cannot look like a fresh install.
        val info = try {
            pm.getPackageInfo(name, PackageManager.GET_SIGNING_CERTIFICATES or
                PackageManager.MATCH_UNINSTALLED_PACKAGES)
        } catch (_: PackageManager.NameNotFoundException) {
            return null
        }
        val app = checkNotNull(info.applicationInfo)
        checkTarget(name, app.flags)
        check(info.packageName == name && app.flags and ApplicationInfo.FLAG_INSTALLED != 0 &&
            app.enabled && (!policy.owner || !dpm.isApplicationHidden(admin, name)) &&
            !pm.isPackageSuspended(name) && !pm.isInstantApp(name) &&
            dpm.activeAdmins.orEmpty().none { it.packageName == name }) {
            "Application absente, désactivée, protégée ou suspendue sur cet appareil."
        }
        // A non-owner cannot query isApplicationHidden. Require the ordinary
        // (non-MATCH_UNINSTALLED) lookup to resolve the same visible code too.
        check(pm.getApplicationInfo(name, 0).sourceDir == app.sourceDir) {
            "L’application a changé pendant la vérification."
        }
        // Reading the installed files is necessary only on the sending device.
        // Android can restrict reads while still permitting a signed update.
        val splits = app.splitSourceDirs.orEmpty()
        val files = if (app.sourceDir == null || splits.size != info.splitNames.orEmpty().size)
            emptyList() else listOf(File(app.sourceDir)) + splits.map { File(it) }
        return ArchiveRelease(name, info.longVersionCode, info.signer(), files, info.firstInstallTime)
    }

    @Suppress("DEPRECATION")
    private fun verify(release: ArchiveRelease, files: List<File>) {
        val privateRoot = context.dataDir.canonicalFile
        require(files.firstOrNull()?.name == "base.apk" && files.distinct().size == files.size &&
            files.all { it.isFile && it.length() > 0 && it.canonicalFile.startsWith(privateRoot) }) {
            "Archive privée absente ou incomplète."
        }
        // Parse just the first file as a standalone base APK. Android rejects
        // split-only manifests here, then checks the complete set at commit.
        val base = requireNotNull(pm.getPackageArchiveInfo(
            files.first().path, PackageManager.GET_SIGNING_CERTIFICATES)) {
            "APK de base manquant, invalide ou incompatible."
        }
        val app = requireNotNull(base.applicationInfo)
        checkTarget(release.name, app.flags)
        require(base.splitNames.isNullOrEmpty() && base.packageName == release.name &&
            base.longVersionCode == release.version && base.signer() == release.signer) {
            "Le paquet, la version ou la signature de l’APK ne correspond pas à l’archive."
        }
        require(app.minSdkVersion <= Build.VERSION.SDK_INT) {
            "Cette application nécessite une version plus récente d’Android."
        }
        val nativeLibrary = Regex("""lib/([^/]+)/[^/]+\.so""")
        val abis = mutableSetOf<String>()
        for (apk in files) {
            ZipFile(apk).use { zip ->
                require(zip.getEntry("AndroidManifest.xml") != null) { "Fichier APK incomplet." }
                for (entry in zip.entries()) {
                    if (!entry.name.startsWith("lib/")) continue
                    nativeLibrary.matchEntire(entry.name)?.let { abis.add(it.groupValues[1]) }
                }
            }
        }
        require(abis.isEmpty() || Build.SUPPORTED_ABIS.any { it in abis }) {
            "Aucune bibliothèque native compatible avec ce téléphone."
        }
    }

    fun install(release: ArchiveRelease, callback: IntentSender, onSession: (Int) -> Unit, stillAllowed: () -> Boolean) {
        val installer = pm.packageInstaller
        val started = policy.tryInstall {
            check(policy.guarded && stillAllowed()) { "Installation non autorisée." }
            val current = installed(release.name)
            if (current != null) {
                require(current.signer == release.signer) { "Signature différente de la version installée." }
                require(release.version >= current.version) { "Une version plus récente est installée." }
            }
            val files = release.files.toList()
            verify(release, files)
            val sizes = files.map { it.length() }
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                setAppPackageName(release.name)
                setSize(sizes.sum())
                setInstallReason(PackageManager.INSTALL_REASON_POLICY)
                if (Build.VERSION.SDK_INT >= 31) {
                    setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                }
            }
            val id = policy.openSession(params)
            try {
                installer.openSession(id).use { session ->
                    files.forEachIndexed { index, apk ->
                        check(!Thread.currentThread().isInterrupted) { "Installation interrompue." }
                        val name = if (index == 0) "base.apk" else "split_$index.apk"
                        session.openWrite(name, 0, sizes[index]).use { output ->
                            val copied = apk.inputStream().use { it.copyTo(output, 64 * 1024) }
                            check(copied == sizes[index]) { "Le fichier APK a changé pendant la copie." }
                            session.fsync(output)
                        }
                    }
                    check(!Thread.currentThread().isInterrupted && installed(release.name) == current &&
                        policy.guarded && stillAllowed()) { "Installation interrompue ou accord retiré." }
                    onSession(id)
                    session.commit(callback)
                }
            } catch (error: Exception) {
                runCatching { installer.abandonSession(id) }
                throw error
            }
        }
        check(started) { "Installation différée pendant l’utilisation ou la configuration de Google Play." }
    }
}
