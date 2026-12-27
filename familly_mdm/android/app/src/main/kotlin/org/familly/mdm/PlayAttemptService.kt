package org.familly.mdm

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityManager
import android.widget.Toast

private const val PLAY_CLICKS = "playRequestClicks"
private const val LEGACY_PLAY_CLICKS = "playClicks"

// Upgrades keep the parent's opt-in. An explicit newer refusal always wins.
internal fun playClickConsent(read: (String, Boolean) -> Boolean) =
    read(PLAY_CLICKS, read(LEGACY_PLAY_CLICKS, false))

/** Opt-in, Play Store clicks only. No window access, screen captures or automated taps. */
class PlayAttemptService : AccessibilityService() {
    companion object {
        const val CHOOSE = "org.familly.mdm.CHOOSE_PLAY"
        private fun prefs(context: Context) = context.getSharedPreferences("device", MODE_PRIVATE)
        fun consented(context: Context) = playClickConsent(prefs(context)::getBoolean)

        fun consent(context: Context, enabled: Boolean) {
            check(prefs(context).edit().putBoolean(PLAY_CLICKS, enabled).remove(LEGACY_PLAY_CLICKS).commit())
        }

        fun enabled(context: Context) = consented(context) &&
            context.getSystemService(AccessibilityManager::class.java)
                .getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
                .any { it.resolveInfo.serviceInfo.packageName == context.packageName &&
                    it.resolveInfo.serviceInfo.name == PlayAttemptService::class.java.name }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (event.eventType != AccessibilityEvent.TYPE_VIEW_CLICKED || !consented(this)) return
        val name = PlayStore.clickedPackage(event.packageName?.toString(),
            (event.text + listOfNotNull(event.contentDescription)).map { it.toString() }) ?: return
        val context = applicationContext
        MainActivity.worker.execute {
            val policy = FamilyPolicy(context)
            if (!consented(context) || !policy.guarded || !AdminAuth(context).configured ||
                !ScreenTime.interactive(context) || ScreenTimeService.configuring ||
                ScreenTime.allowedDuringTimeout(context) != null) return@execute
            // Some Play versions expose only the button label. Never use a previous
            // listing, the clipboard or an app title to guess what was clicked.
            if (name.isEmpty()) {
                // Android can ignore a background activity launch without throwing.
                toast("Choisis l’application dans Familly → Demander sur Google Play.")
                runCatching {
                    context.startActivity(Intent(context, MainActivity::class.java)
                        .setAction(CHOOSE).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP))
                }
                return@execute
            }
            val queue = PlayRequests(context)
            try {
                val latest = queue.list().firstOrNull { it["packageName"] == name }
                if (latest != null && ApprovedPlay.history(context, listOf(latest), false).single()["playAction"] == "open") {
                    toast("Application autorisée. Ouvre-la depuis Familly pour l’installer.")
                    return@execute
                }
                queue.submitPlay(name)
            } catch (_: IllegalArgumentException) {
                toast("Demande déjà en attente dans Familly.")
                return@execute
            } catch (_: Exception) {
                toast("Vérifie les demandes en attente dans Familly.")
                return@execute
            }
            toast("Demande Google Play enregistrée dans Familly.")
            PlaySyncJob.refresh(context, immediate = true)
        }
    }

    private fun toast(message: String) {
        Handler(Looper.getMainLooper()).post { Toast.makeText(this, message, Toast.LENGTH_LONG).show() }
    }

    override fun onInterrupt() = Unit
}
