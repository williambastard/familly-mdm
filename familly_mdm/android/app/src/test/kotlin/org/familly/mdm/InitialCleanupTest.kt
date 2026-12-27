package org.familly.mdm

import android.content.pm.ApplicationInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InitialCleanupTest {
    private val essential = setOf("org.familly.mdm", "org.example.calls", "org.example.keyboard")

    @Test fun keepsPhotosGalleryAndCameraEvenWhenDownloadedOrClassifiedAsVideo() {
        for (name in listOf("com.google.android.apps.photos", "com.google.android.apps.photosgo",
            "com.android.gallery3d", "com.sec.android.gallery3d", "com.miui.gallery",
            "com.android.camera2", "com.google.android.GoogleCamera")) {
            for (flags in listOf(0, ApplicationInfo.FLAG_SYSTEM, ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) {
                for (visible in listOf(true, false)) {
                    assertEquals(name, CleanupAction.KEEP,
                        cleanupAction(name, flags, ApplicationInfo.CATEGORY_VIDEO, visible, essential))
                }
            }
        }
        assertEquals(CleanupAction.REMOVE, cleanupAction("com.google.android.apps.photos.fake",
            0, ApplicationInfo.CATEGORY_IMAGE, true, essential))
    }

    @Test fun neverRemovesPlayStoreOrEssentialApps() {
        for (name in essential + "com.android.vending") {
            for (flags in listOf(0, ApplicationInfo.FLAG_SYSTEM, ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) {
                assertEquals(CleanupAction.KEEP,
                    cleanupAction(name, flags, ApplicationInfo.CATEGORY_GAME, true, essential))
            }
        }
    }

    @Test fun theStoreChosenAtSetupIsKeptDuringCleanup() {
        assertEquals(CleanupAction.KEEP, cleanupAction(Aptoide.STORE, 0,
            ApplicationInfo.CATEGORY_GAME, true, essential + Aptoide.STORE))
        assertEquals(CleanupAction.REMOVE, cleanupAction(Aptoide.STORE, 0,
            ApplicationInfo.CATEGORY_GAME, true, essential))
        assertEquals(CleanupAction.REMOVE, cleanupAction("cm.aptoide.pt.fake", 0,
            ApplicationInfo.CATEGORY_GAME, true, essential + Aptoide.STORE))
    }

    @Test fun removesOrdinaryAppsEvenWithoutALauncher() {
        for (visible in listOf(false, true)) {
            assertEquals(CleanupAction.REMOVE,
                cleanupAction("org.example.game", 0, ApplicationInfo.CATEGORY_GAME, visible, essential))
            assertEquals(CleanupAction.REMOVE,
                cleanupAction("com.android.vending.fake", 0, ApplicationInfo.CATEGORY_UNDEFINED, visible, essential))
        }
    }

    @Test fun onlyHidesIdentifiedOptionalSystemAppsWithALauncher() {
        for (flags in listOf(ApplicationInfo.FLAG_SYSTEM, ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) {
            assertEquals(CleanupAction.HIDE,
                cleanupAction("com.google.android.youtube", flags, -1, true, essential))
            assertEquals(CleanupAction.HIDE,
                cleanupAction("com.google.android.apps.docs", flags, -1, true, essential))
            assertEquals(CleanupAction.HIDE,
                cleanupAction("org.example.chats", flags, ApplicationInfo.CATEGORY_SOCIAL, true, essential))
            assertEquals(CleanupAction.HIDE,
                cleanupAction("org.example.game", flags, ApplicationInfo.CATEGORY_GAME, true, essential))
            assertEquals(CleanupAction.KEEP,
                cleanupAction("org.example.player", flags, ApplicationInfo.CATEGORY_VIDEO, false, essential))
            assertEquals(CleanupAction.KEEP,
                cleanupAction("org.example.unknown", flags, -1, true, essential))
            assertEquals(CleanupAction.KEEP,
                cleanupAction("com.android.chrome", flags, -1, true, essential + "com.android.chrome"))
        }
    }

    @Test fun distinguishesFailuresAndLostCallbacksFromSuccessfulDeletions() {
        assertEquals("", cleanupSummary(emptyMap<String, Any>(), 1))
        assertTrue(cleanupSummary(mapOf("#error" to true), 1).contains("interrompu"))
        val results = mapOf(
            "#started" to 10L, "a.game" to "removed", "a.player" to "hidden",
            "a.blocked" to "failed", "a.lost" to "pending",
        )
        val initial = cleanupSummary(results, 11)
        assertTrue(initial.contains("désinstallées · 1"))
        assertTrue(initial.contains("masquées · 1"))
        assertTrue(initial.contains("1 en attente"))
        assertTrue(initial.contains("a.blocked"))
        val stale = cleanupSummary(results, 300_011)
        assertFalse(stale.contains("en attente"))
        assertTrue(stale.contains("Résultat inconnu pour a.lost"))
    }
}
