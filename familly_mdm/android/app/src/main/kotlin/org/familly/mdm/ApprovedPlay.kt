package org.familly.mdm

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.widget.Toast

/** Only a newly approved local request schedules a launch. A relay replay, a shared
 * URL or a Play accessibility event can never open the installation window. */
internal object ApprovedPlay {
    private const val WINDOW_MS = 5 * 60_000L
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var waiting: String? = null // Written only on MainActivity.worker.

    fun afterApproval(context: Context, id: String) {
        if (waiting != null) return // Other approvals in the batch remain available in history.
        waiting = id
        resume(context)
    }

    fun resume(context: Context) {
        val id = waiting ?: return
        val app = context.applicationContext
        MainActivity.worker.execute {
            if (waiting != id) return@execute
            runCatching {
                // This worker runs after the encrypted archive grant has been registered.
                // Keep Play closed even when the first copy is still being transferred.
                if (ArchiveSync.status(app, id) != null) {
                    waiting = null
                    return@execute
                }
                if (!ready(app)) return@execute
                waiting = null
                open(app, id)
            }.onFailure {
                waiting = null
                Log.w("FamillyMDM", "Ouverture de la fiche Play indisponible.", it)
                main.post {
                    Toast.makeText(app, "Accord reçu. Ouvre Google Play depuis l’historique de Familly.",
                        Toast.LENGTH_LONG).show()
                }
            }
        }
    }

    private fun ready(context: Context) = ScreenTimeService.monitoring && !ScreenTimeService.configuring &&
        ScreenTime.interactive(context) && ScreenTime.allowedDuringTimeout(context) == null &&
        context.getSystemService(AudioManager::class.java).mode == AudioManager.MODE_NORMAL

    private fun boot(context: Context) = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)

    private fun deadline(row: Map<String, Any>, boot: Int, version: String): Long {
        if (row["playFor"] != null && row["playFor"] != version) return SystemClock.elapsedRealtime() + WINDOW_MS
        val saved = row["playUntil"] as? String ?: return SystemClock.elapsedRealtime() + WINDOW_MS
        if (boot < 0 || !saved.startsWith("$boot:")) return 0L
        return saved.substringAfter(':').toLongOrNull() ?: 0L
    }

    private fun approved(row: Map<String, Any>, name: String) =
        row["source"] == "play" && row["delivery"] == null && row["status"] in setOf("approved", "installed") &&
            PlayStore.validPackage(name) && row["sha256"] == PlayStore.digest(name)

    @Suppress("DEPRECATION")
    private fun installed(context: Context, name: String, includeRestricted: Boolean = false): Long? = try {
        val pm = context.packageManager
        val info = pm.getPackageInfo(name, if (includeRestricted) PackageManager.MATCH_UNINSTALLED_PACKAGES else 0)
        val app = checkNotNull(info.applicationInfo)
        if (!includeRestricted) check(app.enabled && !pm.isPackageSuspended(name))
        info.longVersionCode.takeIf { app.flags and ApplicationInfo.FLAG_INSTALLED != 0 }
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    // Only the most recent request for a package may offer an action. Query Android
    // again when the screen opens, including after a manual uninstall or update.
    fun history(context: Context, rows: List<Map<String, Any>>, admin: Boolean): List<Map<String, Any>> {
        val seen = mutableSetOf<String>()
        val boot = boot(context)
        val updates = FamilyPolicy(context).automaticUpdates.allowed
        val deleting by lazy { ArchiveReceipts(context).pendingIds() }
        return rows.map { row ->
            val name = row["packageName"] as? String ?: return@map row
            val withdrawn = row["withdrawn"] == "true" || row["status"] == "withdrawn"
            if (row["automaticUpdate"] == "true" || !seen.add(name) || !PlayStore.validPackage(name) ||
                row["delivery"] != null || (!withdrawn && row["status"] !in setOf("approved", "installed")) ||
                name in GoogleSupervision.packages && !admin) return@map row
            val result = row.toMutableMap()
            val local = runCatching { installed(context, name, includeRestricted = withdrawn) }
                .getOrElse { return@map row }
            val missing = local == null
            if (withdrawn) {
                // A shared backup can be removed while this device still has the app.
                // Never reuse the old approval, its Play window or its archive.
                result["status"] = "withdrawn"
                if (!missing) {
                    result["message"] = "L’application reste installée sur cet appareil. Sa réinstallation nécessitera un nouvel accord."
                } else if (row["source"] == "play" && row["sha256"] == PlayStore.digest(name)) {
                    result["playAction"] = "renew"
                } else if (row["source"] == null && row["signerSha256"] is String) {
                    result["archiveAction"] = "pick"
                }
                if (missing && row["id"] in deleting) {
                    result["message"] = "Accord retiré. Suppression de la sauvegarde en attente sur le relais."
                }
                return@map result
            }
            val archive = ArchiveSync.status(context, row["id"] as String)
            result["status"] = if (missing) "approved" else "installed"
            if (archive != null) {
                result["archiveMessage"] = archive.second
                if (archive.first > (local ?: 0L) && (missing || updates || admin)) {
                    result["archiveAction"] = if (missing) "install" else "update"
                }
            }
            if (approved(row, name)) {
                if (missing || updates || admin) {
                    val expired = deadline(row, boot, local?.toString() ?: "missing") <= SystemClock.elapsedRealtime()
                    if (!expired) result["playAction"] = if (missing) "open" else "check"
                    else if (missing && result["archiveAction"] == null) result["playAction"] = "renew"
                }
                result["message"] = when {
                    result["playAction"] == "renew" -> "Le délai d’installation est écoulé."
                    !missing -> "Version installée · $local"
                    result["archiveAction"] != null -> "Application absente de ce téléphone."
                    else -> "Touche « Installer » dans le Play Store dans les cinq minutes après ouverture."
                }
            } else if (missing) {
                if (archive == null) result["archiveAction"] = "pick"
                result["message"] = if (archive == null) "Choisis son fichier APK pour demander un nouvel accord."
                    else "Application absente de ce téléphone."
            }
            result
        }
    }

    @Suppress("DEPRECATION")
    fun open(context: Context, id: String, admin: Boolean = false) {
        val app = context.applicationContext
        check(ScreenTime.managed(app) && ready(app)) {
            "Déverrouille le téléphone et vérifie que le temps d’écran est disponible."
        }
        val queue = ApkQueue(app)
        val rows = queue.list()
        val row = checkNotNull(rows.firstOrNull { it["id"] == id }) { "Demande introuvable." }
        val name = row["packageName"] as String
        check(rows.firstOrNull { it["packageName"] == name && it["automaticUpdate"] != "true" } === row &&
            row["withdrawn"] != "true" && approved(row, name) &&
            (admin || name !in GoogleSupervision.packages)) { "Cette demande n’est plus autorisée." }
        val boot = boot(app)
        val installed = installed(app, name)
        check(installed == null || admin || FamilyPolicy(app).automaticUpdates.allowed) {
            "Demande à ton parent d’autoriser les mises à jour."
        }
        val version = installed?.toString() ?: "missing"
        val until = deadline(row, boot, version)
        check(until > SystemClock.elapsedRealtime()) { "Le délai est écoulé. Demande à nouveau l’accord." }
        val view = Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$name"))
            .setPackage(PlayStore.STORE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val pm = app.packageManager
        val play = pm.resolveActivity(view, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo
        check(play != null && play.packageName == PlayStore.STORE &&
            play.applicationInfo.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0 &&
            !pm.isPackageSuspended(PlayStore.STORE)) { "Google Play est indisponible sur ce téléphone." }

        val policy = FamilyPolicy(app)
        if (waiting == id) waiting = null
        policy.openApprovedPlay(id, name, until) {
            check(ready(app)) { "Google Play est indisponible pour le moment." }
            queue.startPlayWindow(id, "$boot:$until", version)
            app.startActivity(view)
        }
    }
}
