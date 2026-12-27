package org.familly.mdm

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/** Serializes deletion receipts with uninstall and pairing revocation. */
internal object ArchiveSync {
    private val callbacks = Executors.newSingleThreadExecutor()
    private val grants = Any()
    private val main = Handler(Looper.getMainLooper())
    private fun prefs(context: Context) = context.getSharedPreferences("apk_archives", Context.MODE_PRIVATE)
    internal fun refresh() = main.post { MainActivity.foreground?.requestsChanged() }

    fun clear(context: Context) = synchronized(grants) {
        check(prefs(context).edit().clear().commit())
        ArchiveReceipts(context).queueAll(System.currentTimeMillis())
        ArchiveRemovalJob.schedule(context, immediate = true)
    }

    fun track(context: Context, name: String, endpoint: ArchiveEndpoint, authorized: () -> String) =
        synchronized(grants) {
            check(!prefs(context).contains("removed:$name") && PlayRequests(context).allowsSync(name))
            val receipts = ArchiveReceipts(context)
            check(!receipts.hasPending(endpoint.slot))
            receipts.remember(name, SYNC_ID, endpoint, authorized)
        }

    // ArchiveReceipts includes the slot and package hash in the file name.
    // Use a reserved receipt ID so group rotation retires only catalog uploads.
    private const val SYNC_ID = "00000000-0000-4000-8000-000000000001"

    fun changeGroup(context: Context, group: String) = synchronized(grants) {
        val state = prefs(context)
        val previous = state.getString("catalog", null)
        if (previous == group) return@synchronized
        // Adding a sibling does not invalidate existing catalog keys.
        if (previous != null && group.split(':').containsAll(previous.split(':'))) {
            check(state.edit().putString("catalog", group).commit())
            return@synchronized
        }
        val receipts = ArchiveReceipts(context)
        receipts.retire(SYNC_ID, System.currentTimeMillis())
        check(state.edit().putString("catalog", group).commit())
        ArchiveRemovalJob.schedule(context, immediate = true)
    }

    private fun remember(context: Context, link: FamilyLink, grant: JSONObject, relay: FamilyRelay) {
        val server = relay.server
        val key = grant.getString("archiveKey").chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        val credential = Mac.getInstance("HmacSHA256").run {
            init(SecretKeySpec(key, "HmacSHA256"))
            doFinal("familly/apks/v1/authentication".toByteArray())
        }
        val endpoint = ArchiveEndpoint(server, link.channel, credential, grant.getLong("issued"))
        ArchiveReceipts(context).remember(grant.getString("packageName"), grant.getString("id"), endpoint) {
            relay.authorization(server, link.relayCredential)
        }
    }

    fun recover(context: Context) {
        ArchiveRemovalJob.schedule(context, immediate = true)
        val p = prefs(context)
        for ((key, through) in p.all) {
            if (key.startsWith("removed:") && through is Long)
                removed(context, key.removePrefix("removed:"), through) {}
        }
        // Abandon old file-install sessions only. Familly updates have separate state.
        val sessions = context.getSharedPreferences("sessions", Context.MODE_PRIVATE)
        val obsolete = sessions.all.values + p.all.filterKeys { it.startsWith("session:") }.values
        for (id in obsolete.filterIsInstance<Int>()) {
            runCatching { context.packageManager.packageInstaller.abandonSession(id) }
        }
        sessions.edit().clear().apply()
        p.edit().apply { p.all.keys.filter { it.startsWith("session:") }.forEach { remove(it) } }.apply()
        File(context.noBackupFilesDir, "requests").listFiles().orEmpty().filter {
            it.extension == "apk" && FamilyLink.managedRequestId.matches(it.nameWithoutExtension)
        }.forEach { it.delete() }
        context.cacheDir.listFiles().orEmpty().filter {
            it.name.startsWith("restore-") && FamilyLink.managedRequestId.matches(it.name.removePrefix("restore-"))
        }.forEach { it.deleteRecursively() }
    }

    fun removed(context: Context, name: String, retry: Long? = null, done: () -> Unit) {
        val now = retry ?: System.currentTimeMillis()
        callbacks.execute {
            try {
                if (!PlayStore.validPackage(name) || name in GoogleSupervision.packages || name == PlayStore.STORE)
                    return@execute
                val changed = synchronized(grants) {
                    if (retry != null && prefs(context).getLong("removed:$name", -1L) != retry) return@execute
                    removeLocal(context, name, now)
                }
                if (changed) {
                    ArchiveRemovalJob.schedule(context, immediate = true)
                    FamilyPolicy(context).closeApprovedPlay(onlyPackage = name)
                    refresh()
                }
                AppSync.refresh(context)
            } catch (_: Exception) {
                android.util.Log.w("FamillyMDM", "Retrait de la sauvegarde à reprendre.")
            } finally {
                done()
            }
        }
    }

    private fun removeLocal(context: Context, name: String, now: Long): Boolean {
        val p = prefs(context)
        val queue = PlayRequests(context)
        val through = p.getLong("removed:$name", now)
        val ids = queue.list().filter { it["packageName"] == name && it["delivery"] == null &&
            it["createdAt"] as Long <= through && it["status"] in setOf("approved", "pending", "installed")
        }.mapTo(mutableSetOf()) { it["id"] as String }
        val receipts = ArchiveReceipts(context)
        val active = p.getString("app:$name", null)
        if (ids.isEmpty() && active == null && !receipts.contains(name) && !p.contains("removed:$name")) {
            // A group approval may still be in transit to this managed Android.
            if (ScreenTime.managed(context)) queue.withdraw(name, through)
            return false
        }
        check(p.edit().putLong("removed:$name", through).commit())
        queue.withdraw(name, through)
        // Upgrade existing grants before discarding their encrypted answers.
        val remote = RemoteApprovals(context)
        if (remote.linked && remote.relay.configured) {
            val link = remote.local()
            for ((key, token) in p.all) {
                if (!key.startsWith("token:") || token !is String) continue
                val grant = runCatching { link.storedArchiveGrant(token) }.getOrNull() ?: continue
                if (grant.getString("packageName") != name) continue
                val id = grant.getString("id")
                ids.add(id)
                if (p.getString("server:$id", null) == remote.relay.server)
                    remember(context, link, grant, remote.relay)
            }
        }
        if (active != null) ids.add(active)
        ids.addAll(receipts.queue(name, through))
        forget(context, name, ids)
        check(p.edit().remove("removed:$name").commit())
        return true
    }

    private fun forget(context: Context, name: String, ids: Set<String>) {
        val p = prefs(context)
        val edit = p.edit()
        if (p.getString("app:$name", null) in ids) edit.remove("app:$name")
        p.all.keys.filter { it.substringAfter(':') in ids }.forEach { edit.remove(it) }
        check(edit.commit())
    }
}

/** Fully removed excludes updates, suspension and hiding. A manifest receiver
 * also receives the system event while the monitoring service is stopped. */
class ApplicationRemovedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_PACKAGE_FULLY_REMOVED || intent.data?.scheme != "package" ||
            intent.getBooleanExtra(Intent.EXTRA_REPLACING, false) ||
            Build.VERSION.SDK_INT >= 35 && intent.getBooleanExtra(Intent.EXTRA_ARCHIVAL, false)) return
        val name = intent.data?.schemeSpecificPart ?: return
        val pending = goAsync()
        ArchiveSync.removed(context.applicationContext, name, done = pending::finish)
    }
}
