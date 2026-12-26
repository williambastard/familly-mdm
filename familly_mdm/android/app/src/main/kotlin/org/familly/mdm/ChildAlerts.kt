package org.familly.mdm

import android.app.Activity
import android.app.AlertDialog
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.WindowManager
import java.util.concurrent.Executors

internal object ChildAlerts {
    private const val CHANNEL = "child_messages"
    private const val ID = 7110
    private val main = Handler(Looper.getMainLooper())
    private val retry = Any()
    val reader = Executors.newSingleThreadExecutor()

    fun enabled(context: Context): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java)
        return manager.areNotificationsEnabled() &&
            manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun clear(context: Context) {
        main.removeCallbacksAndMessages(retry)
        context.getSystemService(NotificationManager::class.java).cancel(ID)
    }

    // The encrypted inbox survives a dismissed notification, a disabled channel and a restart.
    fun resumePending(context: Context) {
        if (MainActivity.foreground != null) return
        reader.execute {
            val waiting = runCatching { ChildNotices(context).unreadMessages().isNotEmpty() }
            if (waiting.getOrDefault(false)) main.post { present(context) }
        }
    }

    // Persist first. Notification settings or a vendor refusing a dialog must not block synchronization.
    fun receive(source: Context, items: List<ChildNotice>) {
        val context = source.applicationContext
        val added = ChildNotices(context).receive(items)
        if (added.isEmpty()) return
        val latest = added.first()
        main.post {
            val current = MainActivity.foreground
            if (current != null) {
                current.requestsChanged()
                return@post
            }
            // A game's notification filter only affects the optional system alert.
            if (added.any { it.kind == "message" }) present(context)
            runCatching {
                if (!enabled(context)) return@runCatching
                val manager = context.getSystemService(NotificationManager::class.java)
                manager.createNotificationChannel(NotificationChannel(
                    CHANNEL, "Messages et réponses des parents", NotificationManager.IMPORTANCE_HIGH))
                val intent = Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                val public = Notification.Builder(context, CHANNEL)
                    .setSmallIcon(R.drawable.ic_child_notice).setContentTitle("Familly MDM")
                    .setContentText("Tu as une nouvelle notification.").build()
                val privateText = ScreenTime.interactive(context)
                val notification = Notification.Builder(context, CHANNEL)
                    .setSmallIcon(R.drawable.ic_child_notice)
                    .setCategory(Notification.CATEGORY_MESSAGE)
                    .setVisibility(Notification.VISIBILITY_PRIVATE).setPublicVersion(public)
                    .setContentIntent(PendingIntent.getActivity(context, ID, intent, PendingIntent.FLAG_IMMUTABLE))
                    .setAutoCancel(true)
                    .setTimeoutAfter((latest.issued + ChildNotice.DAY - System.currentTimeMillis()).coerceAtLeast(1L))
                    .setContentTitle(latest.title)
                    .setContentText(if (privateText) latest.text else "Ouvre Familly pour lire la suite.")
                    .apply { if (privateText) setStyle(Notification.BigTextStyle().bigText(latest.text)) }
                    .build()
                manager.notify(ID, notification)
            }
        }
    }

    // Recheck after the asynchronous inbox read. Never wake the device or interrupt a call.
    fun canPresent(context: Context): Boolean {
        if (MainActivity.foreground != null ||
            !ScreenTime.interactive(context) || ScreenTimeService.configuring ||
            ScreenTime.allowedDuringTimeout(context) != null) return false
        if (!ScreenTime.managed(context) && !Settings.canDrawOverlays(context)) return false
        if (context.getSystemService(AudioManager::class.java).mode != AudioManager.MODE_NORMAL) {
            val app = context.applicationContext
            main.removeCallbacksAndMessages(retry)
            main.postDelayed({ resumePending(app) }, retry, 5_000L)
            return false
        }
        return true
    }

    private fun present(context: Context) {
        runCatching {
            if (canPresent(context)) {
                context.startActivity(Intent(context, ChildMessageActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
            }
        }
    }
}

/** Separate, private task. Closing the message returns to the previous app. */
class ChildMessageActivity : Activity() {
    private var dialog: AlertDialog? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        display()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        display()
    }

    private fun display() {
        ChildAlerts.reader.execute {
            val messages = runCatching { ChildNotices(applicationContext).unreadMessages() }
                .getOrDefault(emptyList())
            runOnUiThread {
                if (isFinishing || isDestroyed) return@runOnUiThread
                if (messages.isEmpty() || !ChildAlerts.canPresent(this)) {
                    finish()
                    return@runOnUiThread
                }
                dialog?.dismiss()
                dialog = AlertDialog.Builder(this)
                    .setIcon(R.drawable.ic_child_fox)
                    .setTitle(if (messages.size == 1) "Message de ton parent" else "Messages de ton parent")
                    .setMessage(messages.joinToString("\n\n") { it.text })
                    .setPositiveButton("J’ai lu") { _, _ ->
                        val context = applicationContext
                        MainActivity.worker.execute {
                            runCatching {
                                val inbox = ChildNotices(context)
                                inbox.markRead(messages.map { it.id })
                                if (inbox.list().none { !it.read }) ChildAlerts.clear(context)
                            }
                        }
                        finish()
                    }
                    .setOnCancelListener { finish() }.create().also {
                        it.setCanceledOnTouchOutside(false)
                        it.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        it.show()
                    }
            }
        }
    }

    override fun onDestroy() {
        dialog?.dismiss()
        super.onDestroy()
    }
}
