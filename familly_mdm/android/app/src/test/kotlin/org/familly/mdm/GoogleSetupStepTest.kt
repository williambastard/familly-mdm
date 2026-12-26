package org.familly.mdm

import android.content.pm.ApplicationInfo
import org.junit.Assert.*
import org.junit.Test

class GoogleSetupStepTest {
    @Test fun noCallerCanSubstituteAPackageOrAUrl() {
        assertEquals(GoogleSetupStep.SIGN_IN, GoogleSetupStep.parse(null))
        assertEquals(GoogleSetupStep.RESUME, GoogleSetupStep.parse("resume"))
        assertEquals(GoogleSetupStep.UPDATE_SERVICES, GoogleSetupStep.parse("updateServices"))
        for (invalid in listOf("", "com.example", "market://details?id=com.example", "RESUME")) {
            assertThrows(IllegalArgumentException::class.java) { GoogleSetupStep.parse(invalid) }
        }
    }

    @Test fun onlyRestoreAnUninstalledSystemStore() {
        val installed = ApplicationInfo.FLAG_INSTALLED
        for (flags in listOf(ApplicationInfo.FLAG_SYSTEM, ApplicationInfo.FLAG_UPDATED_SYSTEM_APP)) {
            assertTrue(GoogleSupervision.storeNeedsRestore(flags))
            assertFalse(GoogleSupervision.storeNeedsRestore(flags or installed))
        }
        assertFalse(GoogleSupervision.storeNeedsRestore(0))
        assertFalse(GoogleSupervision.storeNeedsRestore(installed))
    }
}
