package org.familly.mdm

import android.accounts.AccountManager
import android.accounts.OnAccountsUpdateListener
import android.app.ActivityManager
import android.app.ActivityOptions
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.UserManager
import android.util.Log
import kotlin.math.min

// Wake and power events end idle maintenance. Only actual screen-off or
// shutdown ends an interactive Google session here. update() also checks
// keyguard state, elapsed time and any newer parental block.
internal fun closeStoreOnSignal(action: String?, googleSetup: Boolean): Boolean = when (action) {
    Intent.ACTION_SHUTDOWN -> true
    Intent.ACTION_SCREEN_OFF -> googleSetup
    Intent.ACTION_SCREEN_ON, Intent.ACTION_USER_PRESENT, Intent.ACTION_POWER_DISCONNECTED -> !googleSetup
    else -> false
}

// A running local balance has a fixed monotonic deadline. Publish transitions
// immediately and renew the last encrypted report while the screen stays on.
internal class LocalTimeReports {
    private data class State(val running: Boolean, val value: Long, val renewal: Long, val profile: String?)
    private var last: State? = null
    private var refreshAt = 0L
    private var revision: String? = null

    fun changed(budget: TimeBudget, elapsed: Long, profileRevision: String? = null): Boolean {
        val running = budget.counting
        val next = if (budget.shared != null || budget.needsProfile) null else State(
            running, budget.remaining + if (running) budget.runningSince else 0L,
            budget.renewAt, budget.profileId,
        )
        if (revision == profileRevision && next == last && (next?.running != true || elapsed < refreshAt)) {
            return false
        }
        revision = profileRevision
        last = next
        refreshAt = elapsed + 30_000L
        return true
    }
}

/** Count unlocked screen time even while another app is open. No usage history is collected. */
class ScreenTimeService : Service() {
    companion object {
        private const val CHANNEL = "screen_time"
        private const val TAG = "FamillyTime"
        @Volatile private var running: ScreenTimeService? = null
        internal val monitoring get() = running != null
        internal val configuring get() = running?.configuration != null
        internal val googleDeadline get() = running?.configuration?.googleDeadline
        internal val googleSetup get() = googleDeadline != null
        @Volatile internal var warning: String = ""
            private set

        // Only the foreground activity can request this on the main thread. Nothing in
        // a service restart, intent or remote message can open a configuration session.
        internal fun openConfiguration(activity: MainActivity, googleSetup: Boolean = false, launch: () -> Unit) {
            check(MainActivity.foreground === activity && activity.parentSession &&
                ScreenTime.managed(activity) && ScreenTime.interactive(activity)) {
                "Déverrouillez l’espace parent sur le téléphone géré."
            }
            val service = checkNotNull(running) { "Compteur indisponible. Rouvrez Familly MDM." }
            check(!configuring) { "Configuration déjà en cours." }
            val access = ScreenTime.sample(activity, pause = true).access
            service.configuration = ParentConfiguration(SystemClock.elapsedRealtime(), access, googleSetup)
            try {
                // Release lock task synchronously, before asking Android to open another app.
                service.update()
                check(configuring && activity.parentSession &&
                    service.activities.lockTaskModeState == ActivityManager.LOCK_TASK_MODE_NONE) {
                    "Android n’a pas autorisé la sortie du mode kiosque."
                }
                if (googleSetup) service.installations.beginGoogleSetup()
                launch()
            } catch (e: RuntimeException) {
                endConfiguration()
                throw e
            }
        }

        internal fun endConfiguration() {
            val service = running ?: return
            if (service.configuration == null) return
            service.clearConfiguration()
            service.update()
        }

        // Keep lock task and its activity-start restriction in force. Only
        // the system permission dialog gets a temporary entry, never a
        // speech provider, the keyboard, or the Android settings app.
        internal fun beginReadingPrompt(activity: MainActivity, controller: ComponentName) {
            check(MainActivity.foreground === activity && !activity.parentSession &&
                ScreenTime.interactive(activity) && ScreenTime.reading(activity) != null)
            val service = checkNotNull(running)
            service.readingPrompt = controller.packageName
            service.update()
            check(service.readingPrompt != null && service.policy.isLockTaskPermitted(controller.packageName))
        }

        internal fun endReadingPrompt() {
            val service = running ?: return
            if (service.readingPrompt == null) return
            service.readingPrompt = null
            service.update()
        }

        // Re-evaluate the kiosk immediately on the main thread, even with another app in front.
        internal fun accessChanged(context: Context) {
            val service = running
            if (service == null) {
                refresh(context)
                return
            }
            service.handler.post {
                if (running === service) service.update() else refresh(context)
            }
        }

        fun refresh(context: Context) {
            if (!ScreenTime.managed(context)) return
            try {
                context.startForegroundService(Intent(context, ScreenTimeService::class.java))
            } catch (e: RuntimeException) {
                warning = "Le suivi du temps n’a pas démarré. Rouvrez l’application avant de confier le téléphone."
                Log.e(TAG, "Démarrage du compteur refusé.", e)
            }
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val admin by lazy { ComponentName(this, FamilyAdminReceiver::class.java) }
    private val policy by lazy { getSystemService(DevicePolicyManager::class.java) }
    private val activities by lazy { getSystemService(ActivityManager::class.java) }
    private val installations by lazy { FamilyPolicy(applicationContext) }
    @Volatile private var configuration: ParentConfiguration? = null
    private var wasConfiguring = false
    private var readingPrompt: String? = null
    private var appliedPrompt: String? = null
    private var canShowMessages = false
    private var locked: Boolean? = null
    private var counting = false
    private var accessBlocked: Boolean? = null
    private var needsProfile: Boolean? = null
    private var lastFilter: Boolean? = null
    private val reports = LocalTimeReports()
    private var reporting = false
    private var reportAgain = false
    private val retryReport = Runnable { reportLocalTime() }

    private fun reportLocalTime() {
        handler.removeCallbacks(retryReport)
        if (reporting) {
            reportAgain = true
            return
        }
        reporting = true
        val app = applicationContext
        MainActivity.worker.execute {
            val failed = runCatching { RemoteApprovals(app).reportLocalTime() }.isFailure
            handler.post {
                reporting = false
                if (running !== this) return@post
                if (reportAgain) {
                    reportAgain = false
                    reportLocalTime()
                } else if (failed) {
                    // While waiting for a PIN the balance never ticks. Retry
                    // the latest revision even if the child stays signed out.
                    handler.postDelayed(retryReport, 30_000L)
                }
            }
        }
    }
    private val wake = Runnable { update() }
    // Account visibility is limited. Ignore account details and always reconcile on
    // package events and startup too, including when no account is visible to us.
    private val accountChanges = OnAccountsUpdateListener {
        val policy = installations
        MainActivity.worker.execute {
            runCatching { policy.restoreGoogleSupervision() }
                .onFailure { Log.w(TAG, "Supervision Google indisponible.", it) }
        }
    }
    private var accounts: AccountManager? = null
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val action = intent.action
            val ending = action == Intent.ACTION_SCREEN_OFF || action == Intent.ACTION_SHUTDOWN
            if (ending) ScreenTime.endProfile(context)
            val google = configuration?.googleSetup == true
            if (closeStoreOnSignal(action, google)) {
                if (google) clearConfiguration() else updateStores(close = true)
            } else if (action == Intent.ACTION_SCREEN_OFF || action == Intent.ACTION_POWER_CONNECTED) {
                updateStores()
            }
            update(pause = ending)
        }
    }

    private val packages = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val name = intent.data?.schemeSpecificPart ?: return
            if (intent.action != Intent.ACTION_PACKAGE_ADDED) return
            runCatching {
                if (!intent.getBooleanExtra(Intent.EXTRA_REPLACING, false)) installations.packageAdded(name)
                else {
                    if (name in GoogleSupervision.packages) installations.restoreGoogleSupervision(name)
                    installations.closeApprovedPlay(onlyPackage = name)
                    installations.refreshProfileApps()
                }
                AppSync.refresh(applicationContext)
                MainActivity.foreground?.requestsChanged()
            }.onFailure {
                runCatching { installations.closeApprovedPlay() }
                updateStores(close = true)
            }
        }
    }

    private fun clearConfiguration() {
        if (configuration?.googleSetup == true) updateStores(close = true)
        configuration = null
    }

    private fun updateStores(close: Boolean = false) {
        try {
            if (close) installations.closeStoreUpdates()
            else if (configuration?.googleSetup != true) installations.refreshStoreUpdates()
        } catch (e: Exception) {
            Log.e(TAG, "Erreur de protection des installations.", e)
            warning = "Vérifiez le contrôle des installations et les applications installées."
        }
    }

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        val notifications = getSystemService(NotificationManager::class.java)
        notifications.createNotificationChannel(
            NotificationChannel(CHANNEL, "Temps d’écran", NotificationManager.IMPORTANCE_LOW)
        )
        startForeground(7102, notification(0))
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(Intent.ACTION_POWER_DISCONNECTED)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_SHUTDOWN)
        }
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(receiver, filter, RECEIVER_NOT_EXPORTED)
        else registerReceiver(receiver, filter)
        val added = IntentFilter(Intent.ACTION_PACKAGE_ADDED).apply {
            addDataScheme("package")
        }
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(packages, added, RECEIVER_NOT_EXPORTED)
        else registerReceiver(packages, added)
        // Never inherit a global installation permission from a previous process.
        runCatching { installations.closeApprovedPlay() }
        running = this
        if (ScreenTime.managed(this)) {
            ArchiveSync.recover(applicationContext)
            accounts = runCatching {
                AccountManager.get(applicationContext).also {
                    it.addOnAccountsUpdatedListener(accountChanges, handler, true, arrayOf(GoogleSupervision.ACCOUNT_TYPE))
                }
            }.getOrNull()
        }
        // Resume waiting for pending approvals after a reboot or process restart.
        val context = applicationContext
        MainActivity.worker.execute { PlaySyncJob.refresh(context) }
    }

    private fun notification(remaining: Long): Notification = Notification.Builder(this, CHANNEL)
        .setSmallIcon(R.drawable.ic_family)
        .setOnlyAlertOnce(true)
        .setOngoing(true)
        .apply {
            if (remaining > 0) {
                setContentTitle("Configuration par le parent")
                setContentText("Touchez pour terminer et revenir dans Familly.")
                setWhen(System.currentTimeMillis() + remaining)
                setUsesChronometer(true)
                setChronometerCountDown(true)
                setContentIntent(PendingIntent.getActivity(this@ScreenTimeService, 0,
                    familyIntent(), PendingIntent.FLAG_IMMUTABLE))
            } else {
                setContentTitle("Temps d’écran familial")
                setContentText("Le compteur suit le temps passé sur le téléphone déverrouillé.")
            }
        }.build()

    private fun familyIntent() = Intent(this, MainActivity::class.java).addFlags(
        Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
    )

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (ScreenTime.managed(this)) updateStores()
        update()
        return START_STICKY
    }

    override fun onDestroy() {
        endReadingPrompt()
        endConfiguration()
        ScreenTime.sample(this, close = true)
        running = null
        runCatching { installations.closeApprovedPlay() }
        updateStores(close = true)
        handler.removeCallbacks(wake)
        handler.removeCallbacks(retryReport)
        accounts?.removeOnAccountsUpdatedListener(accountChanges)
        unregisterReceiver(packages)
        unregisterReceiver(receiver)
        super.onDestroy()
    }

    private fun update(pause: Boolean = false) {
        handler.removeCallbacks(wake)
        if (!ScreenTime.managed(this)) {
            stopSelf()
            return
        }
        try {
            val interactive = !pause && ScreenTime.interactive(this)
            var b = ScreenTime.sample(this, pause)
            val remaining = configuration?.remaining(SystemClock.elapsedRealtime(), interactive, b.access) ?: 0L
            if (configuration != null && remaining == 0L) {
                clearConfiguration()
                b = ScreenTime.sample(this, pause)
            }
            val kiosk = b.locked && !configuring
            if (!kiosk || !interactive || !b.canEarn) readingPrompt = null
            if (reports.changed(b, SystemClock.elapsedRealtime(), ScreenTime.profileRevision(this))) reportLocalTime()
            // Includes service restarts and devices which unlock without USER_PRESENT.
            val ready = interactive && !configuring && !kiosk
            if (!ready) installations.closeApprovedPlay()
            if (ready && !canShowMessages) ChildAlerts.resumePending(applicationContext)
            canShowMessages = ready
            val filter = b.locked && TimeoutCalls.hasFilter(this)
            val transition = b.locked != locked || b.access.blocked != accessBlocked || filter != lastFilter ||
                b.needsProfile != needsProfile || wasConfiguring != configuring
            // The kiosk may finish closing after the profile has already changed.
            var notifyTime = transition || b.counting != counting
            counting = b.counting
            if (transition || readingPrompt != appliedPrompt || warning.isNotEmpty()) {
                val oldWarning = warning
                // A policy rejected by one manufacturer must not disable the other protections.
                val failures = mutableListOf<String>()
                fun applyPolicy(label: String, action: () -> Unit) {
                    try {
                        action()
                    } catch (e: RuntimeException) {
                        Log.e(TAG, "Restriction refusée ($label).", e)
                        failures.add(label)
                    }
                }
                applyPolicy("heure") { restriction(UserManager.DISALLOW_CONFIG_DATE_TIME, true) }
                applyPolicy("appels") { TimeoutCalls.enforce(this, b.locked) }
                applyPolicy("superpositions") { restriction(UserManager.DISALLOW_CREATE_WINDOWS, kiosk) }
                applyPolicy("verrouillage") {
                    configureKiosk(kiosk)
                    appliedPrompt = readingPrompt
                }
                if (b.needsProfile || needsProfile != false || oldWarning.isNotEmpty()) {
                    applyPolicy("applications") { installations.refreshProfileApps() }
                }
                if (wasConfiguring != configuring) {
                    applyPolicy("notification") {
                        getSystemService(NotificationManager::class.java).notify(7102, notification(remaining))
                    }
                    wasConfiguring = configuring
                }
                warning = if (failures.isEmpty()) "" else "Restrictions refusées par Android • ${failures.joinToString()}."
                locked = b.locked
                needsProfile = b.needsProfile
                accessBlocked = b.access.blocked
                lastFilter = filter
                if (warning != oldWarning) notifyTime = true
            }
            if (notifyTime) MainActivity.foreground?.timeChanged()

            // On a shared device bring Familly back behind the Android keyguard before the next wake.
            if (kiosk && (interactive || b.needsProfile) && activities.lockTaskModeState != ActivityManager.LOCK_TASK_MODE_LOCKED) {
                val current = MainActivity.foreground
                if (current != null) {
                    if (policy.isLockTaskPermitted(packageName)) current.startLockTask()
                } else {
                    val options = ActivityOptions.makeBasic().setLockTaskEnabled(policy.isLockTaskPermitted(packageName))
                    startActivity(familyIntent(), options.toBundle())
                }
            }

            // SCREEN_ON may precede the dismissal of a non-secure keyguard.
            if (!pause && getSystemService(android.os.PowerManager::class.java).isInteractive) {
                val finalWait = b.punishment?.takeIf { it.waiting }?.let {
                    it.deadline - System.currentTimeMillis()
                }
                val deadline = when {
                    remaining > 0 -> remaining
                    finalWait != null && finalWait > 0 -> finalWait
                    b.access.blocked || b.needsProfile -> 2_000L
                    b.locked && b.renewAt == 0L -> 2_000L
                    b.locked -> b.renewAt - System.currentTimeMillis()
                    b.runningSince >= 0 -> min(b.remaining, b.renewAt - System.currentTimeMillis())
                    else -> 1_000L
                }
                val checkIn = when {
                    b.punishment != null -> 1_000L
                    b.locked -> 2_000L
                    b.shared != null -> 5_000L
                    else -> 20_000L
                }
                handler.postDelayed(wake, deadline.coerceIn(1L, checkIn))
            }
        } catch (e: RuntimeException) {
            warning = "Contrôle du temps interrompu. Nouvelle tentative en cours."
            Log.e(TAG, "Contrôle du temps interrompu, nouvelle tentative dans deux secondes.", e)
            handler.postDelayed(wake, 2_000L)
        }
    }

    private fun restriction(rule: String, active: Boolean) {
        if (policy.getUserRestrictions(admin).getBoolean(rule) == active) return
        if (active) policy.addUserRestriction(admin, rule) else policy.clearUserRestriction(admin, rule)
    }

    private fun configureKiosk(enabled: Boolean) {
        if (enabled) {
            val block = if (Build.VERSION.SDK_INT >= 30)
                DevicePolicyManager.LOCK_TASK_FEATURE_BLOCK_ACTIVITY_START_IN_TASK else 0
            policy.setLockTaskFeatures(admin, DevicePolicyManager.LOCK_TASK_FEATURE_KEYGUARD or block)
            val packages = listOfNotNull(packageName, readingPrompt) + TimeoutCalls.systemPackages(this)
            policy.setLockTaskPackages(admin, packages.distinct().toTypedArray())
        } else if (policy.isLockTaskPermitted(packageName)) {
            if (activities.lockTaskModeState == ActivityManager.LOCK_TASK_MODE_LOCKED) {
                runCatching { MainActivity.foreground?.stopLockTask() }
            }
            // Also releases a locked task if the activity was recreated or a call is in front.
            policy.setLockTaskPackages(admin, emptyArray())
        }
    }
}
