package org.familly.mdm

import android.app.AlarmManager
import android.app.PendingIntent
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.os.UserManager
import android.util.Log

/**
 * Android checks DISALLOW_INSTALL_APPS before it knows whether the store is
 * replacing a package. The foreground service monitors new packages during
 * idle updates, Google sign-in and approved Play installs. Serialized by FamilyPolicy.
 */
@Suppress("DEPRECATION")
internal class StoreUpdateWindow(private val context: Context) {
    companion object {
        const val EXPIRE = "org.familly.mdm.EXPIRE_STORE_UPDATES"
        private const val BASELINE = "installed"
        private const val GOOGLE = "googleSetup"
        private const val PLAY = "approvedPlay"
        private const val REQUEST = "playRequest"
        private const val EXISTING_SESSIONS = "existingSessions"
        private const val PLAY_SESSIONS = "playSessions"
        private const val PENDING = "pending"
        private const val FAILURES = "failures"
        private var observer: PlayObserver? = null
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
    val approvedPlay get() = if (active) state.getString(PLAY, null) else null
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
        if (active) {
            check(approvedPlay == null && wasGoogleSetup == googleSetup)
            return
        }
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
            allowStore()
        } catch (e: Exception) {
            close(true)
            throw e
        }
    }

    // FamilyPolicy owns the deadline and alarm for an interactive Play listing.
    fun openPlay(name: String, expiresAt: Long, requestId: String) {
        require(PlayStore.validPackage(name) && FamilyLink.managedRequestId.matches(requestId))
        check(!active) { "Une installation est déjà en cours." }
        val before = inventory()
        check(context.packageName in before)
        val existing = pm.packageInstaller.allSessions.map { it.sessionId.toString() }.toSet()
        check(state.edit().putStringSet(BASELINE, before.values.toSet())
            .putString(PLAY, name).putString(REQUEST, requestId)
            .putStringSet(EXISTING_SESSIONS, existing).remove(GOOGLE).commit())
        try {
            check(ScreenTime.interactive(context) && SystemClock.elapsedRealtime() < expiresAt) {
                "Déverrouille le téléphone et ouvre à nouveau Google Play."
            }
            observeSessions()
            allowStore()
        } catch (e: Exception) {
            close(true)
            throw e
        }
    }

    private fun allowStore() {
        dpm.clearUserRestriction(admin, UserManager.DISALLOW_INSTALL_APPS)
        val users = context.getSystemService(UserManager::class.java)
        check(!users.hasUserRestriction(UserManager.DISALLOW_INSTALL_APPS) &&
            users.hasUserRestriction(UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY))
    }

    fun installedFromPlay(name: String): Boolean = try {
        val flags = pm.getApplicationInfo(name, 0).flags
        val source = if (Build.VERSION.SDK_INT >= 30) pm.getInstallSourceInfo(name).initiatingPackageName
            else pm.getInstallerPackageName(name)
        flags and ApplicationInfo.FLAG_INSTALLED != 0 && source == PlayStore.STORE &&
            pm.getApplicationInfo(PlayStore.STORE, 0).flags and
                (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
    } catch (_: PackageManager.NameNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    fun close(protected: Boolean) {
        val before = state.getStringSet(BASELINE, null) ?: return
        val target = approvedPlay
        val edit = state.edit()
        if (protected) {
            dpm.addUserRestriction(admin, UserManager.DISALLOW_INSTALL_APPS)
            check(context.getSystemService(UserManager::class.java)
                .hasUserRestriction(UserManager.DISALLOW_INSTALL_APPS))
            // A store may commit an already-open session after the screen wakes.
            if (target != null || playSessions.isNotEmpty()) observeSessions()
            val sessions = pm.packageInstaller.allSessions
            val after = inventory()
            val pending = state.getStringSet(PENDING, emptySet()).orEmpty()
            for ((name, identity) in after) {
                if (identity !in before || name in pending) checkNewPackage(name)
            }
            edit.putStringSet(PENDING, sessions.mapNotNull { it.appPackageName }.toSet() - after.keys)
            if (target != null && target !in after && observer != null) {
                val existing = state.getStringSet(EXISTING_SESSIONS, null).orEmpty()
                val requestId = checkNotNull(state.getString(REQUEST, null))
                val started = sessions.filter { it.installerPackageName == PlayStore.STORE &&
                    it.appPackageName == target && it.sessionId.toString() !in existing }
                edit.putStringSet(PLAY_SESSIONS, playSessions + started.map { "${it.sessionId}:$target:$requestId" })
            }
        }
        check(edit.remove(BASELINE).remove(GOOGLE).remove(PLAY).remove(REQUEST).remove(EXISTING_SESSIONS).commit())
        if (target == null) context.getSystemService(AlarmManager::class.java).cancel(alarm)
        stopObservingIfIdle()
    }

    fun packageAdded(name: String) {
        val pending = state.getStringSet(PENDING, null).orEmpty()
        val delayed = pendingPlay(name) != null
        val before = state.getStringSet(BASELINE, null)
        val identity = if (before == null) null else try {
            "$name:${pm.getPackageInfo(name, 0).firstInstallTime}"
        } catch (_: PackageManager.NameNotFoundException) {
            return
        }
        if (delayed || name in pending || before != null && identity != null && identity !in before) {
            checkNewPackage(name)
        }
        val remaining = playSessions.filterNot { it.substringAfter(':').substringBefore(':') == name }.toSet()
        if (name in pending || remaining.size != playSessions.size) {
            val edit = state.edit().putStringSet(PENDING, pending - name).putStringSet(PLAY_SESSIONS, remaining)
            // A late Play download can finish in a different window. Its closing
            // inventory must not suspend this exact install after consuming the session.
            if (delayed && before != null && identity != null && installedFromPlay(name)) {
                edit.putStringSet(BASELINE, before + identity)
            }
            check(edit.commit())
            stopObservingIfIdle()
        }
    }

    // Persist sessionId:packageName:requestId, never a package-wide permission.
    private val playSessions get() = state.getStringSet(PLAY_SESSIONS, null).orEmpty()

    fun pendingPlay(name: String): String? {
        if (playSessions.isEmpty()) return null
        observeSessions()
        stopObservingIfIdle()
        return playSessions.firstOrNull { it.substringAfter(':').substringBefore(':') == name }
            ?.substringAfterLast(':')
    }

    private fun observeSessions() {
        if (observer != null) return
        val callback = PlayObserver(context.applicationContext)
        try {
            pm.packageInstaller.registerSessionCallback(callback, Handler(Looper.getMainLooper()))
        } catch (e: RuntimeException) {
            // Keep the normal monitoring of pending packages, without granting an exception.
            state.edit().remove(PLAY_SESSIONS).apply()
            Log.w("FamillyMDM", "Suivi de la session Google Play indisponible.", e)
            return
        }
        observer = callback
        if (playSessions.isEmpty()) return
        // After a process restart only a session still known to Android can retain its approval.
        val live = pm.packageInstaller.allSessions.filter { it.installerPackageName == PlayStore.STORE }
            .map { "${it.sessionId}:${it.appPackageName}" }.toSet()
        val valid = playSessions.filter { it.substringBeforeLast(':') in live }.toSet()
        if (valid.size != playSessions.size) check(state.edit().putStringSet(PLAY_SESSIONS, valid).commit())
    }

    private fun stopObservingIfIdle() {
        if (approvedPlay != null || playSessions.isNotEmpty()) return
        val callback = observer ?: return
        pm.packageInstaller.unregisterSessionCallback(callback)
        observer = null
    }

    // Android may remove a completed session before delivering PACKAGE_ADDED.
    private class PlayObserver(private val app: Context) : PackageInstaller.SessionCallback() {
        // Restore the global restriction as soon as the first new session can
        // be identified, even for an unexpected package. Only close() may
        // retain a specific session started by Play for the approved listing.
        private fun checkSession(id: Int) = synchronized(FamilyPolicy::class.java) {
            if (observer !== this) return@synchronized
            val store = StoreUpdateWindow(app)
            val target = store.approvedPlay ?: return@synchronized
            if (id.toString() in store.state.getStringSet(EXISTING_SESSIONS, null).orEmpty()) return@synchronized
            try {
                val session = store.pm.packageInstaller.getSessionInfo(id) ?: return@synchronized
                if (!session.appPackageName.isNullOrBlank()) {
                    FamilyPolicy(app).closeApprovedPlay(onlyPackage = target)
                }
            } catch (e: RuntimeException) {
                // PACKAGE_ADDED, foreground monitoring and expiry remain armed.
                Log.w("FamillyMDM", "Vérification de la session Google Play indisponible.", e)
            }
        }

        override fun onCreated(sessionId: Int) = checkSession(sessionId)
        override fun onBadgingChanged(sessionId: Int) = checkSession(sessionId)
        override fun onActiveChanged(sessionId: Int, active: Boolean) = checkSession(sessionId)
        override fun onProgressChanged(sessionId: Int, progress: Float) = Unit
        override fun onFinished(sessionId: Int, success: Boolean): Unit = synchronized(FamilyPolicy::class.java) {
            if (observer !== this) return@synchronized
            val store = StoreUpdateWindow(app)
            val entry = store.playSessions.firstOrNull { it.startsWith("$sessionId:") } ?: return@synchronized
            try {
                if (success) FamilyPolicy(app).packageAdded(entry.substringAfter(':').substringBefore(':'))
            } catch (e: RuntimeException) {
                Log.e("FamillyMDM", "Vérification de l’installation Google Play impossible.", e)
            } finally {
                if (entry in store.playSessions) {
                    store.state.edit().putStringSet(PLAY_SESSIONS, store.playSessions - entry).apply()
                }
                store.stopObservingIfIdle()
            }
        }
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
        if ((name == approvedPlay || pendingPlay(name) != null) && installedFromPlay(name)) return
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
