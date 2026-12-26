package org.familly.mdm

import android.os.UserManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class FamilyPolicyTest {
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
