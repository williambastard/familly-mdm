package org.familly.mdm

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/** A grant is the encrypted answer for one particular device and approval.
 * Never persist its archive key in plaintext or return it through Flutter state. */
internal object ArchiveSync {
    private val worker = Executors.newSingleThreadScheduledExecutor()
    // Completing a broadcast must never wait for a long upload or download.
    private val callbacks = Executors.newSingleThreadExecutor()
    private val grants = Any()
    private val main = Handler(Looper.getMainLooper())
    private var timer: ScheduledFuture<*>? = null
    private val work = ArchiveWork()
    private const val INTERVAL = 15 * 60_000L
    private fun prefs(context: Context) = context.getSharedPreferences("apk_archives", Context.MODE_PRIVATE)
    internal fun refresh() = main.post { MainActivity.foreground?.requestsChanged() }

    fun clear(context: Context) = synchronized(grants) {
        check(prefs(context).edit().clear().commit())
        ArchiveReceipts(context).clearActive()
    }

    private fun client(server: String, link: FamilyLink, grant: JSONObject, relay: FamilyRelay): ApkArchiveClient {
        val key = grant.getString("archiveKey").chunked(2).map { it.toInt(16).toByte() }.toByteArray()
        return ApkArchiveClient(server, link, key, relay, grant.getLong("issued"))
    }

    private fun remember(context: Context, link: FamilyLink, grant: JSONObject, relay: FamilyRelay) {
        val server = relay.server
        val endpoint = client(server, link, grant, relay).endpoint
        ArchiveReceipts(context).remember(grant.getString("packageName"), grant.getString("id"), endpoint) {
            relay.authorization(server, link.relayCredential)
        }
    }

    private fun current(context: Context, name: String, id: String): Map<String, Any>? =
        ApkQueue(context).list().firstOrNull { it["packageName"] == name && it["automaticUpdate"] != "true" }?.takeIf {
            it["id"] == id && it["delivery"] == null && it["withdrawn"] != "true" &&
                it["status"] in setOf("approved", "installed", "installing")
        }

    fun receive(context: Context, link: FamilyLink, answers: List<String>) = synchronized(grants) {
        if (!ScreenTime.managed(context) || !FamilyPolicy(context).enabled) return@synchronized
        val relay = FamilyRelay(context)
        if (!relay.configured) return@synchronized
        val p = prefs(context)
        for (answer in answers) {
            val grant = runCatching { link.archiveGrant(answer) }.getOrNull() ?: continue
            val id = grant.getString("id")
            val name = grant.getString("packageName")
            if (p.contains("removed:$name")) continue
            if (p.contains("token:$id")) continue
            if (grant.optString("groupStore") == "apk") {
                val size = grant.optLong("size")
                val version = grant.optString("version")
                if (size !in 1..209715200L || version.length !in 1..80) continue
                val consumed = context.getSharedPreferences("group_approvals", Context.MODE_PRIVATE)
                if (consumed.contains(id) && current(context, name, id) == null) continue
                val origin = if (grant.opt("apkOrigin") == "aptoide")
                    mapOf("apkOrigin" to "aptoide") else emptyMap()
                ApkQueue(context).acceptArchive(origin + mapOf(
                    "id" to id, "packageName" to name, "label" to name, "archiveGroup" to "true",
                    "sha256" to grant.getString("sha256"), "createdAt" to grant.getLong("issued"),
                    "signerSha256" to grant.getString("archiveSigner"), "version" to version, "size" to size,
                ))
                check(consumed.edit().putLong(id, grant.getLong("issued")).commit())
            }
            val row = current(context, name, id) ?: continue
            if (row["sha256"] != grant.optString("sha256") ||
                row["signerSha256"] != grant.optString("archiveSigner") ||
                (row["source"] == "play") != grant.optString("archiveSigner").isEmpty()) continue
            // Revalidate the exact approval and origin again before every transfer.
            remember(context, link, grant, relay)
            check(p.edit().putString("token:$id", answer).putString("server:$id", relay.server)
                .putString("app:$name", id).putLong("since:$id", System.currentTimeMillis()).commit())
            changed(context, name)
        }
    }

    @Synchronized
    fun start(context: Context) {
        if (timer != null) return
        val app = context.applicationContext
        // Only this worker creates restore directories. Clear interrupted downloads
        // before any further work, including those from previous releases.
        worker.execute {
            app.cacheDir.listFiles().orEmpty().filter {
                it.name.startsWith("restore-") && FamilyLink.managedRequestId.matches(it.name.removePrefix("restore-"))
            }.forEach { it.deleteRecursively() }
        }
        refreshAll(app)
        timer = worker.scheduleWithFixedDelay({
            runCatching {
                val p = prefs(app)
                val now = System.currentTimeMillis()
                for (key in p.all.keys.filter { it.startsWith("app:") }) {
                    val id = p.getString(key, null) ?: continue
                    if (now >= p.getLong("next:$id", 0L)) enqueue(app, key.removePrefix("app:"), id)
                }
            }
        }, 15, 15, TimeUnit.SECONDS)
    }

    @Synchronized
    fun stop() {
        timer?.cancel(false)
        timer = null
    }

    // The mailbox may be unchanged when a new archive arrives. Check the
    // archives themselves when the child synchronizes or the service restarts.
    fun refreshAll(context: Context) {
        val app = context.applicationContext
        val p = prefs(app)
        ArchiveRemovalJob.schedule(app, immediate = true)
        for ((key, through) in p.all) {
            if (key.startsWith("removed:") && through is Long)
                removed(app, key.removePrefix("removed:"), through) {}
        }
        for (key in p.all.keys.filter { it.startsWith("app:") }) {
            val id = p.getString(key, null) ?: continue
            enqueue(app, key.removePrefix("app:"), id)
        }
    }

    fun changed(context: Context, name: String) {
        val id = prefs(context).getString("app:$name", null) ?: return
        enqueue(context.applicationContext, name, id, changed = true)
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
            } catch (_: Exception) {
                android.util.Log.w("FamillyMDM", "Retrait de la sauvegarde à reprendre.")
            } finally {
                done()
            }
        }
    }

    private fun removeLocal(context: Context, name: String, now: Long): Boolean {
        val p = prefs(context)
        val queue = ApkQueue(context)
        val through = p.getLong("removed:$name", now)
        val ids = queue.list().filter { it["packageName"] == name && it["delivery"] == null &&
            it["createdAt"] as Long <= through && it["status"] in setOf("approved", "pending", "installed", "installing")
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
                val grant = runCatching { link.archiveGrant(token, stored = true) }.getOrNull() ?: continue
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
        val sessions = ids.map { p.getInt("session:$it", -1) }.filter { it >= 0 }
        val edit = p.edit()
        if (p.getString("app:$name", null) in ids) edit.remove("app:$name")
        p.all.keys.filter { it.substringAfter(':') in ids }.forEach { edit.remove(it) }
        check(edit.commit())
        sessions.forEach { runCatching { context.packageManager.packageInstaller.abandonSession(it) } }
        ApprovedInstaller(context).cancelWithdrawn(ids)
        ids.filter(FamilyLink.managedRequestId::matches).forEach {
            File(context.cacheDir, "restore-$it").deleteRecursively()
        }
    }

    private fun revoked(context: Context, name: String, id: String) {
        synchronized(grants) {
            if (!prefs(context).contains("token:$id")) return
            ApkQueue(context).withdrawGrant(id)
            ArchiveReceipts(context).forget(name, id)
            forget(context, name, setOf(id))
        }
        FamilyPolicy(context).closeApprovedPlay(name, id)
        refresh()
    }

    fun manual(context: Context, id: String, auth: AdminAuth) {
        val row = checkNotNull(ApkQueue(context).list().firstOrNull { it["id"] == id })
        val name = row["packageName"] as String
        check(row["source"] != "play") { "Utilise la fiche Google Play pour cette application." }
        check(current(context, name, id) != null && id == prefs(context).getString("app:$name", null) &&
            !prefs(context).contains("removed:$name") && ScreenTime.managed(context) && ScreenTime.allowedDuringTimeout(context) == null &&
            FamilyPolicy(context).guarded) { "Cette installation n’est pas disponible." }
        val installed = ArchiveInstaller(context).installed(name)
        check(prefs(context).getLong("version:$id", 0L) > (installed?.version ?: 0L)) {
            "Aucune version plus récente n’est disponible."
        }
        check(installed == null || auth.unlocked || FamilyPolicy(context).automaticUpdates.allowed) {
            "Demande à ton parent d’autoriser les mises à jour."
        }
        enqueue(context.applicationContext, name, id, auth)
    }

    fun status(context: Context, id: String): Pair<Long, String>? {
        val p = prefs(context)
        if (!p.contains("token:$id")) return null
        return p.getLong("version:$id", 0) to p.getString("message:$id", "Sauvegarde en attente.").orEmpty()
    }

    private fun message(context: Context, id: String, text: String) {
        val p = prefs(context)
        if (p.getString("message:$id", null) == text || !p.contains("token:$id")) return
        p.edit().putString("message:$id", text).apply()
        refresh()
    }

    private fun enqueue(context: Context, name: String, id: String, auth: AdminAuth? = null, changed: Boolean = false) {
        if (!work.begin(id, changed)) {
            check(auth == null) { "Une synchronisation est déjà en cours." }
            return
        }
        worker.execute {
            val p = prefs(context)
            try {
                if (!p.contains("token:$id")) return@execute
                p.edit().putLong("next:$id", System.currentTimeMillis() + INTERVAL).apply()
                synchronize(context, name, id, auth)
            } catch (_: ArchiveRevoked) {
                revoked(context, name, id)
            } catch (error: Exception) {
                if (p.contains("token:$id")) {
                    message(context, id, when (error) {
                        is ArchiveIssue -> error.explanation
                        is java.io.IOException -> "Transfert interrompu. Vérifie la connexion au relais. Nouvelle tentative prévue."
                        else -> "Android n’a pas pu vérifier cette application. Nouvelle tentative prévue."
                    })
                    p.edit().putLong("next:$id", System.currentTimeMillis() + 120_000L).apply()
                }
            } finally {
                if (work.finish(id) && p.getString("app:$name", null) == id)
                    enqueue(context, name, id)
            }
        }
    }

    private fun synchronize(context: Context, name: String, id: String, auth: AdminAuth?) {
        val manual = auth != null
        val p = prefs(context)
        val remote = RemoteApprovals(context)
        val policy = FamilyPolicy(context)
        if (p.contains("removed:$name")) return
        if (!remote.linked || !remote.relay.configured || !policy.enabled) return
        val link = remote.local()
        val server = remote.relay.server
        val token = p.getString("token:$id", null) ?: return
        val grant = link.archiveGrant(token, stored = true)
        if (grant.getString("packageName") != name || grant.getString("id") != id ||
            p.getString("server:$id", null) != server) return
        val client = client(server, link, grant, remote.relay)
        val receipts = ArchiveReceipts(context)
        synchronized(grants) {
            if (p.getString("token:$id", null) != token || p.contains("removed:$name")) return
            receipts.remember(name, id, client.endpoint) { remote.relay.authorization(server, link.relayCredential) }
        }
        val row = current(context, name, id)
        if (row == null) {
            // A freshly imported APK may still become a same-signer automatic update.
            if (ApkQueue(context).list().firstOrNull { it["packageName"] == name }?.get("status") == "pending") return
            synchronized(grants) { forget(context, name, setOf(id)) }
            return
        }
        val playReceiver = receivesPlayArchive(grant)
        val groupStore = if (playReceiver) "play" else grant.optString("groupStore")
        fun allowed() = !p.contains("removed:$name") && p.getString("app:$name", null) == id && p.getString("server:$id", null) == server &&
            remote.linked && remote.local().channel == link.channel && remote.relay.configured &&
            remote.relay.server == server && policy.enabled && current(context, name, id) != null
        if (!allowed()) return
        if (receipts.hasPending(client.endpoint.slot)) {
            ArchiveRemovalJob.schedule(context)
            p.edit().putLong("next:$id", System.currentTimeMillis() + 30_000).apply()
            message(context, id, "Suppression de l’ancienne sauvegarde en attente sur le relais.")
            return
        }
        val installer = ArchiveInstaller(context)
        val local = try {
            installer.installed(name)
        } catch (_: Exception) {
            throw ArchiveIssue("Android empêche l’accès à cette application. Vérifie qu’elle est activée et autorisée.")
        }
        val known = p.getLong("version:$id", 0L)
        val signer = p.getString("signer:$id", null) ?: grant.optString("archiveSigner")
        if (local != null) {
            if (signer.isNotEmpty() && local.signer != signer)
                throw ArchiveIssue("La signature installée diffère de celle de l’application autorisée.")
            p.edit().putBoolean("seen:$id", true).apply()
        }
        // Each Aptoide approval authorizes one standalone APK. A later update
        // or a different build signed by the same publisher needs its own grant.
        val approvedDigest = if (row["apkOrigin"] == "aptoide") grant.getString("sha256") else null
        val latest = client.latest()
        if (!allowed()) return
        if (latest != null && approvedDigest != null && latest.singleApkDigest != approvedDigest)
            throw ArchiveIssue("La sauvegarde diffère du fichier Aptoide approuvé.")
        if (latest != null) {
            if (latest.name != name || latest.version < known ||
                signer.isNotEmpty() && latest.signer != signer || local != null && local.signer != latest.signer)
                throw ArchiveIssue("Version ou signature de la sauvegarde incompatible avec cette application.")
            p.edit().putLong("version:$id", latest.version).putString("signer:$id", latest.signer).apply()
        }
        val now = System.currentTimeMillis()
        if (approvedDigest != null && latest != null && local != null && local.version > latest.version) {
            message(context, id, "Une version plus récente est déjà installée.")
            return
        }
        if (local != null && local.version > (latest?.version ?: 0L) &&
            canSupplyArchive(groupStore, latest != null, local.installedAt, grant.getLong("issued"))) {
            // A Play approval never authorizes an arbitrary APK with the same package name.
            if (row["source"] == "play") {
                if (!StoreUpdateWindow(context).installedFromPlay(name) &&
                    !(local.signer == signer && known > 0 && installedByFamilly(context, name)))
                    throw ArchiveIssue("La provenance Google Play de cette installation n’a pas pu être confirmée.")
            } else {
                check(local.signer == row["signerSha256"] && row["status"] == "installed")
            }
            check(local.version >= known)
            if (local.files.isEmpty() || local.files.any { !it.isFile || !it.canRead() || it.length() <= 0 })
                throw ArchiveIssue("Android ne permet pas de lire tous les APK de cette application.")
            if (local.files.size > 128 || local.files.sumOf { it.length() } > 512L * 1024 * 1024)
                throw ArchiveIssue("La sauvegarde dépasse la limite de 512 Mio ou de 128 fichiers.")
            message(context, id, "Sauvegarde chiffrée en cours…")
            check(allowed())
            if (client.upload(local, approvedDigest) { allowed() && installer.installed(name) == local }) {
                if (!allowed()) return
                p.edit().putLong("version:$id", local.version).putString("signer:$id", local.signer).apply()
                message(context, id, "Sauvegarde à jour sur le relais.")
            } else {
                p.edit().putLong("next:$id", now + 15_000).apply()
            }
            return
        }
        if (latest == null) {
            val age = now - p.getLong("since:$id", now)
            val delay = when {
                age < 20 * 60_000L -> 15_000L
                age < 24 * 60 * 60_000L -> 60_000L
                else -> INTERVAL
            }
            p.edit().putLong("next:$id", now + delay).apply()
            message(context, id, if (groupStore.isNotEmpty()) "En attente de la sauvegarde du premier appareil."
                else "La sauvegarde commencera après l’installation.")
            return
        }
        if (local != null && local.version == latest.version) {
            message(context, id, "Sauvegarde à jour sur le relais.")
            return
        }
        if (row["source"] == "play" && !playReceiver) {
            message(context, id, if (local == null) "Installation manuelle dans Google Play."
                else "Mise à jour à effectuer dans Google Play.")
            return
        }
        val update = local != null
        val required = !update && !p.getBoolean("seen:$id", false)
        val automatic = required || update && policy.automaticUpdates.allowed
        val inFlight = p.getInt("session:$id", -1)
        if (inFlight >= 0 && context.packageManager.packageInstaller.getSessionInfo(inFlight) != null) return
        if (!manual && (!automatic || p.getLong("failed:$id", 0L) == latest.version)) {
            if (p.getLong("failed:$id", 0L) != latest.version)
                message(context, id, if (update) "Mise à jour disponible." else "Sauvegarde disponible.")
            return
        }
        val waiting = when {
            !policy.enabled || !ScreenTimeService.monitoring -> "Sauvegarde disponible. En attente du contrôle familial."
            ScreenTimeService.configuring -> "Sauvegarde disponible. Installation après la configuration."
            ScreenTime.allowedDuringTimeout(context) != null -> "Sauvegarde disponible. Installation au retour du temps d’écran."
            row["status"] == "installing" -> "Une installation est déjà en cours."
            else -> null
        }
        if (waiting != null) {
            message(context, id, waiting)
            p.edit().putLong("next:$id", now + 30_000).apply()
            return
        }
        if (context.cacheDir.usableSpace <= 2 * latest.size + 32L * 1024 * 1024)
            throw ArchiveIssue("Espace insuffisant pour télécharger et installer la sauvegarde sur cet appareil.")
        val temp = File(context.cacheDir, "restore-$id")
        try {
            message(context, id, "Téléchargement de la sauvegarde…")
            fun mayInstall() = allowed() && !ScreenTimeService.configuring && ScreenTimeService.monitoring &&
                ScreenTime.allowedDuringTimeout(context) == null &&
                (if (update) policy.automaticUpdates.allowed || auth?.unlocked == true
                else manual || !p.getBoolean("seen:$id", false))
            val candidate = client.download(latest, temp, ::mayInstall)
            // A sibling may have removed the publication during the download.
            if (!mayInstall() || client.latest() != latest) return
            val intent = Intent(context, ArchiveResultReceiver::class.java)
                .setData(Uri.fromParts("familly-archive", id, UUID.randomUUID().toString()))
            val flags = PendingIntent.FLAG_ONE_SHOT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val callback = PendingIntent.getBroadcast(context, id.hashCode(), intent, flags)
            try {
                installer.install(candidate, callback.intentSender, onSession = { session ->
                    synchronized(grants) {
                        check(allowed())
                        check(p.edit().putInt("session:$id", session).putLong("installing:$id", latest.version).commit())
                    }
                    message(context, id, "Installation de la sauvegarde…")
                }) {
                    mayInstall() && policy.guarded && installer.installed(name)?.version == local?.version
                }
            } catch (_: IllegalArgumentException) {
                p.edit().putLong("failed:$id", latest.version).apply()
                message(context, id, "Sauvegarde incompatible avec cet appareil.")
            }
        } finally {
            temp.deleteRecursively()
        }
    }

    @Suppress("DEPRECATION")
    private fun installedByFamilly(context: Context, name: String) =
        context.packageManager.getInstallerPackageName(name) == context.packageName

    fun complete(context: Context, intent: Intent, done: () -> Unit) {
        callbacks.execute {
            try {
                val id = intent.data?.schemeSpecificPart ?: return@execute
                val p = prefs(context)
                val session = p.getInt("session:$id", -1)
                if (session < 0 || session != intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)) return@execute
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                val edit = p.edit().remove("session:$id").remove("installing:$id")
                if (status == PackageInstaller.STATUS_SUCCESS) {
                    edit.putBoolean("seen:$id", true).remove("failed:$id").apply()
                    ApkQueue(context).transition(id, "approved", "installed", "Installée depuis la sauvegarde.")
                    message(context, id, "Sauvegarde à jour sur le relais.")
                } else {
                    if (status == PackageInstaller.STATUS_PENDING_USER_ACTION)
                        runCatching { context.packageManager.packageInstaller.abandonSession(session) }
                    if (status == PackageInstaller.STATUS_FAILURE_STORAGE || status == PackageInstaller.STATUS_FAILURE_ABORTED ||
                        status == PackageInstaller.STATUS_FAILURE) {
                        edit.remove("failed:$id").putLong("next:$id", System.currentTimeMillis() + 120_000L).apply()
                        message(context, id, if (status == PackageInstaller.STATUS_FAILURE_STORAGE)
                            "Espace insuffisant sur cet appareil. Libère de la place pour la prochaine tentative."
                            else "Installation interrompue par Android. Nouvelle tentative prévue.")
                    } else {
                        edit.putLong("failed:$id", p.getLong("installing:$id", 0L)).apply()
                        message(context, id, "Installation refusée par Android. Vérifie la compatibilité ou utilise Google Play.")
                    }
                }
                refresh()
            } catch (error: Exception) {
                android.util.Log.w("FamillyMDM", "Résultat de l’installation indisponible.", error)
            } finally {
                done()
            }
        }
    }
}

class ArchiveResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        ArchiveSync.complete(context.applicationContext, intent, pending::finish)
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
