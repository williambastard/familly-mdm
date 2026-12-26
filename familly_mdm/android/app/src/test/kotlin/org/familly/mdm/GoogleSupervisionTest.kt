package org.familly.mdm

import android.content.pm.ApplicationInfo
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class GoogleSupervisionTest {
    @get:Rule val folder = TemporaryFolder()
    private val store by lazy { ApkStore(folder.root) }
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
            assertThrows(IllegalArgumentException::class.java) {
                store.acceptSupervision(name, available = true, requested = true)
            }
        }
        assertTrue(store.list().isEmpty())
    }

    @Test fun signInCreatesNoRequestsAndResolvesOnlyExistingSupervisionListings() {
        store.acceptSupervision(helper, available = false, requested = false)
        store.acceptSupervision(system, available = true, requested = false)
        assertTrue(store.list().isEmpty())
        store.submitPlay(helper)
        store.submitPlay(system)
        store.submitPlay("com.google.android.youtube")
        store.submitPlay("")
        repeat(2) {
            store.acceptSupervision(helper, available = false, requested = false)
            store.acceptSupervision(system, available = true, requested = false)
        }
        assertEquals(mapOf(helper to "approved", system to "installed", "com.google.android.youtube" to "pending",
            "" to "pending"), store.list().associate { it["packageName"] to it["status"] })
    }

    @Test fun anExplicitPlayRequestNeverApprovesAnApkWithTheSamePackageName() {
        val apk = store.submit({ "fake".byteInputStream() }) { mapOf("packageName" to helper) }
        repeat(2) { store.acceptSupervision(helper, available = false, requested = true) }
        assertEquals(2, store.list().size)
        val play = store.list().single { it["source"] == "play" }
        assertEquals("approved", play["status"])
        assertThrows(IllegalStateException::class.java) { store.verifiedFile(play["id"] as String) }
        store.acceptSupervision(helper, available = true, requested = false)
        assertEquals("installed", store.list().single { it["id"] == play["id"] }["status"])
        assertEquals("pending", store.list().single { it["id"] == apk }["status"])
        assertTrue(store.verifiedFile(apk).isFile)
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
