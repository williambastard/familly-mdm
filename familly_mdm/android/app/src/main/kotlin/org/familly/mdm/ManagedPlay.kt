package org.familly.mdm

import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.RestrictionsManager
import android.content.pm.ApplicationInfo

/** Android Device Policy applies the policy. Familly is the request client only. */
internal object ManagedPlay {
    fun enabled(context: Context) = target(context) != null

    fun target(context: Context): String? = runCatching {
        if (!context.getSystemService(DevicePolicyManager::class.java)
                .isDeviceOwnerApp("com.google.android.apps.work.clouddpc")) return null
        val config = context.getSystemService(RestrictionsManager::class.java).applicationRestrictions
            ?: return null
        if (!config.getBoolean("famillyManagedPlay", false)) return null
        config.getString("famillyManagedPlayTarget")?.takeIf { it.matches(Regex("[0-9a-f]{64}")) }
    }.getOrNull()

    @Suppress("DEPRECATION")
    fun reconcile(context: Context, queue: PlayRequests): Boolean {
        var changed = false
        for (row in queue.list()) {
            if (row["status"] != "approved" || row["source"] != "play" ||
                row["delivery"] != FamilyLink.MANAGED_PLAY) continue
            val name = row["packageName"] as String
            val app = runCatching { context.packageManager.getApplicationInfo(name, 0) }.getOrNull()
                ?: continue
            if (app.enabled && app.flags and ApplicationInfo.FLAG_INSTALLED != 0 &&
                app.flags and ApplicationInfo.FLAG_SUSPENDED == 0 &&
                queue.transition(row["id"] as String, "approved", "installed",
                    "Application disponible sur ce téléphone.")) changed = true
        }
        return changed
    }
}
