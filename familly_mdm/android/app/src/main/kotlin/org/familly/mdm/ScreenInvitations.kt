package org.familly.mdm

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper

internal data class ScreenInvitation(val id: String, val issued: Long) {
    companion object {
        const val SLOT = "5c000000000000000000000000000001"
        const val LIFETIME = 120_000L
    }

    fun valid(now: Long) = id.matches(Regex("[0-9a-f]{32}")) &&
        issued > now - LIFETIME && issued <= now + 5_000L
}

/** An invitation is never a projection grant. Only the local Android chooser can supply one. */
internal class ScreenInvitations(private val context: Context) {
    companion object {
        private const val ALERT = 7120
        private const val CHANNEL = "screen_invitations"
        private val lock = Any()
    }

    private val prefs = context.getSharedPreferences(CHANNEL, Context.MODE_PRIVATE)
    private val notifications = context.getSystemService(NotificationManager::class.java)

    private fun matches(link: FamilyLink, server: String) =
        prefs.getString("channel", null) == link.channel && prefs.getString("server", null) == server

    fun pending(link: FamilyLink, server: String): ScreenInvitation? = synchronized(lock) {
        if (!matches(link, server) || prefs.getBoolean("handled", false)) return null
        ScreenInvitation(prefs.getString("id", null).orEmpty(), prefs.getLong("issued", 0))
            .takeIf { it.valid(System.currentTimeMillis()) }
    }

    fun receive(link: FamilyLink, server: String, messages: List<String>) {
        val invite = messages.mapNotNull { runCatching { link.readScreenInvitation(it) }.getOrNull() }
            .maxByOrNull { it.issued } ?: return
        synchronized(lock) {
            if (matches(link, server) && invite.issued <= prefs.getLong("issued", 0)) return
            // Remember handled invitations until superseded, including across restarts.
            val sharing = ScreenShareService.active
            check(prefs.edit().putString("channel", link.channel).putString("server", server)
                .putString("id", invite.id).putLong("issued", invite.issued).putBoolean("handled", sharing).commit())
            if (sharing) return
            runCatching { notifyChild(invite) }
        }
        Handler(Looper.getMainLooper()).post { MainActivity.foreground?.requestsChanged() }
    }

    private fun notifyChild(invite: ScreenInvitation) {
        if (!notifications.areNotificationsEnabled()) return
        notifications.createNotificationChannel(NotificationChannel(
            CHANNEL, "Demandes de partage d’écran", NotificationManager.IMPORTANCE_HIGH))
        val intent = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open = PendingIntent.getActivity(context, ALERT, intent, PendingIntent.FLAG_IMMUTABLE)
        notifications.notify(ALERT, Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_family)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setContentTitle("Demande de partage d’écran")
            .setContentText("Ton parent souhaite voir ton écran. Ouvre Familly pour répondre.")
            .setTimeoutAfter((invite.issued + ScreenInvitation.LIFETIME - System.currentTimeMillis()).coerceAtLeast(1L))
            .setContentIntent(open).setAutoCancel(true).build())
    }

    fun consume(link: FamilyLink, server: String, id: String) = synchronized(lock) {
        check(pending(link, server)?.id == id) { "Cette demande de partage a expiré ou a été remplacée." }
        check(prefs.edit().putBoolean("handled", true).commit())
        notifications.cancel(ALERT)
    }

    fun clear() = synchronized(lock) {
        prefs.edit().clear().apply()
        notifications.cancel(ALERT)
    }
}
