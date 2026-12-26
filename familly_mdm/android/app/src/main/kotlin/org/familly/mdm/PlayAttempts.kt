package org.familly.mdm

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.widget.Toast
import java.util.concurrent.Executors

/** Opt-in, Play Store clicks only. No window access, screen captures or automated taps. */
class PlayAttemptService : AccessibilityService() {
    companion object {
        private fun prefs(context: Context) = context.getSharedPreferences("device", MODE_PRIVATE)
        fun consented(context: Context) = prefs(context).getBoolean("playClicks", false)

        fun consent(context: Context, enabled: Boolean) {
            check(prefs(context).edit().putBoolean("playClicks", enabled).commit())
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
        private val network = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
        private var watching = false

        // All queue and pairing operations use the same serial worker as the app.
        private fun canWatch(context: Context, remote: RemoteApprovals) =
            remote.linked && remote.relay.configured && ScreenTime.managed(context)

        private fun pending(context: Context, remote: RemoteApprovals) =
            canWatch(context, remote) && FamilyPolicy(context).enabled &&
                ApkQueue(context).list().any { it["status"] == "pending" }

        // Never hold the installer/pairing worker during the long HTTP read. Recheck
        // the pairing, relay and pending requests before applying a late response.
        private fun watch(context: Context, remote: RemoteApprovals, tag: String? = null) {
            if (watching || !canWatch(context, remote)) return
            val link = remote.local()
            val server = remote.relay.server
            watching = true
            network.execute {
                val batch = runCatching {
                    remote.relay.waitForAnswers(link.channel, link.relayCredential, server, tag)
                }.getOrNull()
                MainActivity.worker.execute handleBatch@{
                    watching = false
                    if (!canWatch(context, remote)) return@handleBatch
                    if (remote.local().channel != link.channel || remote.relay.server != server) {
                        watch(context, remote)
                        return@handleBatch
                    }
                    var next = batch?.tag
                    if (batch != null && batch.messages.isNotEmpty()) {
                        if (pending(context, remote)) {
                            val before = ApkQueue(context).list()
                            runCatching { remote.applyAnswers(link, batch.messages) }.onFailure { next = null }
                            if (before != ApkQueue(context).list()) {
                                main.post { MainActivity.foreground?.requestsChanged() }
                            }
                        }
                        runCatching { remote.applyAccess(link, batch.messages) }.onFailure { next = null }
                        runCatching { remote.applyUpdates(link, batch.messages) }.onFailure { next = null }
                    }
                    // Legacy relays ignore Prefer. Avoid a tight loop on them or on errors.
                    val delay = when {
                        batch == null -> 10_000L
                        next == null -> if (pending(context, remote)) 3_000L else 15_000L
                        else -> 100L
                    }
                    main.postDelayed({
                        MainActivity.worker.execute {
                            if (canWatch(context, remote)) {
                                val same = remote.local().channel == link.channel && remote.relay.server == server
                                watch(context, remote, if (same) next else null)
                            }
                        }
                    }, delay)
                }
            }
        }

        fun refresh(context: Context, immediate: Boolean = false) {
            val remote = RemoteApprovals(context)
            watch(context, remote)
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
            val retry = runCatching {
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
