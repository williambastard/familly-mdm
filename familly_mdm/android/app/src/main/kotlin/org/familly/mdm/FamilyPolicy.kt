package org.familly.mdm

import android.app.admin.DeviceAdminInfo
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
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import android.util.Log

// Opening the store or allowing installations must never unlock the phone's settings.
private val permanentRestrictions = mapOf(
    UserManager.DISALLOW_FACTORY_RESET to "réinitialisation d’usine",
    UserManager.DISALLOW_NETWORK_RESET to "réinitialisation du réseau",
    UserManager.DISALLOW_AIRPLANE_MODE to "mode avion",
    UserManager.DISALLOW_CONFIG_MOBILE_NETWORKS to "réglages des données mobiles",
)

internal fun managedRestrictions(installationsBlocked: Boolean, debug: Boolean, sdk: Int) = buildMap {
    for (key in permanentRestrictions.keys) put(key, true)
    put(UserManager.DISALLOW_INSTALL_APPS, installationsBlocked)
    put(UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY, installationsBlocked)
    put(UserManager.DISALLOW_ADD_USER, installationsBlocked)
    // Newer Android versions already prevent adding managed profiles on fully managed devices.
    @Suppress("DEPRECATION")
    if (sdk == 29) put(UserManager.DISALLOW_ADD_MANAGED_PROFILE, installationsBlocked)
    if (!debug) put(UserManager.DISALLOW_DEBUGGING_FEATURES, installationsBlocked)
}

/** This policy never targets the user's personal profile from a work profile. */
class FamilyPolicy(private val context: Context) {
    companion object {
        private const val PLAY_INSTALL_WINDOW_MS = 5 * 60_000L
        private const val EXPIRE_PLAY_INSTALL = "org.familly.mdm.EXPIRE_PLAY_INSTALL"
        private val installers = InstallationGate { ScreenTimeService.googleSetup }

        fun onProvisioned(context: Context) = FamilyPolicy(context).restore()
    }

    private val admin = ComponentName(context, FamilyAdminReceiver::class.java)
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val users = context.getSystemService(UserManager::class.java)
    private val pm = context.packageManager
    private val settings = context.getSharedPreferences("policy", Context.MODE_PRIVATE)
    private val playInstall = context.getSharedPreferences("play_install", Context.MODE_PRIVATE)
    private val storeUpdates = StoreUpdateWindow(context)

    internal val automaticUpdates get() = synchronized(FamilyPolicy::class.java) {
        AutomaticUpdates(settings.getLong("autoUpdatesVersion", 0), settings.getBoolean("autoUpdates", true))
    }

    internal fun setAutomaticUpdates(rule: AutomaticUpdates) = synchronized(FamilyPolicy::class.java) {
        requireOwner()
        if (rule.version <= automaticUpdates.version) return@synchronized
        if (!rule.allowed && !ScreenTimeService.googleSetup) closeStoreUpdates()
        check(settings.edit().putLong("autoUpdatesVersion", rule.version)
            .putBoolean("autoUpdates", rule.allowed).commit())
    }

    internal fun refreshStoreUpdates() = synchronized(FamilyPolicy::class.java) {
        if (!owner || ScreenTimeService.googleSetup) return@synchronized
        // A persisted Google inventory without a live session is a recovery
        // obligation, never permission to convert it into an idle update window.
        if (storeUpdates.wasGoogleSetup || !storeUpdates.eligible(automaticUpdates, enabled)) {
            closeStoreUpdates()
        } else if (guarded && !installers.busy && !playInstall.contains("packageName")) {
            storeUpdates.open()
        }
    }

    internal fun tryInstall(action: () -> Unit) = installers.tryInstall {
        closeStoreUpdates()
        action()
    }

    internal fun closeStoreUpdates() = synchronized(FamilyPolicy::class.java) {
        if (owner && storeUpdates.active) storeUpdates.close(enabled)
    }

    // Only the authenticated, time-limited account setup can start Play downloads.
    // A package broadcast, shared URL or account change must never open the store.
    internal fun beginGoogleSetup() = synchronized(FamilyPolicy::class.java) {
        requireOwner()
        check(!installers.busy) { "Terminez l’installation en cours avant de connecter le compte Google." }
        closeStoreUpdates()
        check(!enabled || guarded) { "Terminez l’installation en cours avant de connecter le compte Google." }
        restoreGoogleSupervision()
        if (enabled) storeUpdates.open(googleSetup = true)
    }

    internal fun packageAdded(name: String) = synchronized(FamilyPolicy::class.java) {
        if (!owner) return@synchronized
        if (name in photoPackages) restoreEssentialApp(name)
        if (name in GoogleSupervision.packages) restoreGoogleSupervision(name)
        if (!enabled) return@synchronized
        if (playInstall.getString("packageName", null) == name) {
            completeApprovedPlayInstall(name)
        } else {
            storeUpdates.packageAdded(name)
        }
    }

    val owner get() = dpm.isDeviceOwnerApp(context.packageName)
    val debug get() = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
    val enabled get() = owner && settings.getBoolean("enabled", true)
    val guarded get() = enabled &&
        users.hasUserRestriction(UserManager.DISALLOW_INSTALL_APPS) &&
        users.hasUserRestriction(UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY) &&
        (debug || users.hasUserRestriction(UserManager.DISALLOW_DEBUGGING_FEATURES))

    private fun requireOwner() = check(owner) {
        "Android doit désigner Familly MDM comme propriétaire de l’appareil."
    }

    // Older enrollments may not have granted the new wipe-data policy.
    internal val canFactoryReset get() = owner && (Build.VERSION.SDK_INT >= 34 || users.isSystemUser) &&
        dpm.isAdminActive(admin) && dpm.hasGrantedPolicy(admin, DeviceAdminInfo.USES_POLICY_WIPE_DATA)

    internal fun factoryReset() {
        check(canFactoryReset) { "Android n’autorise pas Familly MDM à réinitialiser ce téléphone." }
        // Keep the Settings restriction in force. Do not request erasure of FRP, eSIM or external storage.
        if (Build.VERSION.SDK_INT >= 34) dpm.wipeDevice(0)
        else dpm.wipeData(0, "Réinitialisation demandée par un parent dans Familly MDM.")
    }

    internal fun deviceWarning(): String {
        requireOwner()
        val missing = permanentRestrictions.filterKeys { !users.hasUserRestriction(it) }.values
        val dataOff = runCatching {
            SubscriptionManager.isValidSubscriptionId(SubscriptionManager.getDefaultDataSubscriptionId()) &&
                context.getSystemService(TelephonyManager::class.java)?.isDataEnabled == false
        }.getOrDefault(false)
        return listOfNotNull(
            storeUpdates.warning,
            if (missing.isEmpty()) null else "Restrictions inactives • ${missing.joinToString()}.",
            if (!dataOff) null else "Les données mobiles sont désactivées. Vérifiez la connexion avant de confier le téléphone.",
        ).joinToString("\n")
    }

    fun restore() {
        // Checking the app version is independent of device ownership and installation rights.
        ManagedUpdateJob.configure(context)
        if (owner) synchronized(FamilyPolicy::class.java) {
            // A reboot or app replacement ends any interactive Play install window.
            try {
                applyRestrictions()
            } finally {
                closeStoreUpdates()
                clearPlayInstallWindow()
                restoreGoogleSupervision()
                for (name in photoPackages + systemPhotoPackages(pm)) restoreEssentialApp(name)
            }
        }
    }

    internal fun restoreGoogleSupervision() = synchronized(FamilyPolicy::class.java) {
        if (!owner) return@synchronized
        for (name in GoogleSupervision.packages) {
            runCatching { restoreGoogleSupervision(name) }
                .onFailure { Log.w("FamillyMDM", "Vérification de $name impossible.", it) }
        }
    }

    internal fun restoreGoogleSupervision(name: String, requested: Boolean = false): Boolean =
        synchronized(FamilyPolicy::class.java) {
            requireOwner()
            require(name in GoogleSupervision.packages)
            val available = restoreEssentialApp(name)
            ApkQueue(context).acceptSupervision(name, available, requested)
            available
        }

    @Suppress("DEPRECATION")
    private fun restoreEssentialApp(name: String): Boolean {
        val cleanup = InitialCleanup(context)
        val supervision = name in GoogleSupervision.packages
        try {
            if (supervision) {
                val info = pm.getApplicationInfo(name, PackageManager.MATCH_UNINSTALLED_PACKAGES)
                if (!GoogleSupervision.trusted(pm, name, info.flags)) return false
            }
            // A hidden app can be invisible even to a package query on some phones.
            if (cleanup.wasHidden(name) && dpm.isApplicationHidden(admin, name)) {
                check(dpm.setApplicationHidden(admin, name, false))
            }
            val app = pm.getApplicationInfo(name, PackageManager.MATCH_UNINSTALLED_PACKAGES)
            if (app.flags and ApplicationInfo.FLAG_INSTALLED == 0) {
                // QR provisioning can leave an essential app on the system image only.
                val system = app.flags and ApplicationInfo.FLAG_SYSTEM != 0
                if (!system && !supervision) return false
                fun restore() {
                    if (system) dpm.enableSystemApp(admin, name)
                    else check(dpm.installExistingPackage(admin, name))
                }
                if (enabled && !storeUpdates.active) withInstallPermission { restore() }
                else restore()
            }
            if (!supervision && !dpm.isUninstallBlocked(admin, name)) dpm.setUninstallBlocked(admin, name, true)
            if (pm.isPackageSuspended(name)) {
                check(dpm.setPackagesSuspended(admin, arrayOf(name), false).isEmpty())
            }
            check((supervision || dpm.isUninstallBlocked(admin, name)) &&
                pm.getApplicationInfo(name, 0).enabled && !pm.isPackageSuspended(name))
            cleanup.markRestored(name)
            return true
        } catch (_: PackageManager.NameNotFoundException) {
            // Only protect apps that exist on this model. Never download an APK here.
        } catch (e: RuntimeException) {
            Log.e("FamillyMDM", "Impossible de restaurer l’application $name.", e)
        }
        return false
    }

    private fun applyRestrictions() = synchronized(FamilyPolicy::class.java) {
        requireOwner()
        val active = enabled
        val current = dpm.getUserRestrictions(admin)
        val rules = managedRestrictions(active, debug, Build.VERSION.SDK_INT)
        for ((rule, required) in rules) {
            if (required == current.getBoolean(rule)) continue
            try {
                if (required) dpm.addUserRestriction(admin, rule)
                else dpm.clearUserRestriction(admin, rule)
            } catch (e: RuntimeException) {
                // Still apply the other rules if a manufacturer rejects one.
                Log.e("FamillyMDM", "Restriction refusée par Android : $rule", e)
            }
        }
        val applied = dpm.getUserRestrictions(admin)
        check(rules.all { (rule, required) -> applied.getBoolean(rule) == required &&
            (!required || users.hasUserRestriction(rule)) }) {
            "Android n’a pas appliqué toutes les restrictions du téléphone."
        }
    }

    fun setProtection(active: Boolean) = synchronized(FamilyPolicy::class.java) {
        requireOwner()
        // A quota update includes the entire profile even when protection has not changed.
        if (ScreenTimeService.googleSetup && active == enabled) return@synchronized
        closeStoreUpdates()
        check(settings.edit().putBoolean("enabled", active).commit())
        applyRestrictions()
        clearPlayInstallWindow()
    }

    @Suppress("DEPRECATION")
    internal fun alreadyUpdatable(name: String): Boolean {
        if (!automaticUpdates.allowed || !guarded || !PlayStore.validPackage(name)) return false
        return try {
            val app = pm.getApplicationInfo(name, 0)
            app.enabled && app.flags and ApplicationInfo.FLAG_INSTALLED != 0 &&
                !dpm.isApplicationHidden(admin, name) && !pm.isPackageSuspended(name)
        } catch (_: PackageManager.NameNotFoundException) {
            false
        }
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
            val cleanup = InitialCleanup(context)
            if (cleanup.wasHidden(name) && dpm.isApplicationHidden(admin, name)) {
                if (!dpm.setApplicationHidden(admin, name, false)) return@synchronized false
            } else if (app.flags and ApplicationInfo.FLAG_INSTALLED == 0) {
                val restored = withInstallPermission { dpm.installExistingPackage(admin, name) }
                if (!restored) return@synchronized false
            }
            val installed = pm.getApplicationInfo(name, 0)
            val available = installed.enabled && installed.flags and ApplicationInfo.FLAG_INSTALLED != 0 &&
                !dpm.isApplicationHidden(admin, name)
            if (available) cleanup.markRestored(name)
            available
        } catch (_: PackageManager.NameNotFoundException) {
            false
        } catch (e: RuntimeException) {
            if (!guarded) throw e
            false
        }
    }

    /** A local click on the exact Play listing approved by a parent grants a short install window. */
    fun allowApprovedPlayInstall(packageName: String) = synchronized(FamilyPolicy::class.java) {
        requireOwner()
        check(!ScreenTimeService.googleSetup) { "Terminez la connexion Google avant cette installation." }
        closeStoreUpdates()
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
        try {
            if (packageName in GoogleSupervision.packages) {
                if (owner) restoreGoogleSupervision(packageName)
            } else ApkQueue(context).markPlayInstalled(packageName)
        } finally {
            if (owner) applyRestrictions()
            clearPlayInstallWindow()
        }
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

    // Both createSession and installExistingPackage reject DISALLOW_INSTALL_APPS.
    // Only the single Android call runs here, never a download or a store intent.
    fun openSession(params: PackageInstaller.SessionParams): Int =
        withInstallPermission { pm.packageInstaller.createSession(params) }

    private fun <T> withInstallPermission(action: () -> T): T =
        synchronized(FamilyPolicy::class.java) {
            requireOwner()
            check(guarded) { "Réactivez le contrôle des installations pour traiter cette demande." }
            try {
                dpm.clearUserRestriction(admin, UserManager.DISALLOW_INSTALL_APPS)
                action()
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
            .filter { canManageApp(it.packageName, it.flags, context.packageName,
                GoogleSupervision.trusted(pm, it.packageName, it.flags)) }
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
            StoreUpdateWindow.EXPIRE -> {
                // A previous maintenance alarm may already have been delivered
                // when the parent starts sign-in. Only the live deadline matters.
                val deadline = ScreenTimeService.googleDeadline
                if (deadline != null && SystemClock.elapsedRealtime() < deadline) return
                runCatching { policy.closeStoreUpdates() }.onFailure {
                    Log.e("FamillyMDM", "Rétablissement du blocage des installations impossible.", it)
                }
                ScreenTimeService.refresh(context)
            }
            "org.familly.mdm.EXPIRE_PLAY_INSTALL" -> policy.expirePlayInstallWindow()
            Intent.ACTION_PACKAGE_ADDED, Intent.ACTION_PACKAGE_REPLACED ->
                intent.data?.schemeSpecificPart?.let(policy::completeApprovedPlayInstall)
        }
    }
}
