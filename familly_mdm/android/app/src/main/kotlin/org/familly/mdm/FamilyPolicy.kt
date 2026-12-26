package org.familly.mdm

import android.app.admin.DevicePolicyManager
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.pm.VersionedPackage
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.os.UserManager
import android.util.Log

/** This policy never targets the user's personal profile from a work profile. */
class FamilyPolicy(private val context: Context) {
    companion object {
        private const val PLAY_INSTALL_WINDOW_MS = 5 * 60_000L
        private const val EXPIRE_PLAY_INSTALL = "org.familly.mdm.EXPIRE_PLAY_INSTALL"

        fun onProvisioned(context: Context) = FamilyPolicy(context).restore()
    }

    private val admin = ComponentName(context, FamilyAdminReceiver::class.java)
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val users = context.getSystemService(UserManager::class.java)
    private val pm = context.packageManager
    private val settings = context.getSharedPreferences("policy", Context.MODE_PRIVATE)
    private val playInstall = context.getSharedPreferences("play_install", Context.MODE_PRIVATE)

    val owner get() = dpm.isDeviceOwnerApp(context.packageName)
    val debug get() = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
    val enabled get() = owner && settings.getBoolean("enabled", true)
    val guarded get() = enabled &&
        users.hasUserRestriction(UserManager.DISALLOW_INSTALL_APPS) &&
        users.hasUserRestriction(UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY) &&
        (debug || users.hasUserRestriction(UserManager.DISALLOW_DEBUGGING_FEATURES))

    private val rules get() = buildList {
        add(UserManager.DISALLOW_INSTALL_APPS)
        add(UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY)
        add(UserManager.DISALLOW_ADD_USER)
        // Android already prevents adding managed and private profiles on fully managed devices.
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT == 29) add(UserManager.DISALLOW_ADD_MANAGED_PROFILE)
        if (!debug) add(UserManager.DISALLOW_DEBUGGING_FEATURES)
    }

    private fun requireOwner() = check(owner) {
        "Android doit désigner Familly MDM comme propriétaire de l’appareil."
    }

    fun restore() {
        // Checking the app version is independent of device ownership and installation rights.
        ManagedUpdateJob.configure(context)
        if (owner) {
            // A reboot or app replacement ends any interactive Play install window.
            applyRestrictions()
            clearPlayInstallWindow()
        }
    }

    private fun applyRestrictions() = synchronized(FamilyPolicy::class.java) {
        requireOwner()
        val active = enabled
        val current = dpm.getUserRestrictions(admin)
        for (rule in rules) {
            if (active == current.getBoolean(rule)) continue
            if (active) dpm.addUserRestriction(admin, rule)
            else dpm.clearUserRestriction(admin, rule)
        }
        check(!active || guarded) { "Android n’a pas activé le blocage des installations." }
    }

    fun setProtection(active: Boolean) {
        requireOwner()
        check(settings.edit().putBoolean("enabled", active).commit())
        applyRestrictions()
        clearPlayInstallWindow()
    }

    /** Restore only an existing system/Play package. Never open an interactive
     * install window or remove a parent's suspension for a remote decision. */
    @Suppress("DEPRECATION")
    internal fun restorePlayApp(name: String): Boolean = synchronized(FamilyPolicy::class.java) {
        require(PlayStore.validPackage(name))
        if (!guarded) return@synchronized false
        try {
            val app = pm.getApplicationInfo(name, PackageManager.MATCH_UNINSTALLED_PACKAGES)
            if (app.flags and ApplicationInfo.FLAG_SYSTEM == 0 &&
                pm.getInstallerPackageName(name) != PlayStore.STORE) return@synchronized false
            if (dpm.isApplicationHidden(admin, name) && InitialCleanup(context).wasHidden(name)) {
                if (!dpm.setApplicationHidden(admin, name, false)) return@synchronized false
            } else if (app.flags and ApplicationInfo.FLAG_INSTALLED == 0) {
                if (!dpm.installExistingPackage(admin, name)) return@synchronized false
            }
            val installed = pm.getApplicationInfo(name, 0)
            installed.enabled && installed.flags and ApplicationInfo.FLAG_INSTALLED != 0 &&
                !dpm.isApplicationHidden(admin, name)
        } catch (_: PackageManager.NameNotFoundException) {
            false
        } catch (_: RuntimeException) {
            false
        }
    }

    /** A local click on the exact Play listing approved by a parent grants a short install window. */
    fun allowApprovedPlayInstall(packageName: String) = synchronized(FamilyPolicy::class.java) {
        requireOwner()
        check(PlayStore.validPackage(packageName)) { "Fiche Google Play invalide." }
        check(ApkQueue(context).list().any {
            it["source"] == "play" && it["packageName"] == packageName && it["status"] == "approved"
        }) { "Cette application n’a pas été autorisée par un parent." }
        check(guarded) { "La protection des installations n’est pas active." }

        val expiresAt = SystemClock.elapsedRealtime() + PLAY_INSTALL_WINDOW_MS
        check(playInstall.edit().putString("packageName", packageName)
            .putLong("expiresAt", expiresAt).commit())
        try {
            schedulePlayInstallExpiry(expiresAt)
            dpm.clearUserRestriction(admin, UserManager.DISALLOW_INSTALL_APPS)
            check(!users.hasUserRestriction(UserManager.DISALLOW_INSTALL_APPS) &&
                users.hasUserRestriction(UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY)) {
                "Android n’a pas ouvert l’installation Google Play."
            }
        } catch (e: Exception) {
            clearPlayInstallWindow()
            applyRestrictions()
            throw e
        }
    }

    fun completeApprovedPlayInstall(packageName: String) = synchronized(FamilyPolicy::class.java) {
        if (playInstall.getString("packageName", null) != packageName) return@synchronized
        ApkQueue(context).markPlayInstalled(packageName)
        if (owner) applyRestrictions()
        clearPlayInstallWindow()
    }

    fun expirePlayInstallWindow() = synchronized(FamilyPolicy::class.java) {
        if (playInstall.getString("packageName", null) == null) return@synchronized
        val expiresAt = playInstall.getLong("expiresAt", 0L)
        if (expiresAt > SystemClock.elapsedRealtime()) {
            schedulePlayInstallExpiry(expiresAt)
            return@synchronized
        }
        if (owner) applyRestrictions()
        clearPlayInstallWindow()
    }

    private fun clearPlayInstallWindow() {
        playInstall.edit().clear().commit()
        val intent = Intent(context, PlayInstallGateReceiver::class.java).setAction(EXPIRE_PLAY_INSTALL)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val pending = PendingIntent.getBroadcast(context, 0, intent, flags)
        context.getSystemService(AlarmManager::class.java).cancel(pending)
        pending.cancel()
    }

    private fun schedulePlayInstallExpiry(expiresAt: Long) {
        val intent = Intent(context, PlayInstallGateReceiver::class.java).setAction(EXPIRE_PLAY_INSTALL)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val pending = PendingIntent.getBroadcast(context, 0, intent, flags)
        context.getSystemService(AlarmManager::class.java)
            .set(AlarmManager.ELAPSED_REALTIME_WAKEUP, expiresAt, pending)
    }

    // Android also rejects the owner's createSession() under DISALLOW_INSTALL_APPS.
    // Restore it before writing any bytes. Other restrictions stay in effect.
    fun openSession(params: PackageInstaller.SessionParams): Int =
        synchronized(FamilyPolicy::class.java) {
            requireOwner()
            check(guarded) { "Réactivez le contrôle des installations pour traiter cette demande." }
            val installer = pm.packageInstaller
            try {
                dpm.clearUserRestriction(admin, UserManager.DISALLOW_INSTALL_APPS)
                installer.createSession(params)
            } finally {
                dpm.addUserRestriction(admin, UserManager.DISALLOW_INSTALL_APPS)
                check(guarded) { "Vérifiez immédiatement la protection des installations." }
            }
        }

    @Suppress("DEPRECATION")
    fun apps(): List<Map<String, Any>> {
        requireOwner()
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(launcher, 0)
            .map { it.activityInfo.applicationInfo }
            .distinctBy { it.packageName }
            .filter { it.packageName != context.packageName && it.flags and ApplicationInfo.FLAG_SYSTEM == 0 }
            .sortedBy { it.loadLabel(pm).toString().lowercase() }
            .map {
                mapOf("packageName" to it.packageName, "label" to it.loadLabel(pm).toString(),
                    "blocked" to pm.isPackageSuspended(it.packageName))
            }
    }

    fun suspendApp(name: String, blocked: Boolean) {
        require(apps().any { it["packageName"] == name }) { "Application non modifiable." }
        check(dpm.setPackagesSuspended(admin, arrayOf(name), blocked).isEmpty()) {
            "Android ne permet pas de suspendre cette application."
        }
    }

    fun applySyncedApps(rules: Map<String, Boolean>) {
        requireOwner()
        val installed = apps().associateBy { it["packageName"] as String }
        for ((name, blocked) in rules) {
            if (name !in installed || installed[name]?.get("blocked") == blocked) continue
            check(dpm.setPackagesSuspended(admin, arrayOf(name), blocked).isEmpty()) {
                "Android ne permet pas de synchroniser l’accès à une application."
            }
        }
    }

    fun uninstallApp(name: String) {
        requireOwner()
        require(apps().any { it["packageName"] == name }) { "Application non modifiable." }
        val callbackIntent = Intent(context, RemoteUninstallReceiver::class.java)
            .setData(Uri.fromParts("package", name, null))
        val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val callback = PendingIntent.getBroadcast(context, name.hashCode(), callbackIntent,
            mutable or PendingIntent.FLAG_ONE_SHOT)
        pm.packageInstaller.uninstall(VersionedPackage(name, PackageManager.VERSION_CODE_HIGHEST),
            callback.intentSender)
    }
}

class RemoteUninstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status != PackageInstaller.STATUS_SUCCESS) {
            Log.w("FamillyMDM", "La désinstallation distante n’a pas abouti.")
        }
    }
}

class PolicyRestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val policy = FamilyPolicy(context)
        ScreenTimeService.refresh(context)
        runCatching { policy.restore() }.onFailure {
            Log.e("FamillyMDM", "Échec de la restauration de la politique.", it)
        }
    }
}

class PlayInstallGateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val policy = FamilyPolicy(context)
        when (intent.action) {
            "org.familly.mdm.EXPIRE_PLAY_INSTALL" -> policy.expirePlayInstallWindow()
            Intent.ACTION_PACKAGE_ADDED, Intent.ACTION_PACKAGE_REPLACED ->
                intent.data?.schemeSpecificPart?.let(policy::completeApprovedPlayInstall)
        }
    }
}
