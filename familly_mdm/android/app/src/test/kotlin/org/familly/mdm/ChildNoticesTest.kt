package org.familly.mdm

import javax.crypto.KeyGenerator
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ChildNoticesTest {
    @get:Rule val folder = TemporaryFolder()
    private val child = FamilyLink.generate()
    private val parent = FamilyLink.parse(child.code)
    private val now = 1_800_000_000_000L

    @Test fun onlyRecentMessagesFromThePairedPhoneAreAccepted() {
        val (id, token) = parent.childMessage("  À table ! 🍽️\nOn t’attend.  ", now)
        assertTrue(id.matches(Regex("[0-9a-f]{12}0[0-9a-f]{19}")))
        assertFalse(token.contains("table"))
        val notice = child.readChildMessage(token, now)
        assertEquals(id, notice.id)
        assertEquals("À table ! 🍽️\nOn t’attend.", notice.text)
        assertThrows(IllegalArgumentException::class.java) { child.readChildMessage(token, now + ChildNotice.DAY + 1) }
        assertThrows(IllegalArgumentException::class.java) { child.readChildMessage(token, now - 300_001) }
        assertThrows(IllegalArgumentException::class.java) { FamilyLink.generate().readChildMessage(token, now) }
        assertThrows(IllegalArgumentException::class.java) { child.readChildMessage(parent.request(notice.row()), now) }
        assertThrows(IllegalArgumentException::class.java) { child.readAnswer(token, emptyList(), now) }
        assertThrows(IllegalArgumentException::class.java) { parent.childMessage("  \n ") }
        assertThrows(IllegalArgumentException::class.java) { parent.childMessage("a\u0000b") }
        assertThrows(IllegalArgumentException::class.java) { parent.childMessage("🙂".repeat(281)) }
        assertEquals("🙂".repeat(280), child.readChildMessage(parent.childMessage("🙂".repeat(280)).second).text)
    }

    @Test fun noticesSurviveRestartAndAreNotRedisplayedAfterReading() {
        val file = folder.root.resolve("notices.bin")
        val key = KeyGenerator.getInstance("AES").generateKey()
        fun open() = ChildNotices(FamilyStorage(file) { key })
        val latest = child.readChildMessage(parent.childMessage("On arrive").second)
        val old = latest.copy(id = "b", issued = latest.issued - 1000)
        assertEquals(listOf(latest, old), open().receive(listOf(old, latest, latest)))
        assertFalse(String(file.readBytes()).contains(latest.text))
        open().markRead(listOf(old.id))
        assertTrue(open().receive(listOf(old, latest)).isEmpty())
        assertEquals(listOf(latest, old.copy(read = true)), open().list())
        val many = (1..40).map { old.copy(id = "c$it", issued = latest.issued + it) }
        assertEquals(32, open().receive(many).size)
        assertTrue(open().receive(listOf(old)).isEmpty())
        assertTrue(open().list(latest.issued + ChildNotice.DAY + 41).isEmpty())
        assertFalse(file.exists())
    }

    @Test fun onlyUnreadParentMessagesAppearOverOtherAppsAndAfterUnlock() {
        val file = folder.root.resolve("notices.bin")
        val key = KeyGenerator.getInstance("AES").generateKey()
        fun open() = ChildNotices(FamilyStorage(file) { key })
        val first = child.readChildMessage(parent.childMessage("À table").second)
        val second = first.copy(id = "second", issued = first.issued + 1000, text = "On t’attend")
        val decision = first.copy(id = "app", kind = "approved")
        open().receive(listOf(first, decision, second, first))
        assertEquals(listOf(second, first), open().unreadMessages())
        assertEquals(listOf(second), open().unreadMessages(first.issued + ChildNotice.DAY + 1))
        open().markRead(open().unreadMessages().map { it.id })
        assertTrue(open().unreadMessages().isEmpty())
        assertEquals(listOf(decision), open().list().filterNot { it.read })
        assertTrue(open().receive(listOf(first, second)).isEmpty())
    }

    @Test fun deferredAndUnknownDecisionsDoNotRaiseAlerts() {
        val row = mapOf("id" to "a", "label" to "Dessin")
        assertNull(ChildNotice.decision(row + ("status" to "pending")))
        assertEquals("approved", ChildNotice.decision(row + ("status" to "installing"))?.kind)
        assertEquals("denied", ChildNotice.decision(row + ("status" to "denied"))?.kind)
        assertEquals("failed", ChildNotice.decision(row + ("status" to "failed"))?.kind)
    }
}
