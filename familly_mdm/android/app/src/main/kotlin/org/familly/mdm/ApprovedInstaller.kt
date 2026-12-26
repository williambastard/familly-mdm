package org.familly.mdm

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import java.io.File

class ApprovedInstaller(private val context: Context) {
    private val queue = ApkQueue(context)
    private val installer = context.packageManager.packageInstaller
    private val sessions = context.getSharedPreferences("sessions", Context.MODE_PRIVATE)

    fun decide(id: String, approve: Boolean) {
        try {
            applyDecision(id, approve)
        } finally {
            // Only a consumed decision creates an alert. A deferred install stays pending.
            runCatching {
                val row = queue.list().first { it["id"] == id }
                ChildNotice.decision(row)?.let { ChildAlerts.receive(context, listOf(it)) }
            }
        }
    }

    internal fun approveGroup(listing: GroupListing) {
        val consumed = context.getSharedPreferences("group_approvals", Context.MODE_PRIVATE)
        if (consumed.contains(listing.id)) return
        if (listing.target != null) {
            queue.acceptGroup(listing)
            ManagedPlay.reconcile(context, queue)
        } else {
            val policy = FamilyPolicy(context)
            if (!policy.owner || !policy.enabled) return
            check(policy.tryInstall {
                check(policy.guarded) { "Protection des installations inactive." }
                if (queue.acceptGroup(listing)) restore(listing.id, listing.name, policy)
            }) { "Installation différée pendant l’utilisation de Google Play ou la configuration Google." }
        }
        // History can be cleared before the relay expires the decision.
        val edit = consumed.edit()
        val cutoff = System.currentTimeMillis() - 7 * ChildNotice.DAY
        consumed.all.forEach { (id, issued) -> if (issued is Long && issued < cutoff) edit.remove(id) }
        check(edit.putLong(listing.id, listing.issued).commit())
        queue.list().firstOrNull { it["id"] == listing.id }?.let { row ->
            ChildNotice.decision(row)?.let { ChildAlerts.receive(context, listOf(it)) }
        }
    }

    private fun restore(id: String, name: String, policy: FamilyPolicy, openPlay: Boolean = false) {
        if (policy.restorePlayApp(name)) {
            queue.transition(id, "approved", "installed", "Application disponible sur ce téléphone.")
        } else if (openPlay && name !in GoogleSupervision.packages) {
            ApprovedPlay.afterApproval(context, id)
        }
    }

    private fun applyDecision(id: String, approve: Boolean) {
        if (!approve) {
            check(queue.transition(id, "pending", "denied")) { "Demande déjà traitée." }
            return
        }
        if (queue.list().any { it["id"] == id && it["source"] == "play" &&
                it["delivery"] == FamilyLink.MANAGED_PLAY }) {
            // The relay sends the order even when this phone is offline. An
            // approval is not proof that Android has finished installing it.
            check(queue.transition(id, "pending", "approved",
                "Accord reçu. Installation automatique en attente de Google Play.")) {
                "Demande déjà traitée."
            }
            ManagedPlay.reconcile(context, queue)
            return
        }
        val policy = FamilyPolicy(context)
        // Fail before consuming the pending row. The subscription will retry
        // the same authenticated answer without advancing its mailbox tag.
        check(policy.tryInstall { applyApproval(id, policy) }) {
            "Installation différée pendant l’utilisation de Google Play ou la configuration Google."
        }
    }

    private fun applyApproval(id: String, policy: FamilyPolicy) {
        check(policy.guarded) { "Le blocage des installations doit être actif sur ce téléphone." }
        val request = queue.list().firstOrNull { it["id"] == id && it["status"] == "pending" }
            ?: error("Demande déjà traitée.")
        if (request["source"] == "play") {
            // Validate and consume the exact listing before touching Android. A
            // Play approval never authorizes an arbitrary downloaded APK.
            check(queue.transition(id, "pending", "approved",
                "Ouvre Google Play et touche « Installer ».")) {
                "Partagez la fiche Google Play avant de donner votre accord."
            }
            restore(id, request["packageName"] as String, policy, openPlay = true)
            return
        }
        val apk = try {
            queue.verifiedFile(id)
        } catch (e: Exception) {
            queue.transition(id, "pending", "failed", "Fichier absent ou modifié.")
            throw e
        }
        install(id, request["packageName"] as String, apk, policy)
    }

    private fun PackageInfo.identity() = UpdateIdentity(packageName, longVersionCode,
        signingInfo?.apkContentsSigners.orEmpty().map { it.toCharsString() }.toSet())

    @Suppress("DEPRECATION")
    private fun current(name: String): UpdateIdentity? = try {
        val info = context.packageManager.getPackageInfo(name, PackageManager.GET_SIGNING_CERTIFICATES)
        val app = info.applicationInfo
        if (app != null && app.enabled && app.flags and ApplicationInfo.FLAG_INSTALLED != 0)
            info.identity() else null
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    /** Only the newly imported private snapshot is eligible. A Play link, an
     * older request or a matching package name alone never authorize an APK. */
    @Suppress("DEPRECATION")
    fun tryUpdate(id: String): Boolean {
        val policy = FamilyPolicy(context)
        if (!policy.guarded || !policy.automaticUpdates.allowed) return false
        val row = queue.list().firstOrNull { it["id"] == id && it["status"] == "pending" &&
            it["source"] != "play" } ?: return false
        val name = row["packageName"] as String
        if (name == context.packageName) return false
        val installed = current(name) ?: return false
        val apk = queue.verifiedFile(id)
        val candidate = context.packageManager.getPackageArchiveInfo(
            apk.path, PackageManager.GET_SIGNING_CERTIFICATES)?.identity() ?: return false
        if (!policy.automaticUpdates.permitsApk(installed, candidate)) return false
        return policy.tryInstall { install(id, name, apk, policy, candidate) }
    }

    private fun install(id: String, name: String, apk: File, policy: FamilyPolicy,
                        update: UpdateIdentity? = null) {
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(name)
        params.setSize(apk.length())
        params.setInstallReason(PackageManager.INSTALL_REASON_POLICY)
        if (Build.VERSION.SDK_INT >= 31) {
            params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        check(queue.transition(id, "pending", "installing", automatic = update != null)) { "Demande déjà traitée." }
        var sessionId = -1
        try {
            sessionId = policy.openSession(params)
            check(sessions.edit().putInt(id, sessionId).commit())
            installer.openSession(sessionId).use { session ->
                session.openWrite("base.apk", 0, apk.length()).use { out ->
                    apk.inputStream().use { it.copyTo(out) }
                    session.fsync(out)
                }
                val callback = Intent(context, InstallResultReceiver::class.java)
                    .setData(Uri.parse("familly://installation/$id"))
                // PackageInstaller supplies the result extras via fillIn().
                val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                val result = PendingIntent.getBroadcast(context, sessionId, callback,
                    mutable or PendingIntent.FLAG_UPDATE_CURRENT)
                check(policy.guarded)
                if (update != null) check(policy.automaticUpdates.permitsApk(current(name), update))
                queue.commitInstalling(id) { session.commit(result.intentSender) }
            }
        } catch (e: Exception) {
            if (sessionId >= 0) runCatching { installer.abandonSession(sessionId) }
            finish(id, false, "Impossible de démarrer l’installation. Refaites la demande.")
            throw IllegalStateException("Android a refusé la session d’installation.", e)
        }
    }

    internal fun cancelWithdrawn(ids: Set<String>) {
        for (id in ids) {
            val sessionId = sessions.getInt(id, -1)
            if (sessionId < 0) continue
            // Android may already have finished a committed session. Never
            // uninstall the package in response to an archive revocation.
            runCatching { installer.abandonSession(sessionId) }
            sessions.edit().remove(id).apply()
        }
    }

    // Recover uncommitted sessions left behind by a process death.
    fun recover() {
        val known = sessions.all.keys
        val installing = queue.list().filter { it["status"] == "installing" }
        // The process may have died after persisting a withdrawal but before
        // abandoning its session. History can also have been cleared since.
        cancelWithdrawn(known - installing.map { it["id"] as String }.toSet())
        for (entry in installing) {
            val id = entry["id"] as String
            val sessionId = sessions.getInt(id, -1)
            val info = if (sessionId >= 0) installer.getSessionInfo(sessionId) else null
            if (info?.isCommitted == true) continue
            if (info != null) runCatching { installer.abandonSession(sessionId) }
            finish(id, false, "Installation interrompue ou résultat inconnu. Vérifiez les applications.")
        }
    }

    fun receive(intent: Intent) {
        val id = intent.data?.lastPathSegment ?: return
        val sessionId = sessions.getInt(id, -1)
        if (sessionId < 0 || sessionId != intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)) return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val message = when (status) {
            PackageInstaller.STATUS_SUCCESS -> ""
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                runCatching { installer.abandonSession(sessionId) }
                "Confirmation Android supplémentaire requise. Installation annulée."
            }
            PackageInstaller.STATUS_FAILURE_BLOCKED -> "Installation bloquée par Android."
            PackageInstaller.STATUS_FAILURE_CONFLICT -> "Conflit de version ou de signature."
            PackageInstaller.STATUS_FAILURE_STORAGE -> "Espace libre insuffisant."
            PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> "APK incompatible avec ce téléphone."
            else -> "Installation refusée par Android (code $status)."
        }
        finish(id, status == PackageInstaller.STATUS_SUCCESS, message)
    }

    private fun finish(id: String, success: Boolean, message: String) {
        val accepted = queue.transition(id, "installing", if (success) "installed" else "failed", message)
        sessions.edit().remove(id).apply()
        if (success && accepted) queue.list().firstOrNull { it["id"] == id }?.let {
            ArchiveSync.changed(context, it["packageName"] as String)
        }
    }
}

class InstallResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        ApprovedInstaller(context).receive(intent)
        MainActivity.foreground?.requestsChanged()
    }
}
