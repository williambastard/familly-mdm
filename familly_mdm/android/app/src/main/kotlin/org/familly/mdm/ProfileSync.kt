package org.familly.mdm

import org.json.JSONObject

/** Stored atomically with the local list. An edit stays pending until the
 * relay accepts it, including a deletion of the last profile. */
internal data class ProfileSync(
    val group: String,
    val scope: String,
    val grantVersion: Long,
    val version: Long,
    val pending: Boolean = false,
) {
    fun encode(): String = JSONObject().put("group", group).put("scope", scope)
        .put("grantVersion", grantVersion).put("version", version).put("pending", pending).toString()

    companion object {
        fun decode(json: String): ProfileSync {
            val saved = JSONObject(json)
            return ProfileSync(saved.getString("group"), saved.getString("scope"),
                saved.getLong("grantVersion"), saved.getLong("version"), saved.getBoolean("pending"))
        }

        fun current(grant: AppCatalogs, version: Long) =
            ProfileSync(grant.profileGroup, grant.scope, grant.version, version)
    }

    /** A key can rotate while the child stays the same. Never publish a
     * previous child's list to a newly assigned group, even after an offline edit. */
    fun reconcile(
        previous: ProfileSync?,
        local: ChildProfiles,
        read: () -> ChildProfiles,
        publish: () -> Unit,
    ): Pair<ProfileSync, ChildProfiles> {
        require(version >= 0)
        if (previous != null && previous.group.substringBefore(':') == group.substringBefore(':')) {
            require(grantVersion >= previous.grantVersion)
        }
        val known = previous?.takeIf { it.scope == scope }?.version ?: 0L
        val moved = previous != null && previous.group != group && previous.scope != scope
        require(version >= known)
        if (version > known) {
            val remote = read()
            // A successful write may have lost its HTTP response. Do not
            // interrupt an active session again when acknowledging that write.
            if (remote.revision == local.revision) return this to local
            return this to if (!moved && previous?.pending == true) {
                remote.rejected("Un autre appareil a modifié les profils. La liste du groupe a été conservée.")
            } else remote
        }
        if (moved) return this to ChildProfiles()
        // An empty new tablet must never erase the first device's list.
        // After key rotation, re-encrypt the list with the new group key.
        if (previous?.pending == true || version == 0L &&
            (local.children.isNotEmpty() || (previous?.version ?: 0) > 0)) {
            publish()
            return copy(version = version + 1) to local
        }
        return this to local
    }
}
