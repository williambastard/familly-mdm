package org.familly.mdm

import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import java.io.File
import java.io.IOException
import java.util.concurrent.Future

/** A parent's activation is a one-time request for the official store. A later
 * uninstall, reboot or change of the update policy must not recreate it. */
internal class AptoideStore(private val context: Context) {
    companion object {
        private const val JOB = 7123
        const val REQUEST = "aptoideInstall"
        private const val SESSION = "aptoideSession"
        private const val FAILURE = "aptoideError"
        private const val RETRIES = "aptoideRetries"

        fun recordChoice(edit: SharedPreferences.Editor, rule: AutomaticUpdates) {
            edit.remove(SESSION).remove(FAILURE).remove(RETRIES)
            if (rule.aptoide) edit.putLong(REQUEST, rule.version) else edit.remove(REQUEST)
        }
    }

    private val prefs = context.getSharedPreferences("policy", Context.MODE_PRIVATE)
    private val policy = FamilyPolicy(context)
    private val pending get() = prefs.getLong(REQUEST, 0)
    private fun authorized(request: Long) = request > 0 && pending == request &&
        !BuildConfig.PARENT_ONLY && policy.enabled && policy.automaticUpdates.aptoide &&
        ScreenTime.managed(context) && !ManagedPlay.enabled(context)

    fun status(): String = when {
        pending > 0 && !policy.enabled -> "unprotected"
        pending > 0 -> "pending"
        runCatching { ArchiveInstaller(context).installed(Aptoide.STORE)?.signer }.getOrNull() == Aptoide.STORE_SIGNER ->
            "installed"
        prefs.getBoolean(FAILURE, false) -> "failed"
        else -> "missing"
    }

    fun requestAgain() = synchronized(FamilyPolicy::class.java) {
        val rule = policy.automaticUpdates
        check(policy.enabled && rule.aptoide && pending == 0L && ScreenTime.managed(context) &&
            !ManagedPlay.enabled(context)) { "Vérifiez le contrôle des installations et le réglage Aptoide." }
        val edit = prefs.edit()
        recordChoice(edit, rule)
        check(edit.commit())
        schedule()
    }

    fun schedule() {
        val scheduler = context.getSystemService(JobScheduler::class.java)
        val request = pending
        val job = scheduler.getPendingJob(JOB)
        if (!authorized(request)) {
            if (job != null) scheduler.cancel(JOB)
            return
        }
        if (job?.extras?.getLong(REQUEST) == request) return
        val info = JobInfo.Builder(JOB, ComponentName(context, AptoideStoreJob::class.java))
            .setExtras(PersistableBundle().apply { putLong(REQUEST, request) })
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setBackoffCriteria(30_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
            .setPersisted(true)
            .build()
        if (runCatching { scheduler.schedule(info) }.getOrNull() != JobScheduler.RESULT_SUCCESS)
            finish(request, false)
    }

    private fun finish(request: Long, success: Boolean) = synchronized(FamilyPolicy::class.java) {
        if (request <= 0 || pending != request) return@synchronized
        prefs.edit().remove(REQUEST).remove(SESSION).remove(RETRIES).putBoolean(FAILURE, !success).commit()
        Handler(Looper.getMainLooper()).post { MainActivity.foreground?.requestsChanged() }
    }

    fun receive(intent: Intent) {
        val request = intent.data?.lastPathSegment?.toLongOrNull() ?: return
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        if (id < 0 || pending != request || prefs.getInt(SESSION, -1) != id) return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION)
            runCatching { context.packageManager.packageInstaller.abandonSession(id) }
        finish(request, status == PackageInstaller.STATUS_SUCCESS)
    }

    fun install(request: Long): Boolean {
        if (!authorized(request)) return false
        val directory = File(context.cacheDir, "aptoide-store")
        val apk = File(directory, "base.apk")
        try {
            val installer = ArchiveInstaller(context)
            val installed = installer.installed(Aptoide.STORE)
            if (installed != null) {
                finish(request, installed.signer == Aptoide.STORE_SIGNER)
                return false
            }
            val sessions = context.packageManager.packageInstaller
            val previous = prefs.getInt(SESSION, -1)
            if (previous >= 0) {
                val session = sessions.getSessionInfo(previous)
                if (session?.isCommitted == true) return true
                if (session != null) sessions.abandonSession(previous)
            }
            if (ScreenTimeService.configuring) return true
            check(directory.isDirectory || directory.mkdirs())
            val release = Aptoide.downloadStore(context, apk) { authorized(request) }
            val callback = Intent(context, AptoideStoreResult::class.java)
                .setData(Uri.parse("familly://aptoide/$request"))
            val flags = PendingIntent.FLAG_ONE_SHOT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val result = PendingIntent.getBroadcast(context, 0, callback, flags)
            installer.install(release, result.intentSender, onSession = { id ->
                synchronized(FamilyPolicy::class.java) {
                    check(authorized(request) && prefs.edit().putInt(SESSION, id).commit())
                }
            }, stillAllowed = { authorized(request) && !ScreenTimeService.configuring })
            // Keep a fallback until the private Android result receiver confirms the session.
            return true
        } catch (e: Exception) {
            if (!authorized(request)) return false
            if (Thread.currentThread().isInterrupted || ScreenTimeService.configuring) return true
            val retries = prefs.getInt(RETRIES, 0)
            if (e is IOException && retries < 3) {
                prefs.edit().putInt(RETRIES, retries + 1).apply()
                return true
            }
            finish(request, false)
            return false
        } finally {
            apk.delete()
        }
    }
}

class AptoideStoreJob : JobService() {
    private var running: Future<*>? = null

    override fun onStartJob(params: JobParameters): Boolean {
        running = Aptoide.network.submit {
            val retry = AptoideStore(applicationContext).install(params.extras.getLong(AptoideStore.REQUEST))
            if (!Thread.currentThread().isInterrupted) jobFinished(params, retry)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running?.cancel(true)
        return true
    }
}

class AptoideStoreResult : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        AptoideStore(context.applicationContext).receive(intent)
    }
}
