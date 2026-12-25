package org.familly.mdm

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class ParentMessagingService : FirebaseMessagingService() {
    override fun onRegistered(installationId: String) {
        ParentPush(applicationContext).refreshed(installationId)
    }

    // FCM already displays notification + data messages in the background.
    override fun onMessageReceived(message: RemoteMessage) {
        if (message.data["kind"] != "install_request") return
        val push = ParentPush(applicationContext)
        if (!push.enabled || !push.allowed) return
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra("kind", "install_request")
        val notification = Notification.Builder(this, ParentPush.CHANNEL)
            .setSmallIcon(R.drawable.ic_request)
            .setContentTitle("Demande d’installation")
            .setContentText("Ouvrez Familly MDM pour accepter ou refuser.")
            .setContentIntent(PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE))
            .setAutoCancel(true)
            .build()
        try {
            getSystemService(NotificationManager::class.java).notify(7102, notification)
        } catch (_: SecurityException) {
            // Permission was revoked. The request remains available in the inbox.
        }
    }
}

/** Re-register a renewed Firebase ID even if the parent app is locked.
 * This job cannot read or approve requests. */
class PushRegistrationJob : JobService() {
    companion object {
        private const val ID = 7102
        fun schedule(context: Context) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            val job = JobInfo.Builder(ID, ComponentName(context, PushRegistrationJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .build()
            // The next foreground sync retries if Android refuses the job.
            if (jobs.getPendingJob(ID) == null) runCatching { jobs.schedule(job) }
        }
    }

    private var worker: Thread? = null

    override fun onStartJob(params: JobParameters): Boolean {
        worker = Thread({
            val current = Thread.currentThread()
            val done = runCatching { ParentPush(applicationContext).sync() }.getOrDefault(false)
            mainExecutor.execute {
                if (worker === current) {
                    worker = null
                    jobFinished(params, !done)
                }
            }
        }, "FamillyPush").also { it.start() }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        worker?.interrupt()
        worker = null
        return true
    }
}
