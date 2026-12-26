package org.familly.mdm

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.BatteryManager
import android.os.PowerManager
import android.os.SystemClock
import android.os.UserManager
import android.util.Log

/**
 * Android checks DISALLOW_INSTALL_APPS before it knows whether the store is
 * replacing a package. The foreground service monitors new packages during
 * idle updates and parent-initiated Google sign-in. Serialized by FamilyPolicy.
 */
@Suppress("DEPRECATION")
internal class StoreUpdateWindow(private val context: Context) {
    companion object {
        const val EXPIRE = "org.familly.mdm.EXPIRE_STORE_UPDATES"
        private const val BASELINE = "installed"
        private const val GOOGLE = "googleSetup"
        private const val PENDING = "pending"
        private const val FAILURES = "failures"
    }

    private val state = context.getSharedPreferences("store_updates", Context.MODE_PRIVATE)
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = ComponentName(context, FamilyAdminReceiver::class.java)
    private val pm = context.packageManager
    private val alarm get() = PendingIntent.getBroadcast(context, 0,
        Intent(context, PlayInstallGateReceiver::class.java).setAction(EXPIRE),
        PendingIntent.FLAG_IMMUTABLE)
    val active get() = state.contains(BASELINE)
    val wasGoogleSetup get() = active && state.getBoolean(GOOGLE, false)
    val warning get() = if (state.getStringSet(FAILURES, null).isNullOrEmpty()) null
        else "Android a refusé la suspension d’une application. Vérifiez la liste des applications."

    fun eligible(rule: AutomaticUpdates, protected: Boolean) = rule.permitsStoreUpdates(
        protected, context.getSystemService(PowerManager::class.java).isInteractive,
        context.getSystemService(BatteryManager::class.java).isCharging)

    // Include preinstalled Google apps, suspended apps and packages without a launcher.
    // A reinstall after removal has a new firstInstallTime.
    private fun inventory() = pm.getInstalledPackages(0).associate {
        it.packageName to "${it.packageName}:${it.firstInstallTime}"
    }

    fun open(googleSetup: Boolean = false) {
        if (active) return
        val before = inventory()
        check(context.packageName in before)
        check(state.edit().putStringSet(BASELINE, before.values.toSet())
            .putBoolean(GOOGLE, googleSetup).commit())
        try {
            // Backup if the service dies. Normally the service closes on wake or on
            // leaving the parent session, respectively.
            val now = SystemClock.elapsedRealtime()
            val deadline = if (googleSetup) {
                checkNotNull(ScreenTimeService.googleDeadline?.takeIf { it > now }) {
                    "La configuration Google a expiré. Recommencez depuis l’espace parent."
                }
            } else now + 30 * 60_000L
            context.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(
                AlarmManager.ELAPSED_REALTIME_WAKEUP, deadline, alarm)
            if (googleSetup) {
                check(ScreenTime.interactive(context)) { "Déverrouillez le téléphone pour continuer." }
            } else if (context.getSystemService(PowerManager::class.java).isInteractive ||
                !context.getSystemService(BatteryManager::class.java).isCharging) {
                close(true)
                return
            }
            dpm.clearUserRestriction(admin, UserManager.DISALLOW_INSTALL_APPS)
            val users = context.getSystemService(UserManager::class.java)
            check(!users.hasUserRestriction(UserManager.DISALLOW_INSTALL_APPS) &&
                users.hasUserRestriction(UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY))
        } catch (e: Exception) {
            close(true)
            throw e
        }
    }

    fun close(protected: Boolean) {
        val before = state.getStringSet(BASELINE, null) ?: return
        if (protected) {
            dpm.addUserRestriction(admin, UserManager.DISALLOW_INSTALL_APPS)
            check(context.getSystemService(UserManager::class.java)
                .hasUserRestriction(UserManager.DISALLOW_INSTALL_APPS))
            // A store may commit an already-open session after the screen wakes.
            val sessions = pm.packageInstaller.allSessions.mapNotNull { it.appPackageName }.toSet()
            val after = inventory()
            val pending = state.getStringSet(PENDING, emptySet()).orEmpty()
            for ((name, identity) in after) {
                if (identity !in before || name in pending) checkNewPackage(name)
            }
            check(state.edit().putStringSet(PENDING, sessions - after.keys).commit())
        }
        check(state.edit().remove(BASELINE).remove(GOOGLE).commit())
        context.getSystemService(AlarmManager::class.java).cancel(alarm)
    }

    fun packageAdded(name: String) {
        val pending = state.getStringSet(PENDING, null).orEmpty()
        if (active || name in pending) checkNewPackage(name)
        if (name in pending) state.edit().putStringSet(PENDING, pending - name).apply()
    }

    private fun checkNewPackage(name: String) {
        if (name == context.packageName) return
        val app = try {
            pm.getApplicationInfo(name, 0)
        } catch (_: PackageManager.NameNotFoundException) {
            return
        }
        if (app.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0 ||
            GoogleSupervision.trusted(pm, name, app.flags) ||
            pm.isPackageSuspended(name)) return
        val installer = pm.getInstallerPackageName(name)
        // A Play restoration can finish during maintenance. The parent cannot lift a
        // suspension from the inventory for a protected gallery or camera.
        if (installer == context.packageName || (installer == PlayStore.STORE && name in photoPackages)) return
        // A newly installed app stays unavailable until a parent enables it in Applications.
        val suspended = runCatching { dpm.setPackagesSuspended(admin, arrayOf(name), true).isEmpty() }
            .getOrDefault(false)
        val failed = state.getStringSet(FAILURES, null).orEmpty()
        if (!suspended) {
            Log.e("FamillyMDM", "Suspension d’une nouvelle application refusée.")
            state.edit().putStringSet(FAILURES, failed + name).apply()
        } else if (name in failed) {
            state.edit().putStringSet(FAILURES, failed - name).apply()
        }
    }
}
