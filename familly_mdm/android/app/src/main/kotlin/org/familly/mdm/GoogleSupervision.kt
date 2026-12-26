package org.familly.mdm

import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build

// Google decides which account needs supervision. These two child-side components
// must be available before sign-in, even when Android doesn't expose the account.
internal object GoogleSupervision {
    const val ACCOUNT_TYPE = "com.google"
    const val HELPER = "com.google.android.apps.kids.familylinkhelper"
    const val SYSTEM = "com.google.android.gms.supervision"
    val packages = setOf(HELPER, SYSTEM)

    private fun system(flags: Int) =
        flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0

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
