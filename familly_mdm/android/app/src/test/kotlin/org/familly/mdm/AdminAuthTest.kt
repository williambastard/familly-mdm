package org.familly.mdm

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class AdminAuthTest {
    @get:Rule val folder = TemporaryFolder()
    private val file get() = File(folder.root, "admin.bin")
    private var now = 15_000L
    private val password = "café voyage 42"
    private fun auth(boot: Int = 1) = AdminAuth(file, { now }, boot)

    @Test fun onlyInputExtendsTheDefaultParentDeadlineAndExpiredSessionsStayLocked() {
        val auth = AdminAuth(file, { now }, 1) { true }
        auth.create(password)
        repeat(5) {
            now += 29_999
            assertEquals(1L, auth.parentRemaining())
            auth.requireUnlocked()
            assertEquals(30_000L, auth.parentRemaining(activity = true))
        }
        now += 30_000
        assertEquals(0L, auth.parentRemaining(activity = true))
        assertFalse(auth.unlocked)
        assertThrows(IllegalStateException::class.java) { auth.unlockWithDevice(false) }
        auth.unlockWithDevice(true)
        assertTrue(auth.unlocked)
        auth.lock()
        assertEquals(0L, auth.parentRemaining(activity = true))
    }

    @Test fun parentCanChooseManualLockThenReenableTheDeadline() {
        var autoLock = true
        val auth = AdminAuth(file, { now }, 1, { autoLock }) { true }
        auth.create(password)
        autoLock = false
        auth.refreshSessionPolicy()
        repeat(5) {
            now += 300_000
            assertEquals(-1L, auth.parentRemaining())
            auth.requireUnlocked()
            assertEquals(-1L, auth.parentRemaining(activity = true))
        }
        assertTrue(auth.unlocked)
        auth.lock()
        assertEquals(0L, auth.parentRemaining(activity = true))
        assertFalse(auth.unlocked)
        auth.unlockWithDevice(true)
        assertTrue(auth.unlocked)
        assertEquals(-1L, auth.parentRemaining())
        autoLock = true
        auth.refreshSessionPolicy()
        assertEquals(30_000L, auth.parentRemaining())
        now += 30_000
        assertFalse(auth.unlocked)
    }

    @Test fun deviceUnlockCannotOpenAChildAccountOrAnUnconfiguredPhone() {
        var parent = true
        val auth = AdminAuth(file, { now }, 1) { parent }
        assertThrows(IllegalStateException::class.java) { auth.unlockWithDevice(true) }
        auth.create(password)
        parent = false
        auth.refreshSessionPolicy()
        assertEquals(120_000L, auth.adminRemainingMs)
        now += 80_000L
        assertEquals(0L, auth.parentRemaining(activity = true))
        assertEquals(40_000L, auth.adminRemainingMs)
        auth.lock()
        assertEquals(0L, auth.adminRemainingMs)
        assertThrows(IllegalStateException::class.java) { auth.unlockWithDevice(true) }
        assertFalse(auth.unlocked)
    }

    @Test fun onlyFirstSetupCanCreateAccount() {
        val auth = auth()
        assertFalse(auth.configured)
        assertThrows(IllegalArgumentException::class.java) { auth.create("123456789") }
        assertThrows(IllegalArgumentException::class.java) { auth.create("a".repeat(129)) }
        assertThrows(IllegalArgumentException::class.java) { auth.create(" ".repeat(10)) }
        auth.create(password)
        assertTrue(auth.unlocked)
        assertFalse(file.readText().contains(password))
        assertThrows(IllegalStateException::class.java) { auth.create("second mot de passe") }
        assertTrue(auth().configured)
        assertFalse(auth().unlocked)
    }

    @Test fun roleMustBeSavedBeforeCompletingSetupAndCannotBeOverwrittenByAnotherCreate() {
        val auth = auth()
        var saved = false
        assertThrows(IllegalStateException::class.java) {
            auth.create(password) { error("Échec du stockage du rôle") }
        }
        assertFalse(auth.configured)
        assertFalse(auth.unlocked)
        auth.create(password) {
            assertFalse(auth.configured)
            saved = true
        }
        assertTrue(auth.configured)
        assertThrows(IllegalStateException::class.java) {
            auth.create(password) { saved = false }
        }
        assertTrue(saved)
    }

    @Test fun sessionsExpireAndManualLockIsImmediate() {
        val auth = auth()
        auth.create(password)
        auth.lock()
        assertThrows(IllegalStateException::class.java) { auth.requireUnlocked() }
        auth.unlock(password)
        now += 119_999
        auth.requireUnlocked()
        now++
        assertFalse(auth.unlocked)
    }

    @Test fun lockDuringAuthenticationCannotReopenSession() {
        auth().create(password)
        lateinit var auth: AdminAuth
        auth = AdminAuth(file, { auth.lock(); now }, 1)
        assertThrows(IllegalStateException::class.java) { auth.unlock(password) }
        assertFalse(auth.unlocked)
    }

    @Test fun cooldownSurvivesProcessRestartAndReboot() {
        auth().create(password)
        repeat(5) {
            assertThrows(SecurityException::class.java) { auth().unlock("incorrect!") }
        }
        assertThrows(IllegalStateException::class.java) { auth().unlock(password) }
        now = 29_999
        assertThrows(IllegalStateException::class.java) { auth(2).unlock(password) }
        now++
        assertThrows(SecurityException::class.java) { auth(2).unlock("incorrect!") }
        now += 59_999
        assertThrows(IllegalStateException::class.java) { auth(2).unlock(password) }
        now++
        auth(2).unlock(password)
        assertThrows(SecurityException::class.java) { auth(2).unlock("incorrect!") }
        auth(2).unlock(password)
    }

    @Test fun factoryResetRequiresCurrentSessionTypedConfirmationAndPasswordEvenAfterDeviceUnlock() {
        val auth = AdminAuth(file, { now }, 1) { true }
        auth.create(password)
        auth.lock()
        assertThrows(IllegalStateException::class.java) { auth.confirmFactoryReset(password, "EFFACER") }
        auth.unlockWithDevice(true)
        assertThrows(IllegalArgumentException::class.java) { auth.confirmFactoryReset(password, "") }
        assertThrows(SecurityException::class.java) { auth.confirmFactoryReset("incorrect!", "EFFACER") }
        assertFalse(auth.unlocked)
        auth.unlock(password)
        now += 29_000
        auth.confirmFactoryReset(password, "EFFACER")
        assertEquals(1_000L, auth.parentRemaining())
        now += 1_000
        assertThrows(IllegalStateException::class.java) { auth.confirmFactoryReset(password, "EFFACER") }
    }

    @Test fun changingPasswordRequiresSessionAndCurrentPassword() {
        val next = "autre mot de passe"
        val auth = auth()
        auth.create(password)
        auth.lock()
        assertThrows(IllegalStateException::class.java) { auth.changePassword(password, next) }
        auth.unlock(password)
        assertThrows(SecurityException::class.java) { auth.changePassword("incorrect!", next) }
        assertFalse(auth.unlocked)
        auth.unlock(password)
        auth.changePassword(password, next)
        assertThrows(SecurityException::class.java) { auth().unlock(password) }
        auth().unlock(next)
    }

    @Test fun damagedRecordDoesNotAllowAnotherSetup() {
        file.writeBytes(byteArrayOf(1))
        val auth = auth()
        assertTrue(auth.configured)
        assertThrows(IllegalStateException::class.java) { auth.unlock(password) }
        assertThrows(IllegalStateException::class.java) { auth.create(password) }
        assertFalse(auth.unlocked)
    }
}
