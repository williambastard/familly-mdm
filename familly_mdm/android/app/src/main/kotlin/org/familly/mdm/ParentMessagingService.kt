package org.familly.mdm

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context

/** Android runs this at its permitted maintenance interval. It does not wake the phone instantly. */
class PushRegistrationJob : JobService() {
    companion object {
        private const val ID = 7102
        fun schedule(context: Context, enabled: Boolean) {
            val jobs = context.getSystemService(JobScheduler::class.java)
            if (!enabled) {
                jobs.cancel(ID)
                return
            }
            val job = JobInfo.Builder(ID, ComponentName(context, PushRegistrationJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(15 * 60 * 1000L)
                .build()
            runCatching { jobs.schedule(job) }
        }
    }

    private var worker: Thread? = null

    override fun onStartJob(params: JobParameters): Boolean {
        worker = Thread {
            val current = Thread.currentThread()
            val done = runCatching { ParentPush(applicationContext).sync() }.getOrDefault(false)
            mainExecutor.execute {
                if (worker === current) {
                    worker = null
                    jobFinished(params, !done)
                }
            }
        }.also { it.start() }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        worker?.interrupt()
        worker = null
        return true
    }
}
