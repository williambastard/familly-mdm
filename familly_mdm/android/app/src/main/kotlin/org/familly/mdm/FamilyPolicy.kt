package org.familly.mdm

import android.app.admin.DevicePolicyManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.app.PendingIntent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.VersionedPackage
import android.net.Uri
import android.os.Build
import android.os.UserManager
import android.util.Log

/** This policy never targets the user's personal profile from a work profile. */
class FamilyPolicy(private val context: Context) {
    companion object {
        fun onProvisioned(context: Context) = FamilyPolicy(context).restore()
    }

    private val admin = ComponentName(context, FamilyAdminReceiver::class.java)
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val users = context.getSystemService(UserManager::class.java)
    private val pm = context.packageManager
    private val settings = context.getSharedPreferences("policy", Context.MODE_PRIVATE)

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
        if (owner) applyRestrictions()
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

    fun uninstallApp(name: String) {
        requireOwner()
        require(apps().any { it["packageName"] == name }) { "Application non modifiable." }
        val callbackIntent = Intent(context, RemoteUninstallReceiver::class.java)
            .setData(Uri.fromParts("package", name, null))
        val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val callback = PendingIntent.getBroadcast(context, name.hashCode(), callbackIntent,
            mutable or PendingIntent.FLAG_ONE_SHOT)
        pm.packageInstaller.uninstall(VersionedPackage(name, PackageInstaller.VERSION_CODE_HIGHEST),
            callback.intentSender)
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
        require(apps().any { it["packageName"] == name }) { "Application non modifiable." }
        val callback = Intent(context, UninstallResultReceiver::class.java).setAction("org.familly.mdm.UNINSTALL_RESULT")
        val pending = PendingIntent.getBroadcast(context, name.hashCode(), callback,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        pm.packageInstaller.uninstall(name, pending.intentSender)
    }
}

class UninstallResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Unit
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
