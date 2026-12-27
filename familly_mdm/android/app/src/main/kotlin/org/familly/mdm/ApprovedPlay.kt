package org.familly.mdm

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.os.SystemClock
import android.provider.Settings

internal fun playListingAction(installed: Boolean, canUpdate: Boolean, expired: Boolean): String? =
    when {
        !installed -> if (expired) "renew" else "open"
        canUpdate && !expired -> "check"
        else -> null
    }

/** Opening a listing is exclusively a foreground action from Familly. */
internal object ApprovedPlay {
    private const val WINDOW_MS = 5 * 60_000L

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

    private fun approved(row: Map<String, Any>, name: String, target: String?) =
        row["source"] == "play" && row["withdrawn"] != "true" &&
            row["status"] in setOf("approved", "installed") &&
            row["delivery"] == (if (target != null) FamilyLink.MANAGED_PLAY else null) &&
            row["managedTarget"] == target && PlayStore.validPackage(name) &&
            row["sha256"] == PlayStore.digest(name)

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
        val policy = FamilyPolicy(context)
        val target = ManagedPlay.target(context)
        val canUpdate = !policy.owner || policy.automaticUpdates.allowed || admin
        return rows.map { row ->
            val name = row["packageName"] as? String ?: return@map row
            if (!seen.add(name) || !PlayStore.validPackage(name)) return@map row
            val withdrawn = row["withdrawn"] == "true" || row["status"] == "withdrawn"
            if (!withdrawn && !approved(row, name, target)) return@map row
            val local = runCatching { installed(context, name, includeRestricted = withdrawn) }
                .getOrElse { return@map row }
            if (withdrawn || local == null && row["status"] == "installed") {
                return@map if (local == null && row["delivery"] == null) row + mapOf(
                    "status" to "withdrawn", "playAction" to "renew",
                    "message" to "Demande un nouvel accord pour réinstaller cette application."
                ) else row
            }
            val expired = policy.owner && deadline(row, boot, local?.toString() ?: "missing") <= SystemClock.elapsedRealtime()
            val action = playListingAction(local != null, canUpdate, expired)
            val message = when (action) {
                "renew" -> "Le délai d’installation est écoulé."
                "open" -> "Ouvre la fiche, puis touche « Installer » dans le Play Store."
                else -> "Version installée · $local"
            }
            row + mapOf("status" to if (local == null) "approved" else "installed", "message" to message) +
                (if (action != null) mapOf("playAction" to action) else emptyMap())
        }
    }

    @Suppress("DEPRECATION")
    fun open(context: Context, id: String, admin: Boolean = false) {
        val app = context.applicationContext
        val policy = FamilyPolicy(app)
        check(!policy.owner || ready(app)) {
            "Déverrouille le téléphone et vérifie que le temps d’écran est disponible."
        }
        val queue = PlayRequests(app)
        val rows = queue.list()
        val row = checkNotNull(rows.firstOrNull { it["id"] == id }) { "Demande introuvable." }
        val name = row["packageName"] as String
        check(rows.firstOrNull { it["packageName"] == name } === row &&
            approved(row, name, ManagedPlay.target(app))) { "Cette demande n’est plus autorisée." }
        val boot = boot(app)
        val installed = installed(app, name)
        check(installed != null || row["status"] != "installed") { "Demande un nouvel accord pour réinstaller cette application." }
        check(!policy.owner || installed == null || admin || policy.automaticUpdates.allowed) {
            "Demande à ton parent d’autoriser les mises à jour."
        }
        val version = installed?.toString() ?: "missing"
        val until = deadline(row, boot, version)
        check(!policy.owner || until > SystemClock.elapsedRealtime()) { "Le délai est écoulé. Demande à nouveau l’accord." }
        val view = Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$name"))
            .setPackage(PlayStore.STORE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val pm = app.packageManager
        val play = pm.resolveActivity(view, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo
        check(play != null && play.packageName == PlayStore.STORE &&
            play.applicationInfo.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0 &&
            !pm.isPackageSuspended(PlayStore.STORE)) { "Google Play est indisponible sur ce téléphone." }

        // Android Device Policy or a limited device owns its own restrictions.
        if (!policy.owner) {
            app.startActivity(view)
            return
        }
        policy.openApprovedPlay(id, name, until) {
            check(ready(app)) { "Google Play est indisponible pour le moment." }
            queue.startPlayWindow(id, "$boot:$until", version)
            app.startActivity(view)
        }
    }
}
