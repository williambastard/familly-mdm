package org.familly.mdm

import android.content.pm.ApplicationInfo
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class GoogleSupervisionTest {
    @get:Rule val folder = TemporaryFolder()
    private val store by lazy { PlayRequests(folder.root) }
    private val helper = "com.google.android.apps.kids.familylinkhelper"
    private val system = "com.google.android.gms.supervision"

    @Test fun onlyChildComponentsFromTheSystemOrPlayAreProtected() {
        for (name in listOf(helper, system)) {
            for (flags in listOf(ApplicationInfo.FLAG_SYSTEM, ApplicationInfo.FLAG_UPDATED_SYSTEM_APP, 0)) {
                val trusted = GoogleSupervision.trusted(name, flags) { flags == 0 }
                assertTrue(trusted)
                for (visible in listOf(true, false)) {
                    assertEquals(CleanupAction.KEEP, cleanupAction(name, flags, ApplicationInfo.CATEGORY_GAME,
                        visible, emptySet(), trusted))
                }
                assertFalse(canManageApp(name, flags, "org.familly.mdm", trusted))
            }
            val impostor = GoogleSupervision.trusted(name, 0) { false }
            assertFalse(impostor)
            assertEquals(CleanupAction.REMOVE, cleanupAction(name, 0, -1, false, emptySet(), impostor))
            assertTrue(canManageApp(name, 0, "org.familly.mdm", impostor))
        }
    }

    @Test fun genericGoogleAppsParentEditionAndLookalikesKeepTheirUsualRules() {
        for (name in listOf("", "com.google.android.gms", "com.google.android.apps.kids.familylink",
            "com.google.android.youtube", "$helper.fake", system.uppercase(), "org.example.game")) {
            assertFalse(GoogleSupervision.trusted(name, ApplicationInfo.FLAG_SYSTEM) { true })
            assertFalse(GoogleSupervision.trusted(name, 0) { true })
        }
        assertTrue(store.list().isEmpty())
    }

    @Test fun requestsFromTheChildAlwaysWaitForParentApproval() {
        for (name in listOf(helper, system, "com.google.android.youtube")) store.submitPlay(name)
        assertTrue(store.list().all { it["status"] == "pending" })
    }

    @Test fun onlyGoogleSetupUsesTheStoreAndItEndsLikeOtherParentSessions() {
        val access = DeviceAccess()
        assertFalse(ParentConfiguration(10, access).googleSetup)
        val session = ParentConfiguration(10, access, googleSetup = true)
        assertTrue(session.googleSetup)
        assertEquals(1L, session.remaining(300_009, true, access))
        assertEquals(0L, session.remaining(300_010, true, access))
        assertEquals(0L, session.remaining(11, false, access))
        assertEquals(0L, session.remaining(11, true, access.next(true, 12)))
    }
}
