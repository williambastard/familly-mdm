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
import android.os.Handler
import android.os.Looper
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

internal enum class FactoryResetAccess { UNAVAILABLE, NEEDS_PERMISSION, GRANTED }

internal fun factoryResetAccess(
    owner: Boolean, sdk: Int, systemUser: Boolean, activeAdmin: Boolean, hasWipePolicy: () -> Boolean,
): FactoryResetAccess = when {
    !owner || (sdk < 34 && !systemUser) || !activeAdmin -> FactoryResetAccess.UNAVAILABLE
    hasWipePolicy() -> FactoryResetAccess.GRANTED
    else -> FactoryResetAccess.NEEDS_PERMISSION
}

/** This policy never targets the user's personal profile from a work profile. */
class FamilyPolicy(private val context: Context) {
    companion object {
        private val main by lazy { Handler(Looper.getMainLooper()) }
        private val playTimeout = Any()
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
        if (!owner || ScreenTimeService.googleSetup || playInstall.contains("packageName")) return@synchronized
        // A persisted Google inventory without a live session is a recovery
        // obligation, never permission to convert it into an idle update window.
        if (storeUpdates.wasGoogleSetup || !storeUpdates.eligible(automaticUpdates, enabled)) {
            closeStoreUpdates()
        } else if (guarded && !installers.busy && !playInstall.contains("packageName")) {
            storeUpdates.open()
        }
    }

    internal fun tryInstall(action: () -> Unit): Boolean {
        var ran = false
        return installers.tryInstall {
            val available = synchronized(FamilyPolicy::class.java) {
                if (playInstall.contains("packageName")) false
                else {
                    closeStoreUpdates()
                    true
                }
            }
            if (available) {
                action()
                ran = true
            }
        } && ran
    }

    internal fun closeStoreUpdates() = synchronized(FamilyPolicy::class.java) {
        if (owner && storeUpdates.active && storeUpdates.approvedPlay == null) storeUpdates.close(enabled)
    }

    // A package broadcast, shared URL or account change cannot start a setup session.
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
        if (!enabled) {
            refreshProfileApps()
            return@synchronized
        }
        val target = storeUpdates.approvedPlay
        val pending = storeUpdates.pendingPlay(name)
        try {
            storeUpdates.packageAdded(name)
            if (pending != null && storeUpdates.installedFromPlay(name)) markPlayInstalled(pending, name)
        } finally {
            // A new package ends the interactive window, even if another store installed it.
            if (target != null) closeApprovedPlay()
            refreshProfileApps()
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

    internal val resetAccess get() = factoryResetAccess(
        owner, Build.VERSION.SDK_INT, users.isSystemUser, dpm.isAdminActive(admin),
    ) { dpm.hasGrantedPolicy(admin, DeviceAdminInfo.USES_POLICY_WIPE_DATA) }

    internal val canFactoryReset get() = resetAccess == FactoryResetAccess.GRANTED

    // An update can add wipe-data to the XML while the active admin still has the old policies.
    internal fun requestResetPermission(): Intent {
        check(resetAccess == FactoryResetAccess.NEEDS_PERMISSION) {
            "La demande d’autorisation n’est plus disponible. Vérifiez les réglages de Familly."
        }
        return Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
            .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, admin)
            .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                "Autorisez Familly à réinitialiser ce téléphone à la demande d’un parent. " +
                    "Cette autorisation seule n’efface aucune donnée.")
    }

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
            if (settings.getBoolean("playUnavailable", false))
                "Play Store indisponible. Vérifiez son activation dans les applications système." else null,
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
                closeApprovedPlay()
                closeStoreUpdates()
                // Earlier versions hid or suspended Play independently of cleanup.
                // Restore only the factory store and leave install restrictions in place.
                val available = restoreEssentialApp(PlayStore.STORE)
                settings.edit().putBoolean("playUnavailable", !available).remove("storeVisible").apply()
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

    internal fun restoreGoogleSupervision(name: String): Boolean =
        synchronized(FamilyPolicy::class.java) {
            requireOwner()
            require(name in GoogleSupervision.packages)
            restoreEssentialApp(name)
        }

    @Suppress("DEPRECATION")
    private fun restoreEssentialApp(name: String): Boolean {
        val cleanup = InitialCleanup(context)
        val supervision = name in GoogleSupervision.packages
        try {
            val play = name == PlayStore.STORE
            if (play && !GoogleSupervision.system(pm.getApplicationInfo(name, PackageManager.MATCH_UNINSTALLED_PACKAGES).flags))
                return false
            if (supervision) {
                val info = pm.getApplicationInfo(name, PackageManager.MATCH_UNINSTALLED_PACKAGES)
                if (!GoogleSupervision.trusted(pm, name, info.flags)) return false
            }
            // A hidden app can be invisible even to a package query on some phones.
            if ((play || cleanup.wasHidden(name)) && dpm.isApplicationHidden(admin, name)) {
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
            if (!play && !supervision && !dpm.isUninstallBlocked(admin, name)) dpm.setUninstallBlocked(admin, name, true)
            if (pm.isPackageSuspended(name)) {
                check(dpm.setPackagesSuspended(admin, arrayOf(name), false).isEmpty())
            }
            check((play || supervision || dpm.isUninstallBlocked(admin, name)) &&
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
        if ((ScreenTimeService.googleSetup || storeUpdates.approvedPlay != null) && active == enabled) return@synchronized
        closeApprovedPlay()
        closeStoreUpdates()
        check(settings.edit().putBoolean("enabled", active).commit())
        applyRestrictions()
    }

    // Called with the ID and package of the same freshly revalidated approval.
    internal fun openApprovedPlay(id: String, name: String, expiresAt: Long, launch: () -> Unit) =
        synchronized(FamilyPolicy::class.java) {
            requireOwner()
            check(!ScreenTimeService.configuring && !installers.busy && !playInstall.contains("packageName")) {
                "Une autre installation ou configuration est en cours."
            }
            closeStoreUpdates()
            check(guarded && expiresAt > SystemClock.elapsedRealtime()) {
                "Vérifie le contrôle des installations et le délai de l’accord."
            }
            check(playInstall.edit().putString("packageName", name).putString("requestId", id)
                .putLong("expiresAt", expiresAt).commit())
            try {
                schedulePlayInstallExpiry(expiresAt)
                storeUpdates.openPlay(name, expiresAt, id)
                launch()
            } catch (e: Exception) {
                closeApprovedPlay()
                throw e
            }
        }

    private fun markPlayInstalled(id: String, name: String) {
        PlayRequests(context).transition(id, "approved", "installed", "Installée depuis Google Play.")
    }

    internal fun closeApprovedPlay(onlyPackage: String? = null) = synchronized(FamilyPolicy::class.java) {
        val name = playInstall.getString("packageName", null) ?: return@synchronized
        val id = playInstall.getString("requestId", null)
        if (onlyPackage != null && name != onlyPackage)
            return@synchronized
        if (owner) {
            if (storeUpdates.approvedPlay != null) storeUpdates.close(enabled)
            else if (enabled && !guarded) applyRestrictions()
        }
        clearPlayInstallWindow()
        if (id != null && owner && storeUpdates.installedFromPlay(name)) markPlayInstalled(id, name)
        main.post { MainActivity.foreground?.requestsChanged() }
    }

    fun expirePlayInstallWindow() = synchronized(FamilyPolicy::class.java) {
        if (!playInstall.contains("packageName")) return@synchronized
        val expiresAt = playInstall.getLong("expiresAt", 0L)
        if (expiresAt > SystemClock.elapsedRealtime()) {
            schedulePlayInstallExpiry(expiresAt)
            return@synchronized
        }
        closeApprovedPlay()
    }

    private fun clearPlayInstallWindow() {
        main.removeCallbacksAndMessages(playTimeout)
        check(playInstall.edit().clear().commit())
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
            .setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, expiresAt, pending)
        // The alarm is a process-death fallback. Android may batch it.
        val app = context.applicationContext
        main.removeCallbacksAndMessages(playTimeout)
        main.postDelayed({
            runCatching { FamilyPolicy(app).expirePlayInstallWindow() }
                .onFailure { Log.e("FamillyMDM", "Fermeture de Google Play impossible.", it) }
        }, playTimeout, (expiresAt - SystemClock.elapsedRealtime()).coerceAtLeast(1L))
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
    private fun manageableApps(): List<ApplicationInfo> {
        requireOwner()
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val launchable = pm.queryIntentActivities(launcher, 0).mapTo(mutableSetOf()) { it.activityInfo.packageName }
        val essential = InitialCleanup(context).essentialPackages()
        return pm.getInstalledApplications(0).filter { app ->
            val name = app.packageName
            PlayStore.validPackage(name) && !app.isResourceOverlay && app.enabled &&
                cleanupAction(name, app.flags, app.category, name in launchable, essential,
                    GoogleSupervision.trusted(pm, name, app.flags)) != CleanupAction.KEEP
        }
    }

    private val temporary get() = settings.getStringSet("profileSuspensions", null).orEmpty()

    private fun profileApps(apps: List<ApplicationInfo>) = ProfileApps(
        apps.associate { it.packageName to pm.isPackageSuspended(it.packageName) }, temporary,
    )

    fun apps(): List<Map<String, Any>> = synchronized(FamilyPolicy::class.java) {
        val apps = manageableApps()
        val policy = profileApps(apps)
        apps.sortedBy { it.loadLabel(pm).toString().lowercase() }.map {
            mapOf("packageName" to it.packageName, "label" to it.loadLabel(pm).toString(),
                "blocked" to policy.globallyBlocked(it.packageName), "system" to GoogleSupervision.system(it.flags))
        }
    }

    private fun applyApps(allowed: Set<String>?, rules: Map<String, Boolean> = emptyMap(),
                          apps: List<ApplicationInfo> = manageableApps()) {
        profileApps(apps).apply(ScreenTime.restrictApps(context, allowed), rules, { names ->
            check(settings.edit().putStringSet("profileSuspensions", names).commit())
        }) { names, blocked -> dpm.setPackagesSuspended(admin, names.toTypedArray(), blocked).toSet() }
    }

    // Keep the kiosk closed until Android confirms all suspensions for this profile.
    internal fun enterProfile(allowed: Set<String>?, open: () -> Unit) = synchronized(FamilyPolicy::class.java) {
        try {
            applyApps(allowed)
            open()
        } catch (e: RuntimeException) {
            // A lock can arrive while Android is changing suspensions. Undo any
            // releases even if the kiosk was already active and stays active.
            runCatching { refreshProfileApps() }
            throw e
        }
    }

    internal fun refreshProfileApps() = synchronized(FamilyPolicy::class.java) {
        val allowed = ScreenTime.restrictApps(context, ScreenTime.allowedApps(context))
        if (allowed == null && temporary.isEmpty()) return@synchronized
        try {
            applyApps(allowed)
        } catch (e: RuntimeException) {
            if (allowed != null && ScreenTime.profileOpen(context)) ScreenTime.endProfile(context)
            throw e
        }
    }

    fun suspendApp(name: String, blocked: Boolean) = synchronized(FamilyPolicy::class.java) {
        val apps = manageableApps()
        require(apps.any { it.packageName == name }) { "Application non modifiable." }
        applyApps(ScreenTime.allowedApps(context), mapOf(name to blocked), apps)
    }

    fun applySyncedApps(rules: Map<String, Boolean>) = synchronized(FamilyPolicy::class.java) {
        applyApps(ScreenTime.allowedApps(context), rules)
    }

    fun uninstallApp(name: String) {
        requireOwner()
        require(apps().any { it["packageName"] == name && it["system"] != true }) { "Application non modifiable." }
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
        MainActivity.foreground?.uninstallFinished(status == PackageInstaller.STATUS_SUCCESS)
        if (status != PackageInstaller.STATUS_SUCCESS) {
            Log.w("FamillyMDM", "La désinstallation distante n’a pas abouti.")
        } else {
            val name = intent.data?.schemeSpecificPart ?: return
            val pending = goAsync()
            ArchiveSync.removed(context.applicationContext, name, done = pending::finish)
        }
    }
}

class PolicyRestoreReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val policy = FamilyPolicy(context)
        ArchiveRemovalJob.schedule(context)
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
            Intent.ACTION_PACKAGE_ADDED -> if (!intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)) {
                intent.data?.schemeSpecificPart?.let(policy::packageAdded)
            }
        }
    }
}
