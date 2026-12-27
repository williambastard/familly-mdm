package org.familly.mdm

import android.content.Context

/** A decision changes access to a listing. Only the child can launch the store. */
internal class PlayDecisions(private val context: Context) {
    private val queue = PlayRequests(context)

    fun decide(id: String, approve: Boolean) {
        val status = if (approve) "approved" else "denied"
        check(queue.transition(id, "pending", status)) { "Demande déjà traitée ou fiche invalide." }
        notifyChild(id)
    }

    private fun notifyChild(id: String) {
        runCatching {
            val row = queue.list().first { it["id"] == id }
            ChildNotice.decision(row)?.let { ChildAlerts.receive(context, listOf(it)) }
        }
    }

    internal fun approveGroup(listing: GroupListing) {
        val consumed = context.getSharedPreferences("group_approvals", Context.MODE_PRIVATE)
        if (consumed.contains(listing.id)) return
        require(listing.target == ManagedPlay.target(context))
        queue.acceptGroup(listing)
        // History can be cleared before the relay expires the decision.
        val edit = consumed.edit()
        val cutoff = System.currentTimeMillis() - 7 * ChildNotice.DAY
        consumed.all.forEach { (id, issued) -> if (issued is Long && issued < cutoff) edit.remove(id) }
        check(edit.putLong(listing.id, listing.issued).commit())
        notifyChild(listing.id)
    }
}
