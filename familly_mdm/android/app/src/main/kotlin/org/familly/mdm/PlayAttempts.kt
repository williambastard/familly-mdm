package org.familly.mdm

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.widget.Toast
import java.util.concurrent.Executors

/** Opt-in, Play Store clicks only. No window access, screen captures or automated taps. */
class PlayAttemptService : AccessibilityService() {
    companion object {
        private fun prefs(context: Context) = context.getSharedPreferences("device", MODE_PRIVATE)
        fun consented(context: Context) = prefs(context).getBoolean("playClicks", false)

        fun catalogConsent(context: Context) = consented(context) &&
            prefs(context).getBoolean("preparePlayApk", false)

        fun consent(context: Context, enabled: Boolean) {
            check(prefs(context).edit().putBoolean("playClicks", enabled)
                .putBoolean("preparePlayApk", enabled).commit())
        }

        fun enabled(context: Context) = consented(context) &&
            context.getSystemService(AccessibilityManager::class.java)
                .getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
                .any { it.resolveInfo.serviceInfo.packageName == context.packageName &&
                    it.resolveInfo.serviceInfo.name == PlayAttemptService::class.java.name }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (event.eventType != AccessibilityEvent.TYPE_VIEW_CLICKED || !consented(this)) return
        val name = PlayStore.clickedPackage(event.packageName?.toString(),
            (event.text + listOfNotNull(event.contentDescription)).map { it.toString() }) ?: return
        val context = applicationContext
        MainActivity.worker.execute {
            if (!consented(context) || !ScreenTime.managed(context) ||
                ScreenTime.allowedDuringTimeout(context) != null) return@execute
            val policy = FamilyPolicy(context)
            runCatching { policy.expirePlayInstallWindow() }
            if (name in GoogleSupervision.packages) {
                // Even an approved listing must not let a child open the global install window.
                if (policy.guarded) runCatching { policy.restoreGoogleSupervision(name, requested = true) }
                return@execute
            }
            if (policy.alreadyUpdatable(name)) return@execute
            if (name.isNotEmpty() && ApkQueue(context).list().any {
                    it["source"] == "play" && it["packageName"] == name && it["status"] == "approved"
                }) {
                if (!policy.guarded) return@execute
                val message = runCatching {
                    policy.allowApprovedPlayInstall(name)
                    "Accord reçu. Touchez encore « Installer » dans Google Play sous 5 minutes."
                }.getOrElse { it.message ?: "Impossible d’ouvrir l’installation Google Play." }
                Handler(Looper.getMainLooper()).post {
                    Toast.makeText(context, message, Toast.LENGTH_LONG).show()
                }
                return@execute
            }
            if (!policy.guarded) return@execute
            val message = try {
                if (name.isNotEmpty() && catalogConsent(context) &&
                    FdroidRequests.start(context, name, fromClick = true)) {
                    Handler(Looper.getMainLooper()).post {
                        Toast.makeText(context, "Recherche de l’application sur F-Droid…", Toast.LENGTH_SHORT).show()
                    }
                    return@execute
                }
                ApkQueue(context).submitPlay(name)
                if (name.isEmpty()) "Tentative enregistrée. Partage la fiche avec Familly MDM pour demander l’accord."
                else "Demande Google Play enregistrée."
            } catch (_: IllegalArgumentException) {
                return@execute // Same pending request. Never send a new push for each tap.
            } catch (_: Exception) {
                "Demande impossible. Vérifie la file dans Familly MDM."
            }
            Handler(Looper.getMainLooper()).post {
                Toast.makeText(context, message, Toast.LENGTH_LONG).show()
            }
            PlaySyncJob.refresh(context, immediate = true)
        }
    }

    override fun onInterrupt() = Unit
}

/** Keep the existing persisted job ID and component across upgrades. The live
 * listener handles both APK and Play decisions while the managed service runs. */
class PlaySyncJob : JobService() {
    companion object {
        private const val JOB_ID = 7104
        private const val CHILD_ALERTS_JOB_ID = 7111
        private val network = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
        private var watching = false

        // All queue and pairing operations use the same serial worker as the app.
        private fun canWatch(context: Context, remote: RemoteApprovals) =
            remote.linked && remote.relay.configured &&
                (ScreenTime.managed(context) || MainActivity.foreground != null ||
                    Settings.canDrawOverlays(context) && ScreenTime.interactive(context))

        private fun pending(context: Context, remote: RemoteApprovals) =
            remote.linked && remote.relay.configured &&
                (ScreenTime.managed(context) && FamilyPolicy(context).enabled || ManagedPlay.enabled(context)) &&
                ApkQueue(context).list().any { it["status"] == "pending" }

        // A limited child has no screen-time service to listen while Familly is closed.
        private fun limitedAlerts(context: Context, remote: RemoteApprovals) =
            remote.linked && remote.relay.configured && !ScreenTime.managed(context) &&
                (Settings.canDrawOverlays(context) || ChildAlerts.enabled(context))

        // A limited device has no ScreenTimeService. Resume the live listener while the
        // process is available and leave the persisted job as a fallback if Android stops it.
        private var unlockReceiver: BroadcastReceiver? = null

        private fun listenForUnlock(context: Context, enabled: Boolean) {
            val app = context.applicationContext
            if (!enabled) {
                unlockReceiver?.let { app.unregisterReceiver(it) }
                unlockReceiver = null
            } else if (unlockReceiver == null) {
                val receiver = object : BroadcastReceiver() {
                    override fun onReceive(context: Context, intent: Intent) {
                        ChildAlerts.resumePending(app)
                        MainActivity.worker.execute { refresh(app) }
                    }
                }
                val filter = IntentFilter(Intent.ACTION_USER_PRESENT)
                if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(receiver, filter, RECEIVER_NOT_EXPORTED)
                else app.registerReceiver(receiver, filter)
                unlockReceiver = receiver
            }
        }

        // Wait off the policy worker. A missed signal is recovered from the mailbox
        // version, which advances here only once all commands were processed.
        private fun watch(context: Context, remote: RemoteApprovals, tag: String? = null,
                          legacy: List<String>? = null) {
            if (watching || !canWatch(context, remote)) return
            val link = remote.local()
            val server = remote.relay.server
            val seconds = remote.syncSeconds
            watching = true
            network.execute {
                var next = tag
                var fallback = false
                val result = runCatching {
                    val signal = remote.relay.subscribe(link.channel, "answers", link.relayCredential,
                        server, tag, seconds)
                    fallback = signal == null
                    if (!fallback && signal == tag) null else {
                        next = signal
                        remote.relay.get(link.channel, "answers", link.relayCredential, server) {
                            if (it != null) next = it
                        }
                    }
                }
                MainActivity.worker.execute handleBatch@{
                    watching = false
                    if (!canWatch(context, remote)) return@handleBatch
                    fun samePair() = remote.local().channel == link.channel && remote.relay.server == server
                    if (!samePair()) {
                        watch(context, remote)
                        return@handleBatch
                    }
                    val messages = result.getOrNull()
                    val success = result.isSuccess && (messages == null || messages == legacy || runCatching {
                        remote.syncChild(received = messages)
                    }.isSuccess)
                    if (messages != null && messages != legacy) {
                        main.post { MainActivity.foreground?.requestsChanged() }
                    } else if (success && ManagedPlay.enabled(context)) {
                        runCatching {
                            if (ManagedPlay.reconcile(context, ApkQueue(context))) {
                                main.post { MainActivity.foreground?.requestsChanged() }
                            }
                            remote.refreshManagedPlay(link)
                        }
                    }
                    val delay = if (success && !fallback) 100L else remote.syncSeconds * 1000L
                    main.postDelayed({
                        MainActivity.worker.execute resume@{
                            if (!canWatch(context, remote)) return@resume
                            if (!samePair()) watch(context, remote)
                            else watch(context, remote, if (success) next else tag,
                                if (success && fallback) messages else null)
                        }
                    }, delay)
                }
            }
        }

        fun refresh(context: Context, immediate: Boolean = false) {
            val remote = RemoteApprovals(context)
            watch(context, remote)
            runCatching {
                val scheduler = context.getSystemService(JobScheduler::class.java)
                val scheduled = scheduler.getPendingJob(CHILD_ALERTS_JOB_ID) != null
                val limited = limitedAlerts(context, remote)
                listenForUnlock(context, limited && Settings.canDrawOverlays(context))
                if (!limited) {
                    if (scheduled) scheduler.cancel(CHILD_ALERTS_JOB_ID)
                } else if (!scheduled) {
                    scheduler.schedule(JobInfo.Builder(CHILD_ALERTS_JOB_ID, ComponentName(context, PlaySyncJob::class.java))
                        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                        .setPeriodic(15 * 60_000L)
                        .setPersisted(true)
                        .build())
                }
            }
            if (!pending(context, remote)) return
            runCatching {
                val scheduler = context.getSystemService(JobScheduler::class.java)
                if (scheduler.getPendingJob(JOB_ID) == null) {
                    scheduler.schedule(JobInfo.Builder(JOB_ID, ComponentName(context, PlaySyncJob::class.java))
                        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                        .setMinimumLatency(60_000)
                        .setBackoffCriteria(60_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                        .setPersisted(true)
                        .build())
                }
            }
            if (immediate) runCatching { remote.syncChild(requestsOnly = true) }
        }
    }

    private var running: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        running = params
        MainActivity.worker.execute {
            val context = applicationContext
            val remote = RemoteApprovals(context)
            val retry = if (params.jobId == CHILD_ALERTS_JOB_ID) {
                runCatching {
                    refresh(context)
                    if (limitedAlerts(context, remote)) remote.syncChild(requestsOnly = true)
                }
                false
            } else runCatching {
                if (pending(context, remote)) {
                    watch(context, remote)
                    remote.syncChild(requestsOnly = true)
                }
                pending(context, remote)
            }.getOrDefault(true)
            Handler(Looper.getMainLooper()).post {
                if (running === params) {
                    running = null
                    jobFinished(params, retry)
                    MainActivity.foreground?.requestsChanged()
                }
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running = null
        return true
    }
}
