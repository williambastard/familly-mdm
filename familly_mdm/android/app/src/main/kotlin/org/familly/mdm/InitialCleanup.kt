package org.familly.mdm

import android.accessibilityservice.AccessibilityServiceInfo
import android.app.PendingIntent
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.pm.VersionedPackage
import android.net.Uri
import android.os.Build
import android.provider.Telephony
import android.telecom.TelecomManager
import android.view.accessibility.AccessibilityManager
import android.view.inputmethod.InputMethodManager
import android.webkit.WebView

internal enum class CleanupAction { KEEP, REMOVE, HIDE }

// Never infer that an unfamiliar system package can safely be disabled, even with a launcher.
private val optionalSystemApps = setOf(
    "com.android.chrome", "com.google.android.youtube", "com.google.android.apps.youtube.music",
    "com.google.android.videos", "com.google.android.play.games", "com.google.android.apps.books",
    "com.google.android.music", "com.google.android.apps.magazines",
    "com.google.android.gm", "com.google.android.apps.maps",
    "com.google.android.apps.tachyon", "com.google.android.apps.docs", "com.google.android.keep",
    "com.google.android.apps.docs.editors.docs", "com.google.android.apps.docs.editors.sheets",
    "com.google.android.apps.docs.editors.slides", "com.google.android.apps.podcasts",
    "com.google.android.apps.translate", "com.google.android.apps.fitness",
)

internal fun cleanupAction(
    name: String, flags: Int, category: Int, launchable: Boolean, essential: Set<String>,
    supervision: Boolean = false,
): CleanupAction = when {
    name == PlayStore.STORE || name in photoPackages || name in essential || supervision -> CleanupAction.KEEP
    flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) == 0 ->
        CleanupAction.REMOVE
    launchable && (name in optionalSystemApps || category == ApplicationInfo.CATEGORY_GAME ||
        category == ApplicationInfo.CATEGORY_VIDEO || category == ApplicationInfo.CATEGORY_AUDIO ||
        category == ApplicationInfo.CATEGORY_NEWS || category == ApplicationInfo.CATEGORY_SOCIAL) ->
        CleanupAction.HIDE
    else -> CleanupAction.KEEP
}

private const val STARTED = "#started"
private const val ERROR = "#error"
private const val PENDING = "pending"
private const val REMOVED = "removed"
private const val HIDDEN = "hidden"
private const val FAILED = "failed"

/** Called only when creating the administrator on a newly managed device. Never retry
 * deletions on restore, even if a callback was lost or the device rebooted. */
internal class InitialCleanup(private val context: Context) {
    private val pm = context.packageManager
    private val dpm = context.getSystemService(DevicePolicyManager::class.java)
    private val admin = ComponentName(context, FamilyAdminReceiver::class.java)
    private val results = context.getSharedPreferences("initial_cleanup", Context.MODE_PRIVATE)

    @Suppress("DEPRECATION")
    private fun essentialPackages(): Set<String> = buildSet {
        add(context.packageName)
        add("com.google.android.gms")
        add("com.google.android.gsf")
        addAll(systemPhotoPackages(pm))
        dpm.activeAdmins.orEmpty().forEach { add(it.packageName) }
        dpm.getAlwaysOnVpnPackage(admin)?.let(::add)
        val telecom = context.getSystemService(TelecomManager::class.java)
        telecom?.defaultDialerPackage?.let(::add)
        telecom?.systemDialerPackage?.let(::add)
        Telephony.Sms.getDefaultSmsPackage(context)?.let(::add)
        WebView.getCurrentWebViewPackage()?.packageName?.let(::add)
        context.getSystemService(InputMethodManager::class.java).enabledInputMethodList
            .forEach { add(it.packageName) }
        context.getSystemService(AccessibilityManager::class.java)
            .getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)
            .forEach { add(it.resolveInfo.serviceInfo.packageName) }
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        val homes = pm.queryIntentActivities(home, PackageManager.MATCH_DEFAULT_ONLY)
        val selected = pm.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName
        // A second downloaded launcher should not survive just because it declares HOME.
        if (homes.any { it.activityInfo.packageName == selected }) add(requireNotNull(selected))
        else homes.forEach { add(it.activityInfo.packageName) }
    }

    @Suppress("DEPRECATION")
    fun run(keepAptoide: Boolean) = synchronized(InitialCleanup::class.java) {
        if (results.contains(STARTED) || !dpm.isDeviceOwnerApp(context.packageName) ||
            !AdminAuth(context).configured) return@synchronized

        try {
            val keep = if (keepAptoide) essentialPackages() + Aptoide.STORE else essentialPackages()
            val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val visible = pm.queryIntentActivities(launcher, 0).map { it.activityInfo.packageName }.toSet()
            val plan = pm.getInstalledPackages(0).mapNotNull { pkg ->
                val app = pkg.applicationInfo ?: return@mapNotNull null
                if (app.isResourceOverlay) return@mapNotNull null
                val action = cleanupAction(pkg.packageName, app.flags, app.category, pkg.packageName in visible,
                    keep, GoogleSupervision.trusted(pm, pkg.packageName, app.flags))
                if (action == CleanupAction.KEEP) null
                else VersionedPackage(pkg.packageName, pkg.longVersionCode) to action
            }
            // Reserve the entire snapshot before any destructive operation. A new APK
            // approved later is never added to this list or removed in a retry.
            val edit = results.edit().putLong(STARTED, System.currentTimeMillis())
            plan.forEach { (pkg, _) -> edit.putString(pkg.packageName, PENDING) }
            check(edit.commit())
            for ((pkg, action) in plan) {
                val name = pkg.packageName
                try {
                    if (action == CleanupAction.REMOVE) {
                        uninstall(pkg)
                    } else {
                        check(dpm.setApplicationHidden(admin, name, true) && dpm.isApplicationHidden(admin, name))
                        finish(name, HIDDEN)
                    }
                } catch (_: Exception) {
                    finish(name, FAILED)
                }
            }
        } catch (_: Exception) {
            // Credential creation has succeeded. Keep the parent able to sign in and
            // inspect the failure even if Android refused the inventory.
            results.edit().putBoolean(ERROR, true).apply()
        }
    }

    private fun uninstall(pkg: VersionedPackage) {
        val intent = Intent(context, CleanupResultReceiver::class.java)
            .setData(Uri.fromParts("package", pkg.packageName, null))
        val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val callback = PendingIntent.getBroadcast(context, 0, intent, mutable or PendingIntent.FLAG_ONE_SHOT)
        pm.packageInstaller.uninstall(pkg, callback.intentSender)
    }

    fun receive(intent: Intent) {
        val uri = intent.data ?: return
        if (uri.scheme != "package") return
        val name = uri.schemeSpecificPart ?: return
        if (results.getString(name, null) != PENDING) return
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        // A request for interactive confirmation is not a successful deletion.
        finish(name, if (status == PackageInstaller.STATUS_SUCCESS) REMOVED else FAILED)
    }

    private fun finish(name: String, status: String) {
        results.edit().putString(name, status).apply()
    }

    fun summary(): String = cleanupSummary(results.all, System.currentTimeMillis())
    fun wasHidden(name: String) = results.getString(name, null) == HIDDEN
    fun markRestored(name: String) {
        if (wasHidden(name)) results.edit().remove(name).apply()
    }
}

internal fun cleanupSummary(results: Map<String, *>, now: Long): String {
    if (results[ERROR] == true) return "Nettoyage initial interrompu. Vérifiez les applications installées."
    val started = results[STARTED] as? Long ?: return ""
    val removed = results.values.count { it == REMOVED }
    val hidden = results.values.count { it == HIDDEN }
    val pending = results.filterValues { it == PENDING }.keys
    val failed = results.filterValues { it == FAILED }.keys
    return buildString {
        append("Applications désinstallées · $removed\nApplications masquées · $hidden")
        if (pending.isNotEmpty()) {
            if (now - started in 0..300_000L) append(" · ${pending.size} en attente")
            else append("\nRésultat inconnu pour ${pending.sorted().joinToString()}.")
        }
        if (failed.isNotEmpty()) append("\nÉchec pour ${failed.sorted().joinToString()}.")
    }
}

class CleanupResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        InitialCleanup(context).receive(intent)
    }
}
