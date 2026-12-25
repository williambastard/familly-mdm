package org.familly.mdm

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import com.google.android.gms.tasks.Tasks
import com.google.firebase.installations.FirebaseInstallations
import com.google.firebase.messaging.FirebaseMessaging
import java.util.UUID
import java.util.concurrent.TimeUnit

/** The foreground worker and Firebase's refresh job can run at the same time. */
internal class ParentPush(private val context: Context) {
    companion object {
        const val CHANNEL = "family_requests"
        private val lock = Any()
        private const val OFF = "Notifications désactivées."
        private const val UNPAIRED = "Associez un téléphone pour recevoir ses demandes."
        private const val RETRY = "Inscription en attente. Vérifiez le réseau et les services Google Play."
        private const val REMOVAL = "Désinscription en attente. Synchronisez à nouveau avec le relais."
    }

    private val prefs = context.getSharedPreferences("parent_push", Context.MODE_PRIVATE)
    private val notifications get() = context.getSystemService(NotificationManager::class.java)
    private val relay = FamilyRelay(context)
    private val subscribed get() = prefs.getStringSet("channels", emptySet()).orEmpty()
    private val device get() = prefs.getString("device", null) ?: UUID.randomUUID().toString()
        .replace("-", "").also { check(prefs.edit().putString("device", it).commit()) }

    val enabled get() = prefs.getBoolean("enabled", false)
    val allowed get() = notifications.areNotificationsEnabled() &&
        notifications.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE

    private fun unavailable(): String? = when {
        !BuildConfig.FIREBASE_CONFIGURED -> "Cet APK ne contient pas la configuration Firebase."
        !relay.configured -> "Configurez le relais pour recevoir les notifications."
        !allowed -> "Autorisez les notifications de Familly MDM dans les réglages Android."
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
            sync()
        }
    }

    fun disable() {
        synchronized(lock) {
            val registered = prefs.getBoolean("registrationStarted", false)
            check(prefs.edit().putBoolean("enabled", false).remove("fid")
                .putString("status", OFF).commit())
            if (BuildConfig.FIREBASE_CONFIGURED && registered) {
                runCatching {
                    val messaging = FirebaseMessaging.getInstance()
                    messaging.isAutoInitEnabled = false
                    Tasks.await(messaging.unregister(), 7, TimeUnit.SECONDS)
                    prefs.edit().remove("registrationStarted").apply()
                }
            }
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

    fun remove(channel: String) {
        synchronized(lock) {
            if (channel !in subscribed) return
            try {
                relay.push(channel, device, null)
                prefs.edit().putStringSet("channels", subscribed - channel).apply()
                if (enabled && subscribed.isEmpty()) report(UNPAIRED)
            } catch (_: Exception) {
                report(REMOVAL)
            }
        }
    }

    // Consume FCM's current registration, never a value received via an Intent.
    private fun installation(): String {
        if (!prefs.getBoolean("registrationStarted", false)) {
            check(prefs.edit().putBoolean("registrationStarted", true).commit())
        }
        val messaging = FirebaseMessaging.getInstance()
        if (!messaging.isAutoInitEnabled) messaging.isAutoInitEnabled = true
        val fid = Tasks.await(FirebaseInstallations.getInstance().id, 7, TimeUnit.SECONDS)
        if (prefs.getString("fid", null) != fid) {
            Tasks.await(messaging.register(), 7, TimeUnit.SECONDS)
            prefs.edit().putString("fid", fid).apply()
        }
        return fid
    }

    /** A temporary error asks the refresh job to retry without failing message sync. */
    fun sync(): Boolean {
        synchronized(lock) {
            if (!enabled && subscribed.isEmpty()) return true
            val channels = if (enabled) RemoteApprovals(context).children()
                .mapNotNull { it["channel"] }.toSet() else emptySet()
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
                val fid = installation()
                // Persist before sending so a lost reply can't prevent a future unsubscribe.
                if (channels != subscribed) check(prefs.edit().putStringSet("channels", channels).commit())
                for (channel in channels) relay.push(channel, device, fid)
                report("Notifications activées pour les demandes d’installation.")
            } catch (e: FamilyRelay.RelayError) {
                report(e.message ?: RETRY)
            } catch (_: Exception) {
                report(RETRY)
                return false
            }
            return true
        }
    }

    fun refreshed(fid: String) {
        if (enabled && prefs.getString("fid", null) != fid) PushRegistrationJob.schedule(context)
    }
}
