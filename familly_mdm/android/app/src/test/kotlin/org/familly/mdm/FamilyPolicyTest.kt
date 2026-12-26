package org.familly.mdm

import android.os.UserManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FamilyPolicyTest {
    @Test fun onlyAnEligibleActiveOwnerCanRequestANewPolicy() {
        fun unavailable(owner: Boolean = true, sdk: Int = 33, systemUser: Boolean = true, active: Boolean = true) {
            val access = factoryResetAccess(owner, sdk, systemUser, active) { error("Not a valid admin") }
            assertEquals(FactoryResetAccess.UNAVAILABLE, access)
        }
        unavailable(owner = false)
        unavailable(systemUser = false)
        unavailable(active = false, sdk = 34)
        for (sdk in listOf(29, 33, 34, 37)) {
            fun access(granted: Boolean) = factoryResetAccess(
                owner = true, sdk = sdk, systemUser = sdk < 34, activeAdmin = true,
            ) { granted }
            assertEquals(FactoryResetAccess.NEEDS_PERMISSION, access(false))
            assertEquals(FactoryResetAccess.GRANTED, access(true))
        }
    }

    @Test fun downloadedPhotoAppsCannotBeSuspendedOrUninstalledRemotely() {
        val manager = "org.familly.mdm"
        assertFalse(canManageApp(manager, 0, manager))
        assertFalse(canManageApp("com.google.android.apps.photos", 0, manager))
        assertFalse(canManageApp("com.sec.android.gallery3d", 0, manager))
        assertFalse(canManageApp("com.google.android.GoogleCamera", 0, manager))
        assertTrue(canManageApp("org.example.editor", 0, manager))
        assertTrue(canManageApp("com.google.android.apps.photos.fake", 0, manager))
    }

    @Test fun resetAndNetworkRestrictionsAreIndependentOfInstallationControl() {
        val permanent = setOf(
            UserManager.DISALLOW_FACTORY_RESET, UserManager.DISALLOW_NETWORK_RESET,
            UserManager.DISALLOW_AIRPLANE_MODE, UserManager.DISALLOW_CONFIG_MOBILE_NETWORKS,
        )
        for (sdk in listOf(29, 30, 34, 37)) {
            for (debug in listOf(true, false)) {
                for (active in listOf(true, false)) {
                    val rules = managedRestrictions(active, debug, sdk)
                    for (key in permanent) assertEquals(key, true, rules[key])
                    assertEquals(active, rules[UserManager.DISALLOW_INSTALL_APPS])
                    assertEquals(active, rules[UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY])
                    if (debug) assertFalse(UserManager.DISALLOW_DEBUGGING_FEATURES in rules)
                    else assertEquals(active, rules[UserManager.DISALLOW_DEBUGGING_FEATURES])
                    assertFalse(UserManager.DISALLOW_UNINSTALL_APPS in rules)
                }
            }
        }
    }
}
