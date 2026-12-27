package org.familly.mdm

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.text.Spanned
import android.text.style.URLSpan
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
        val labels = event.text + listOfNotNull(event.contentDescription)
        // A link may be attached to the button instead of being displayed.
        // Read only the current click, before returning the event to Android.
        val urls = labels.filterIsInstance<Spanned>().flatMap { label ->
            label.getSpans(0, label.length, URLSpan::class.java).mapNotNull { it.url }
        }
        val name = PlayStore.clickedPackage(event.packageName?.toString(),
            labels.map { it.toString() } + urls) ?: return
        val context = applicationContext
        MainActivity.worker.execute {
            val policy = FamilyPolicy(context)
            if (!consented(context) || !policy.guarded || !AdminAuth(context).configured ||
                !ScreenTime.interactive(context) || ScreenTimeService.configuring ||
                ScreenTime.allowedDuringTimeout(context) != null) return@execute
            val queue = PlayRequests(context)
            try {
                if (name.isEmpty()) {
                    queue.reportUnidentifiedClick()
                } else {
                    val latest = queue.list().firstOrNull { it["packageName"] == name }
                    if (latest != null && ApprovedPlay.history(context, listOf(latest), false).single()["playAction"] == "open") {
                        toast("Application autorisée. Ouvre-la depuis Familly pour l’installer.")
                        return@execute
                    }
                    queue.submitPlay(name)
                }
            } catch (_: IllegalArgumentException) {
                toast(if (name.isEmpty()) "Pour préciser l’appli, touche Partager → Familly MDM."
                    else "Demande déjà en attente dans Familly.")
                return@execute
            } catch (_: Exception) {
                toast("Vérifie les demandes en attente dans Familly.")
                return@execute
            }
            toast(if (name.isEmpty()) "Alerte enregistrée. Précise l’appli via Partager → Familly MDM."
                else "Demande enregistrée pour ton parent.")
            PlaySyncJob.refresh(context, immediate = true)
        }
    }

    private fun toast(message: String) {
        Handler(Looper.getMainLooper()).post { Toast.makeText(this, message, Toast.LENGTH_LONG).show() }
    }

    override fun onInterrupt() = Unit
}
