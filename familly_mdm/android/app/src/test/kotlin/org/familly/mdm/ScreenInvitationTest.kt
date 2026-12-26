package org.familly.mdm

import org.junit.Assert.*
import org.junit.Test

class ScreenInvitationTest {
    private val child = FamilyLink.generate()
    private val parent = FamilyLink.parse(child.code)
    private val now = 1_800_000_000_000L

    @Test fun onlyAnUnexpiredInvitationFromThisPairCanBeDisplayed() {
        val (id, message) = parent.screenInvitation(now)
        assertEquals(ScreenInvitation(id, now), child.readScreenInvitation(message, now))
        assertEquals(id, child.readScreenInvitation(message, now + 119_999).id)
        assertThrows(IllegalArgumentException::class.java) { child.readScreenInvitation(message, now + 120_000) }
        assertThrows(IllegalArgumentException::class.java) { child.readScreenInvitation(message, now - 5_001) }
        assertThrows(IllegalArgumentException::class.java) { FamilyLink.generate().readScreenInvitation(message, now) }
        assertThrows(IllegalArgumentException::class.java) { child.readChildMessage(message, now) }
        assertThrows(IllegalArgumentException::class.java) {
            child.readScreenInvitation(parent.childMessage("Partager mon écran", now).second, now)
        }
    }

    @Test fun repliesAreBoundToOneInvitationAndOnePair() {
        val (id, invite) = parent.screenInvitation(now)
        val (next, _) = parent.screenInvitation(now)
        assertNotEquals(id, next)
        val accepted = child.screenReply(id, true)
        val denied = child.screenReply(next, false)
        val messages = listOf(invite, "invalid", denied, accepted)
        assertEquals(true, parent.screenReplyFor(messages, id))
        assertEquals(false, parent.screenReplyFor(messages, next))
        assertNull(parent.screenReplyFor(listOf(accepted), next))
        assertNull(FamilyLink.generate().screenReplyFor(messages, id))
        assertThrows(IllegalArgumentException::class.java) { child.readScreenInvitation(accepted, now) }
    }
}
