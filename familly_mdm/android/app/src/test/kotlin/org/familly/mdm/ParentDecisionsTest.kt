package org.familly.mdm

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.UUID

class ParentDecisionsTest {
    private val child = FamilyLink.generate()
    private val parent = FamilyLink.parse(child.code)
    private val now = System.currentTimeMillis()
    private val request = mapOf(
        "id" to UUID.randomUUID().toString(), "channel" to child.channel, "status" to "pending",
        "source" to "play", "packageName" to "com.example.game",
        "sha256" to PlayStore.digest("com.example.game"),
    )
    private val winner = parent.answer(JSONObject(request), false)
    private val draft = parent.answer(JSONObject(request), true)

    @Test fun resolvesOpenRequestsAndUnsentDraftsButNeverConfirmedDecisions() {
        val unsent = request + mapOf("answer" to draft, "status" to "approved")
        for (row in listOf(request, unsent, unsent + ("sent" to false))) {
            val decision = parentDecisions(parent, listOf("invalid", winner, draft), listOf(row)).single()
            assertEquals(request["id"], decision.id)
            assertFalse(decision.approve)
            assertEquals(winner, decision.answer)
        }
        val confirmed = unsent + ("sent" to true)
        assertTrue(parentDecisions(parent, listOf(winner), listOf(confirmed)).isEmpty())
    }

    @Test fun skipsStaleUnrelatedAndInvalidAnswersWithoutHidingOtherRequests() {
        val second = request + ("id" to UUID.randomUUID().toString())
        val valid = parent.answer(JSONObject(second), true)
        val answers = listOf(
            parent.answer(JSONObject(request), false, now - 8 * 86_400_000L),
            parent.answer(JSONObject(request), true, now + 600_000L),
            parent.answer(JSONObject(request + ("sha256" to "f".repeat(64))), true),
            FamilyLink.generate().answer(JSONObject(request), false),
            child.request(request), valid,
        )
        val decision = parentDecisions(parent, answers, listOf(request, second)).single()
        assertEquals(second["id"], decision.id)
        assertTrue(decision.approve)
        assertTrue(parentDecisions(parent, listOf(winner),
            listOf(request + ("channel" to FamilyLink.generate().channel))).isEmpty())
    }

    @Test fun upgradesNeverRepublishApprovalsForFiles() {
        val row = JSONObject(request).put("status", "approved")
        assertTrue(maySendDecision(row))
        assertFalse(maySendDecision(row.put("apkOrigin", "old")))
        row.remove("apkOrigin")
        row.remove("source")
        assertFalse(maySendDecision(row))
        assertTrue(maySendDecision(row.put("status", "denied")))
    }

    @Test fun childRequestCannotDeclareItsOwnDecision() {
        val message = child.request(request + mapOf("sent" to true, "answer" to draft))
        val row = parent.readRequest(message)
        assertFalse(row.has("sent"))
        assertFalse(row.has("answer"))
    }

    @Test fun parentFindsLatestAuthenticatedPolicyRegardlessOfRelayOrder() {
        val rules = mapOf("org.example.one" to true, "org.example.two" to false)
        val answers = listOf(winner, parent.appPolicy(rules, now), parent.appPolicy(emptyMap(), now - 3L),
            FamilyLink.generate().appPolicy(emptyMap(), now + 5L))
        assertEquals(now to rules, latestPolicy(answers, parent::readAppPolicy))
        assertNull(latestPolicy(answers, parent::readDeviceSettings))
        assertNull(latestPolicy(emptyList(), parent::readAppPolicy))
    }
}
