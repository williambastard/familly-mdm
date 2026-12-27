package org.familly.mdm

import java.io.IOException

// Only messages defined here or by the installer may be shown to a child.
// Exceptions from HTTP and the package manager can contain private paths.
internal class ArchiveIssue(val explanation: String) : IOException(explanation)

internal fun archiveHttpIssue(status: Int) = ArchiveIssue(when (status) {
    401, 403 -> "Le relais a refusé la sauvegarde. Vérifie l’association avec le parent."
    404 -> "La sauvegarde n’est plus disponible sur le relais. Nouvelle tentative prévue."
    413 -> "Le serveur refuse la taille du fichier envoyé."
    429 -> "Trop de transferts sur le relais. Familly réessaiera automatiquement."
    507 -> "Espace insuffisant sur le relais familial."
    else -> "Le relais ne peut pas transférer la sauvegarde (HTTP $status)."
})

// Only a signed group grant or a signed secondary decision may deliver a
// Play backup. The requesting device always uses the store, even on updates.
internal fun receivesPlayArchive(grant: org.json.JSONObject) =
    grant.optString("groupStore") == "play" || grant.opt("archiveReceiver") == true

// A group Play approval also allows a peer to supply the first verified Play
// installation made after that approval. Never seed from an unrelated old app.
internal fun canSupplyArchive(groupStore: String, hasArchive: Boolean, installedAt: Long, issued: Long) =
    groupStore.isEmpty() || hasArchive ||
        (groupStore == "play" && issued > 0 && installedAt >= issued)

// A package broadcast arriving during the initial GET must trigger a new
// inspection of Android, even if the previous inspection found no app.
internal class ArchiveWork {
    private val active = mutableSetOf<String>()
    private val dirty = mutableSetOf<String>()

    @Synchronized
    fun begin(id: String, changed: Boolean): Boolean {
        if (active.add(id)) return true
        if (changed) dirty.add(id)
        return false
    }

    @Synchronized
    fun finish(id: String): Boolean {
        active.remove(id)
        return dirty.remove(id)
    }
}
