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
import android.view.WindowManager
import java.util.concurrent.Executors

internal object ChildAlerts {
    private const val CHANNEL = "child_messages"
    private const val ID = 7110
    val reader = Executors.newSingleThreadExecutor()

    fun enabled(context: Context): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java)
        return manager.areNotificationsEnabled() &&
            manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    fun clear(context: Context) = context.getSystemService(NotificationManager::class.java).cancel(ID)

    fun onUnlock(context: Context) {
        if (context.getSystemService(NotificationManager::class.java).activeNotifications.none { it.id == ID }) return
        reader.execute {
            val waiting = runCatching { ChildNotices(context).unreadSnapshot().any { it.kind == "message" } }
            if (waiting.getOrDefault(false)) Handler(Looper.getMainLooper()).post { runCatching { present(context) } }
        }
    }

    // Persist first. Notification settings or a vendor refusing a dialog must not block synchronization.
    fun receive(context: Context, items: List<ChildNotice>) {
        val added = ChildNotices(context).receive(items)
        if (added.isEmpty()) return
        val latest = added.first()
        Handler(Looper.getMainLooper()).post {
            val current = MainActivity.foreground
            if (current != null) {
                current.requestsChanged()
                return@post
            }
            runCatching {
                if (!enabled(context)) return@runCatching
                val manager = context.getSystemService(NotificationManager::class.java)
                manager.createNotificationChannel(NotificationChannel(
                    CHANNEL, "Messages et réponses des parents", NotificationManager.IMPORTANCE_HIGH))
                val intent = Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                val public = Notification.Builder(context, CHANNEL)
                    .setSmallIcon(R.drawable.ic_family).setContentTitle("Familly MDM")
                    .setContentText("Tu as une nouvelle notification.").build()
                val privateText = ScreenTime.interactive(context)
                val notification = Notification.Builder(context, CHANNEL)
                    .setSmallIcon(R.drawable.ic_family)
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
                if (added.any { it.kind == "message" }) present(context)
            }
        }
    }

    // Only the device owner may open a dialog outside Familly. Never wake or unlock the device.
    private fun present(context: Context) {
        if (MainActivity.foreground != null || !ScreenTime.managed(context) ||
            !ScreenTime.interactive(context) || ScreenTimeService.configuring ||
            ScreenTime.allowedDuringTimeout(context) != null ||
            context.getSystemService(AudioManager::class.java).mode != AudioManager.MODE_NORMAL ||
            !enabled(context)) return
        val manager = context.getSystemService(NotificationManager::class.java)
        if ((manager.getNotificationChannel(CHANNEL)?.importance ?: 0) < NotificationManager.IMPORTANCE_HIGH ||
            manager.currentInterruptionFilter != NotificationManager.INTERRUPTION_FILTER_ALL) return
        context.startActivity(Intent(context, ChildMessageActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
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
            val messages = runCatching { ChildNotices(applicationContext).unreadSnapshot() }
                .getOrDefault(emptyList())
            runOnUiThread {
                if (isFinishing || isDestroyed) return@runOnUiThread
                if (messages.none { it.kind == "message" } || !ScreenTime.interactive(this) ||
                    ScreenTime.allowedDuringTimeout(this) != null || ScreenTimeService.configuring) {
                    finish()
                    return@runOnUiThread
                }
                dialog?.dismiss()
                dialog = AlertDialog.Builder(this)
                    .setIcon(R.drawable.ic_family)
                    .setTitle(if (messages.size == 1) "Message de ton parent" else "Notifications Familly")
                    .setMessage(messages.joinToString("\n\n") {
                        if (messages.size == 1) it.text else "${it.title}\n${it.text}"
                    })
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
