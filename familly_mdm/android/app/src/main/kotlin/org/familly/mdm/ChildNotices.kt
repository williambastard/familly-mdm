package org.familly.mdm

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

internal data class ChildNotice(
    val id: String, val issued: Long, val text: String, val kind: String, val read: Boolean = false,
) {
    companion object {
        const val DAY = 86_400_000L
        fun message(id: String, issued: Long, input: String, now: Long): ChildNotice {
            val text = input.trim()
            require(id.matches(Regex("[0-9a-f]{32}")) && issued in (now - DAY)..(now + 300_000))
            require(text.codePointCount(0, text.length) in 1..280 &&
                text.none { it.isISOControl() && it != '\n' }) { "Écrivez un message de 1 à 280 caractères." }
            return ChildNotice(id, issued, text, "message")
        }

        fun decision(row: Map<String, Any>): ChildNotice? {
            val kind = when (row["status"]) {
                "denied" -> "denied"
                "installed", "installing", "approved" -> "approved"
                "failed" -> "failed"
                else -> return null
            }
            val label = if (row["source"] == "play") (row["packageName"] as String).ifBlank { "Google Play" }
                else row["label"] as String
            return ChildNotice(row["id"] as String, System.currentTimeMillis(), label.take(280), kind)
        }
    }

    val title get() = when (kind) {
        "approved" -> "Demande acceptée"
        "denied" -> "Demande refusée"
        "failed" -> "Installation impossible"
        else -> "Message de ton parent"
    }

    fun row() = mapOf("id" to id, "issued" to issued, "text" to text, "kind" to kind, "read" to read)
}

/** All writes run on MainActivity.worker. Keep read IDs until expiry to suppress relay retries. */
internal class ChildNotices(private val storage: FamilyStorage) {
    constructor(context: Context) : this(FamilyStorage(context, notices = true))

    private fun load(now: Long): List<ChildNotice> {
        val array = JSONArray(storage.read() ?: "[]")
        return (0 until array.length()).map { index ->
            val item = array.getJSONObject(index)
            ChildNotice(item.getString("id"), item.getLong("issued"), item.getString("text"),
                item.getString("kind"), item.getBoolean("read"))
        }.filter { it.issued >= now - ChildNotice.DAY }
    }

    private fun save(items: List<ChildNotice>) {
        storage.write(if (items.isEmpty()) "" else JSONArray(items.map { JSONObject(it.row()) }).toString())
    }

    fun list(now: Long = System.currentTimeMillis()): List<ChildNotice> = load(now).also {
        if (it.isEmpty() && storage.enrolled) save(it)
    }

    // FamilyStorage replaces its file atomically. A dialog can read a snapshot
    // independently, without queuing behind the rest of the relay exchange.
    fun unreadMessages(now: Long = System.currentTimeMillis()) =
        load(now).filter { !it.read && it.kind == "message" }

    fun receive(incoming: List<ChildNotice>, now: Long = System.currentTimeMillis()): List<ChildNotice> {
        if (incoming.isEmpty()) return emptyList()
        val previous = load(now)
        val next = (previous + incoming).distinctBy { it.id }.sortedByDescending { it.issued }.take(32)
        if (next == previous) return emptyList()
        save(next)
        return next.filter { notice -> previous.none { it.id == notice.id } }
    }

    fun markRead(ids: List<String>) {
        val notices = list()
        val next = notices.map { if (it.id in ids) it.copy(read = true) else it }
        if (notices != next) save(next)
    }

    fun clear() = storage.write("")
}
