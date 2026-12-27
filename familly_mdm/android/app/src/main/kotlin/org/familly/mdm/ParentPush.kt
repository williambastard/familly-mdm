package org.familly.mdm

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import java.util.UUID
import java.util.concurrent.TimeUnit

/** Redis backed relay polling for parent request alerts. */
internal class ParentPush(private val context: Context) {
    companion object {
        const val CHANNEL = "family_requests"
        private val lock = Any()
        private const val OFF = "Notifications désactivées."
        private const val UNPAIRED = "Associez un téléphone pour recevoir ses demandes."
        private const val RETRY = "Synchronisation en attente. Vérifiez le réseau et le relais."
        private const val REMOVAL = "Désinscription en attente. Synchronisez à nouveau avec le relais."
    }

    private val prefs = context.getSharedPreferences("parent_push", Context.MODE_PRIVATE)
    private val appName get() = context.applicationInfo.loadLabel(context.packageManager)
    private val notifications get() = context.getSystemService(NotificationManager::class.java)
    private val relay = FamilyRelay(context)
    private val subscribed get() = prefs.getStringSet("channels", emptySet<String>()).orEmpty()
    private val device get() = prefs.getString("device", null) ?: UUID.randomUUID().toString()
        .replace("-", "").also { check(prefs.edit().putString("device", it).commit()) }

    val enabled get() = prefs.getBoolean("enabled", false)
    val allowed get() = notifications.areNotificationsEnabled() &&
        notifications.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE

    private fun unavailable(): String? = when {
        !relay.configured -> "Configurez le relais pour recevoir les notifications."
        !allowed -> "Autorisez les notifications de $appName dans les réglages Android."
        else -> null
    }

    val status: String get() {
        if (enabled) unavailable()?.let { return it }
        return prefs.getString("status", null) ?: OFF
    }

    private fun report(message: String) {
        prefs.edit().putString("status", message).apply()
    }

    fun enable() {
        synchronized(lock) {
            notifications.createNotificationChannel(NotificationChannel(
                CHANNEL, "Demandes d’installation", NotificationManager.IMPORTANCE_HIGH
            ))
            check(prefs.edit().putBoolean("enabled", true).commit())
            PushRegistrationJob.schedule(context, true)
            sync()
        }
    }

    fun disable() {
        synchronized(lock) {
            check(prefs.edit().putBoolean("enabled", false)
                .putString("status", OFF).commit())
            PushRegistrationJob.schedule(context, false)
            sync()
        }
    }

    /** Do not forward installation identifiers or outstanding removals to another server. */
    fun disconnect() {
        synchronized(lock) {
            if (enabled || subscribed.isNotEmpty()) disable()
            prefs.edit().clear().commit()
        }
    }

    fun remove(channel: String, auth: String = channel) {
        synchronized(lock) {
            if (channel !in subscribed) return
            try {
                relay.push(channel, device, null, auth)
                prefs.edit().putStringSet("channels", subscribed - channel).apply()
                if (enabled && subscribed.isEmpty()) report(UNPAIRED)
            } catch (_: Exception) {
                report(REMOVAL)
            }
        }
    }

    /** A temporary error asks the refresh job to retry without failing message sync. */
    fun sync(only: String? = null): Boolean {
        synchronized(lock) {
            if (only != null && (!enabled || only !in subscribed)) return true
            if (!enabled && subscribed.isEmpty()) return true
            val channels: MutableSet<String> = if (enabled) RemoteApprovals(context).children()
                .mapNotNull { it["channel"] as? String }.toMutableSet() else mutableSetOf()
            for (removed in subscribed - channels) remove(removed)
            if ((subscribed - channels).isNotEmpty()) return false
            if (!enabled) {
                report(OFF)
                return true
            }
            val reason = unavailable() ?: UNPAIRED.takeIf { channels.isEmpty() }
            if (reason != null) {
                report(reason)
                return true
            }
            try {
                // Persist before sending so a lost reply can't prevent a future unsubscribe.
                if (only == null && channels != subscribed) check(prefs.edit().putStringSet("channels", channels).commit())
                var pending = false
                val approvals = RemoteApprovals(context)
                for (channel in channels) {
                    if (only != null && channel != only) continue
                    val auth = approvals.relayCredential(channel)
                    if (only == null) relay.push(channel, device, "poll", auth)
                    pending = relay.pollPush(channel, device, auth) || pending
                }
                if (pending && allowed) {
                    val open = Intent(context, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                        .putExtra("kind", "install_request")
                    val notification = Notification.Builder(context, CHANNEL)
                        .setSmallIcon(R.drawable.ic_request)
                        .setContentTitle("Demande d’installation")
                        .setContentText("Ouvrez $appName pour accepter ou refuser.")
                        .setContentIntent(PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
                        .setAutoCancel(true).build()
                    notifications.notify(7102, notification)
                }
                report("Alertes actives. En arrière-plan, Android détermine la fréquence des vérifications.")
            } catch (e: FamilyRelay.RelayError) {
                report(e.message ?: RETRY)
            } catch (_: Exception) {
                report(RETRY)
                return false
            }
            return true
        }
    }

}
