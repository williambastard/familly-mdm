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

    private fun deadline(row: Map<String, Any>, boot: Int): Long {
        val saved = row["playUntil"] as? String ?: return SystemClock.elapsedRealtime() + WINDOW_MS
        if (boot < 0 || !saved.startsWith("$boot:")) return 0L
        return saved.substringAfter(':').toLongOrNull() ?: 0L
    }

    private fun approved(row: Map<String, Any>, name: String) =
        row["source"] == "play" && row["delivery"] == null && row["status"] == "approved" &&
            PlayStore.validPackage(name) && row["sha256"] == PlayStore.digest(name)

    // Derive UI actions from the newest request per package. Never trust a client-supplied name.
    fun history(context: Context, rows: List<Map<String, Any>>, admin: Boolean): List<Map<String, Any>> {
        val seen = mutableSetOf<String>()
        val boot = boot(context)
        return rows.map { row ->
            val name = row["packageName"] as String
            if (!seen.add(name) || !approved(row, name) || name in GoogleSupervision.packages && !admin) row
            else if (deadline(row, boot) <= SystemClock.elapsedRealtime())
                row + mapOf("playAction" to "renew", "message" to "Le délai d’installation est écoulé.")
            else row + mapOf("playAction" to "open", "message" to "Touche « Installer » dans les cinq minutes après la première ouverture.")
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
        check(rows.first { it["packageName"] == name } === row && approved(row, name) &&
            (admin || name !in GoogleSupervision.packages)) { "Cette demande n’est plus autorisée." }
        val boot = boot(app)
        val until = deadline(row, boot)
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
            queue.startPlayWindow(id, "$boot:$until")
            app.startActivity(view)
        }
    }
}
