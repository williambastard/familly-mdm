package org.familly.mdm

import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build

// Google decides which account needs supervision. These two child-side components
// must be available before sign-in, even when Android doesn't expose the account.
internal object GoogleSupervision {
    const val ACCOUNT_TYPE = "com.google"
    const val SERVICES = "com.google.android.gms"
    const val PARENTAL_CONTROLS = "com.google.android.gms.kids.action.VIEW_PARENTAL_CONTROLS"
    const val HELPER = "com.google.android.apps.kids.familylinkhelper"
    const val SYSTEM = "com.google.android.gms.supervision"
    val packages = setOf(HELPER, SYSTEM)

    private fun system(flags: Int) =
        flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0

    // QR provisioning can leave Google Play on the system image only. Restore
    // only this system app, inside the parent's bounded setup session. Never
    // undo an explicit user/admin suspension or install a downloaded package.
    fun storeNeedsRestore(flags: Int) = system(flags) && flags and ApplicationInfo.FLAG_INSTALLED == 0

    @Suppress("DEPRECATION")
    fun prepareStore(context: Context) {
        val pm = context.packageManager
        val name = PlayStore.STORE
        val unavailable = "Google Play Store est indisponible. Vérifiez son activation dans Paramètres → Applications."
        try {
            val store = pm.getApplicationInfo(name, PackageManager.MATCH_UNINSTALLED_PACKAGES)
            check(system(store.flags)) { unavailable }
            val policy = context.getSystemService(DevicePolicyManager::class.java)
            val admin = ComponentName(context, FamilyAdminReceiver::class.java)
            check(!policy.isApplicationHidden(admin, name)) { unavailable }
            if (storeNeedsRestore(store.flags)) policy.enableSystemApp(admin, name)
            val installed = pm.getApplicationInfo(name, 0)
            check(installed.enabled && !pm.isPackageSuspended(name)) { unavailable }
        } catch (_: PackageManager.NameNotFoundException) {
            error(unavailable)
        }
    }

    // A package name from an APK manifest is not proof of its origin.
    fun trusted(name: String, flags: Int, fromSystemPlay: () -> Boolean): Boolean =
        name in packages && (system(flags) || fromSystemPlay())

    @Suppress("DEPRECATION")
    fun trusted(pm: PackageManager, name: String, flags: Int): Boolean = trusted(name, flags) {
        try {
            val source = if (Build.VERSION.SDK_INT >= 30) {
                pm.getInstallSourceInfo(name).initiatingPackageName
            } else pm.getInstallerPackageName(name)
            source == PlayStore.STORE && system(pm.getApplicationInfo(PlayStore.STORE, 0).flags)
        } catch (_: PackageManager.NameNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}

// Never accept a custom action, package or URL from a channel argument.
internal enum class GoogleSetupStep {
    SIGN_IN, RESUME, UPDATE_SERVICES;

    companion object {
        fun parse(value: String?) = when (value) {
            null -> SIGN_IN
            "resume" -> RESUME
            "updateServices" -> UPDATE_SERVICES
            else -> throw IllegalArgumentException("Étape Google inconnue.")
        }
    }
}
