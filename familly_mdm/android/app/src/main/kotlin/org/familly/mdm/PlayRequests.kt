package org.familly.mdm

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** Persist the listing and decision, never the application binary. */
internal class PlayRequests(private val directory: File) {
    constructor(context: Context) : this(File(context.noBackupFilesDir, "requests"))

    private companion object {
        const val REMOVED = "Application désinstallée. Demande un nouvel accord pour la réinstaller."
        val terminal = setOf("denied", "failed", "installed", "approved", "withdrawn")
        val revocable = setOf("pending", "approved", "installed")
        val indexLock = Any()
    }

    private val index = File(directory, "requests.json")

    // Keep revocations outside the bounded history, but commit both in one rename.
    private class Snapshot(val rows: List<Map<String, Any>>, val withdrawals: JSONObject) {
        fun revoked(name: String, id: String, issued: Long) =
            withdrawals.has("id:$id") || issued <= withdrawals.optLong("through:$name", -1L)
    }

    private fun Map<String, Any>.withdrawn(message: String) = this - "playUntil" - "playFor" + mapOf(
        "status" to "withdrawn", "withdrawn" to "true", "message" to message,
    )

    fun list(): List<Map<String, Any>> = synchronized(indexLock) { load().rows }

    // A group catalog may precede this device. A pending request, refusal or
    // uninstall on this device still takes priority, even after history cleanup.
    fun mayInstall(name: String, issued: Long): Boolean = synchronized(indexLock) {
        val state = load()
        val latest = state.rows.firstOrNull { it["packageName"] == name }
        issued > state.withdrawals.optLong("through:$name", -1L) &&
            (latest == null || latest["status"] in terminal && (latest["createdAt"] as Long) < issued)
    }

    fun allowsSync(name: String): Boolean = synchronized(indexLock) {
        val state = load()
        val row = state.rows.firstOrNull { it["packageName"] == name }
        when {
            !syncablePackage(name) || row?.get("delivery") != null -> false
            row == null -> !state.withdrawals.has("through:$name") && !state.withdrawals.has("denied:$name")
            else -> row["status"] in setOf("approved", "installed") && row["withdrawn"] != "true" &&
                row["sha256"] == PlayStore.digest(name) &&
                !state.revoked(name, row["id"] as String, row["createdAt"] as Long)
        }
    }

    private fun load(): Snapshot {
        if (!index.exists()) return Snapshot(emptyList(), JSONObject())
        val text = index.readText().trimStart()
        // Existing installations stored just the array of requests.
        val state = if (text.startsWith("[")) null else JSONObject(text)
        val rows = state?.getJSONArray("requests") ?: JSONArray(text)
        val withdrawals = state?.getJSONObject("withdrawals") ?: JSONObject()
        val requests = List(rows.length()) { i ->
            val row = rows.getJSONObject(i)
            val request = row.keys().asSequence().associateWith { key ->
                if (key == "size" || key == "createdAt") row.getLong(key) else row.getString(key)
            }
            // Older versions only flagged removed approvals. Their request date
            // is the latest lower bound we have for the uninstall.
            if (state == null && request["withdrawn"] == "true" && request["status"] in revocable &&
                request["delivery"] == null && request["packageName"] !in GoogleSupervision.packages) {
                val key = "through:${request["packageName"]}"
                withdrawals.put(key, maxOf(row.getLong("createdAt"), withdrawals.optLong(key, -1L)))
                request.withdrawn(REMOVED)
            } else request
        }
        // File requests from older versions must never be published, granted or
        // block a new request for the same package after an upgrade.
        val listings = requests.filter { row ->
            val name = row["packageName"] as? String ?: return@filter false
            row["source"] == "play" && row["apkOrigin"] == null &&
                (PlayStore.validPackage(name) || name.isEmpty() && row["delivery"] == null &&
                    row["status"] in setOf("pending", "denied") && row["sha256"] == PlayStore.digest(""))
        }
        return Snapshot(listings, withdrawals)
    }

    private fun Snapshot.save(rows: List<Map<String, Any>>) {
        val temp = File(directory, "requests.tmp")
        val data = JSONArray(rows)
        val text = if (withdrawals.length() == 0) data.toString() else
            JSONObject().put("requests", data).put("withdrawals", withdrawals).toString()
        temp.outputStream().use {
            it.write(text.toByteArray())
            it.fd.sync()
        }
        check(temp.renameTo(index)) { "Impossible d’enregistrer la demande." }
    }

    private fun playRequest(name: String) = mapOf(
        "source" to "play", "id" to UUID.randomUUID().toString(),
        "packageName" to name, "status" to "pending", "createdAt" to System.currentTimeMillis(),
        "label" to if (name.isEmpty()) "Application non identifiée" else "Google Play",
        "sha256" to PlayStore.digest(name), "size" to 0L, "version" to "", "signerSha256" to "",
    )

    // A group approval is already decided. It must never become an outgoing
    // request, or turn a local APK or a later request into an approved one.
    fun acceptGroup(listing: GroupListing): Boolean = synchronized(indexLock) {
        require(listing.store == "play")
        val state = load()
        if (listing.target == null && state.revoked(listing.name, listing.id, listing.issued)) return false
        val rows = state.rows
        if (rows.any { it["id"] == listing.id }) return false
        val latest = rows.firstOrNull { it["packageName"] == listing.name }
        if (latest != null && (latest["status"] !in terminal ||
            latest["createdAt"] as Long >= listing.issued)) return false
        check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        val row = listing.row() + mapOf("status" to "approved", "message" to "Accord reçu pour tes appareils.")
        state.withdrawals.remove("denied:${listing.name}")
        state.saveHistory(listOf(row) + rows)
        true
    }

    private fun Snapshot.saveHistory(rows: List<Map<String, Any>>) {
        var historyCount = 0
        save(rows.filter { it["status"] !in terminal || ++historyCount <= 50 })
    }

    // A label-only tap is a notification, never an installable listing. It has
    // its own ID so a later share cannot inherit a decision on the notification.
    fun reportUnidentifiedClick() = enqueue("", null)

    fun submitPlay(name: String, target: String? = null) {
        require(PlayStore.validPackage(name)) { "Fiche Google Play invalide." }
        require(target == null || FamilyLink.validManagedPackage(name) && target.matches(Regex("[0-9a-f]{64}"))) {
            "Cette application ne peut pas être demandée."
        }
        enqueue(name, target)
    }

    private fun enqueue(name: String, target: String?) = synchronized(indexLock) {
        check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        val state = load()
        val rows = state.rows
        val active = rows.filter { it["status"] !in terminal }
        require(active.none { it["packageName"] == name }) {
            "Une demande est déjà en cours pour cette application."
        }
        // The single unidentifiable notification cannot take the last place
        // needed to send the exact listing from the Play Store share sheet.
        check(name.isEmpty() || active.count { it["packageName"] != "" } < 8) {
            "Traitez les demandes en attente avant d’en ajouter d’autres."
        }
        val request = playRequest(name)
        val row = if (target == null) request else request +
            mapOf("delivery" to FamilyLink.MANAGED_PLAY, "managedTarget" to target)
        state.save(listOf(row) + rows)
    }

    fun transition(id: String, from: String, to: String, message: String = ""): Boolean =
        synchronized(indexLock) {
            val state = load()
            val rows = state.rows.toMutableList()
            val position = rows.indexOfFirst { it["id"] == id && it["status"] == from }
            if (position == -1) return false
            val row = rows[position]
            if (row["withdrawn"] == "true") return false
            val valid = when (from) {
                "pending" -> to == "denied" || to == "approved" &&
                    PlayStore.validPackage(row["packageName"] as String) &&
                    row["sha256"] == PlayStore.digest(row["packageName"] as String)
                "approved" -> to == "installed" || row["delivery"] == FamilyLink.MANAGED_PLAY && to == "failed"
                else -> false
            }
            if (!valid) return false
            val name = row["packageName"] as String
            if (to == "denied" && name.isNotEmpty()) state.withdrawals.put("denied:$name", true)
            if (to == "approved") state.withdrawals.remove("denied:$name")
            val updated = if (to == "installed") row - "playUntil" - "playFor" else row
            rows[position] = updated + mapOf("status" to to, "message" to message.take(240))
            state.saveHistory(rows)
            true
        }

    // Keep the first deadline on the approved row, including after leaving Play.
    // Returning to the listing must never grant another five minutes.
    fun startPlayWindow(id: String, deadline: String, version: String) = synchronized(indexLock) {
        val state = load()
        val rows = state.rows.toMutableList()
        val index = rows.indexOfFirst { it["id"] == id }
        check(index >= 0)
        val row = rows[index]
        check(row["status"] in setOf("approved", "installed") && row["source"] == "play" && row["delivery"] == null &&
            row["withdrawn"] != "true" &&
            rows.take(index).none { it["packageName"] == row["packageName"] })
        if (row["playUntil"] == null || row["playFor"] != null && row["playFor"] != version) {
            rows[index] = row + mapOf("playUntil" to deadline, "playFor" to version)
            state.save(rows)
        } else check(row["playUntil"] == deadline)
    }

    // A local uninstall invalidates earlier requests even if the group approval
    // has not yet arrived. A delayed uninstall must not revoke a newer request.
    fun withdraw(name: String, through: Long = System.currentTimeMillis()) = synchronized(indexLock) {
        if (name.isBlank() || name in GoogleSupervision.packages) return@synchronized
        val state = load()
        val key = "through:$name"
        if (through <= state.withdrawals.optLong(key, -1L)) return@synchronized
        state.withdrawals.put(key, through)
        val updated = state.rows.map { row ->
            if (row["packageName"] == name && row["delivery"] == null && row["status"] in revocable &&
                row["createdAt"] as Long <= through) row.withdrawn(REMOVED) else row
        }
        check(directory.isDirectory || directory.mkdirs())
        state.saveHistory(updated)
    }

    fun clearHistory(through: Long = Long.MAX_VALUE) = synchronized(indexLock) {
        if (index.exists()) {
            val state = load()
            state.save(state.rows.filter { it["status"] !in terminal || (it["createdAt"] as Long) > through })
        }
    }
}
