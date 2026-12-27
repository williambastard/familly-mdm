package org.familly.mdm

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.util.concurrent.TimeUnit

private const val TAG = "FamillyUpdate"

class ManagedUpdateJob : JobService() {
    companion object {
        private const val JOB_ID = 7101
        private val interval = TimeUnit.HOURS.toMillis(1)

        fun configure(context: Context) {
            // Une indisponibilité du planificateur ne doit pas annuler la protection.
            try {
                val jobs = context.getSystemService(JobScheduler::class.java)
                val existing = jobs.getPendingJob(JOB_ID)
                // Debug builds can only refresh exercises on managed devices.
                if (BuildConfig.UPDATE_ORIGIN.isEmpty() || (BuildConfig.DEBUG && !FamilyPolicy(context).owner)) {
                    if (existing != null) jobs.cancel(JOB_ID)
                    return
                }
                // Ne pas repousser la prochaine vérification à chaque ouverture de l’app.
                if (existing?.intervalMillis == interval) return
                val job = JobInfo.Builder(JOB_ID, ComponentName(context, ManagedUpdateJob::class.java))
                    .setPeriodic(interval)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPersisted(true)
                    .build()
                if (jobs.schedule(job) != JobScheduler.RESULT_SUCCESS) {
                    Log.w(TAG, "Planification de la mise à jour refusée.")
                }
            } catch (e: RuntimeException) {
                Log.w(TAG, "Planification indisponible.", e)
            }
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var worker: Thread? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (BuildConfig.UPDATE_ORIGIN.isEmpty()) return false
        val task = Thread({
            val current = Thread.currentThread()
            try {
                if (!BuildConfig.PARENT_ONLY) ExerciseUpdates.checkForUpdates(applicationContext)
                if (!current.isInterrupted && !BuildConfig.DEBUG) {
                    val update = ManagedUpdate(applicationContext)
                    if (BuildConfig.PARENT_ONLY) update.checkForUpdate() else update.run()
                }
            } catch (e: Exception) {
                Log.w(TAG, "Mise à jour différée (${e.javaClass.simpleName}).")
            } finally {
                main.post {
                    if (worker === current) {
                        worker = null
                        jobFinished(params, false)
                    }
                }
            }
        }, TAG)
        worker = task
        task.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        worker?.interrupt()
        worker = null
        return true
    }
}

class ManagedUpdateResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val sessionId = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        if (sessionId < 0 || intent.dataString != "familly://update/$sessionId") return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            // Aucune demande d’installation interactive sur un appareil confié à l’enfant.
            runCatching { context.packageManager.packageInstaller.abandonSession(sessionId) }
        }
        if (status != PackageInstaller.STATUS_SUCCESS) {
            Log.w(TAG, "Mise à jour refusée par Android (code $status).")
        }
    }
}
