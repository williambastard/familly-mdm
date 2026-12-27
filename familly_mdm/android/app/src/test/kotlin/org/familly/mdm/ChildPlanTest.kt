package org.familly.mdm

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.security.cert.Certificate
import javax.net.ssl.HttpsURLConnection

class ChildPlanTest {
    @get:Rule val folder = TemporaryFolder()
    private val child = "b".repeat(32)
    private val lease = "c".repeat(32)
    private val id = "550e8400-e29b-41d4-a716-446655440000"
    private val link = FamilyLink.generate()
    private val name = "org.test.game"
    private val example = SharedBalance(child, lease, 30_000, 120_000, 2, 200_000)

    @Test fun peerTimeAdvancesDuringLocalPauseAndOnlyFromTheRelaysSample() {
        val group = example.copy(remaining = 70_000, peers = listOf(20_000, 5_000))
        val meter = SharedMeter(group)
        meter.tick(1000, 1000, false)
        meter.tick(3500, 3500, true)
        assertEquals(90_000L, meter.balance!!.estimatedRemaining)
        assertEquals(0L, meter.billed)
        meter.tick(5500, 5500, true)
        meter.accept(group, 0, 5500, transit = 250)
        assertEquals(28_000L, meter.balance!!.credit)
        assertEquals(listOf(19_750L, 4_750L), meter.balance!!.peers)
        meter.tick(6500, 6500, false)
        assertEquals(27_000L, meter.request().getLong("unused"))
    }

    @Test fun simultaneousScreensReduceTheDisplayButCannotSpendEachOthersCredit() {
        val group = example.copy(remaining = 70_000, peers = listOf(20_000, 5_000))
        val meter = SharedMeter(group)
        meter.tick(1000, 1000, true)
        meter.tick(11000, 11000, true)
        val budget = TimeBudget(shared = meter.balance)
        assertEquals(70_000L, budget.displayRemaining)
        assertEquals(20_000L, budget.remaining)
        assertEquals(20_000L, meter.request().getLong("unused"))
        val waiting = TimeBudget(shared = group.copy(remaining = 0, credit = 0))
        assertEquals(25_000L, waiting.displayRemaining)
        assertTrue(waiting.locked)
        assertEquals(0L, waiting.remaining)
        assertEquals(0L, waiting.shared!!.spend(30_000).estimatedRemaining)
        assertThrows(IllegalArgumentException::class.java) { group.copy(peers = listOf(30_001)) }
    }

    @Test fun profileCreditWaitsForKioskReleaseAndPausesDuringParentLogin() {
        val meter = SharedMeter(SharedBalance(child))
        val keypad = TimeBudget(needsProfile = true)
        meter.tick(0, 0, keypad.needsLease, accessReady = false)
        assertFalse(meter.request().getBoolean("active"))

        // The parent-approved plan requires a reservation before leaving the kiosk.
        meter.tick(60_000, 60_000, true, accessReady = false)
        assertTrue(meter.request().getBoolean("active"))
        meter.accept(example, 0, 63_000)
        meter.settle(70_000, 70_000)
        meter.tick(75_000, 75_000, true)
        assertEquals(0L, meter.billed)
        assertEquals(example, meter.balance)

        // The password screen returns the unused credit, even on a failed password.
        meter.tick(80_000, 80_000, false)
        val pause = meter.request()
        assertFalse(pause.getBoolean("active"))
        assertEquals(25_000L, pause.getLong("unused"))
        meter.tick(125_000, 125_000, false)
        assertEquals(5_000L, meter.billed)
        meter.tick(126_000, 126_000, true)
        meter.accept(example.copy(remaining = 115_000), meter.billed, 127_000)
        meter.tick(128_000, 128_000, true)
        assertEquals(6_000L, meter.billed)
        assertEquals(114_000L, meter.balance!!.remaining)
    }

    @Test fun reservationChargesDuringNetworkAndNeverSpendsRefundTwice() {
        val meter = SharedMeter(example)
        meter.tick(1000, 1000, true)
        meter.tick(6000, 6000, true)
        assertEquals(25000, meter.request().getInt("unused"))
        val before = meter.billed
        meter.tick(8000, 8000, false)
        meter.accept(example.copy(remaining = 115_000), before, 9000)
        assertEquals(113000L, meter.balance!!.remaining)
        assertEquals(28000, meter.request().getInt("unused"))
        meter.tick(10000, 10000, true)
        assertEquals(0L, meter.balance!!.credit)
        assertTrue(TimeBudget(shared = meter.balance).locked)
    }

    @Test fun noLocalFallbackOnTimeoutOrNewDayAndParentalBlockAlwaysWins() {
        val meter = SharedMeter(example)
        meter.tick(1000, 1000, true)
        meter.tick(41000, 41000, true)
        val stopped = TimeBudget(TimeRules(bonusMinutes = 5), shared = meter.balance)
        assertTrue(stopped.locked)
        assertFalse(stopped.canEarn)
        assertEquals(90000L, stopped.displayRemaining)
        assertTrue(TimeBudget(shared = example, access = DeviceAccess(10, true)).locked)
        meter.tick(200000, 200000, true)
        assertEquals(SharedBalance(child), meter.balance)
        assertTrue(TimeBudget(shared = meter.balance).locked)
    }

    @Test fun inventoryOnlyReplacesCompleteSnapshotsIncludingLongLabels() {
        val apps = List(133) { mapOf("packageName" to "org.test.a$it", "label" to "É".repeat(60),
            "system" to (it == 0), "blocked" to (it == 87)) }
        val pages = link.inventoryPages(apps)
        assertTrue(pages.size > 2)
        assertTrue(pages.all { it.length <= 8192 })
        assertNull(link.readInventory(pages.dropLast(1)))
        assertNull(link.readInventory(pages.take(1) + link.inventoryPages(apps).drop(1)))
        assertEquals(apps, link.readInventory(pages.reversed()))
        assertEquals(emptyList<Any>(), link.readInventory(link.inventoryPages(emptyList())))
    }

    @Test fun playListingCannotAuthorizeFileOrOtherDevice() {
        val play = RemoteInstall(id, name, 10000, null, null)
        val token = link.installCommand(play)
        assertEquals(play, link.readInstallCommand(token, 10001))
        assertEquals(PlayStore.digest(name), play.listing().digest)
        assertThrows(IllegalArgumentException::class.java) { FamilyLink.generate().readInstallCommand(token, 10001) }
        assertThrows(IllegalArgumentException::class.java) { link.readInstallCommand(token, 900_000_000) }
        assertThrows(IllegalArgumentException::class.java) { play.copy(url = "https://example.org/a.apk") }
        assertThrows(IllegalArgumentException::class.java) { play.copy(name = "org.familly.mdm") }
        assertThrows(IllegalArgumentException::class.java) { play.copy(digest = "f".repeat(64), url = "http://example.org/a.apk") }
        val queue = PlayRequests(folder.root)
        queue.withdraw(name, 10001)
        assertFalse(queue.mayInstall(name, play.issued))
        assertTrue(queue.mayInstall(name, 10002))
    }

    @Test fun fileMustMatchParentsDigest() {
        val data = "example".toByteArray()
        val server = UpdateServer("https://example.org") { url -> object : HttpsURLConnection(url) {
            override fun connect() = Unit
            override fun disconnect() = Unit
            override fun usingProxy() = false
            override fun getResponseCode() = 200
            override fun getInputStream() = data.inputStream()
            override fun getContentLengthLong() = data.size.toLong()
            override fun getCipherSuite() = "stub"
            override fun getLocalCertificates(): Array<Certificate>? = null
            override fun getServerCertificates() = emptyArray<Certificate>()
        } }
        val file = RemoteInstall(id, name, 10000, "https://example.org/a.apk",
            java.security.MessageDigest.getInstance("SHA-256").digest(data).updateHex())
        assertEquals(file, link.readInstallCommand(link.installCommand(file), 10001))
        assertThrows(IllegalArgumentException::class.java) { file.listing() }
        assertArrayEquals(data, file.download(folder.root, server).readBytes())
        assertThrows(IllegalArgumentException::class.java) {
            file.copy(digest = "1".repeat(64)).download(folder.root, server)
        }
    }
}
