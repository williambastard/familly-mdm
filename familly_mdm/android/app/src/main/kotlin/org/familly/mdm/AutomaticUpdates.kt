package org.familly.mdm

/** Separate revision so changing a time budget (including a group edit) never
 * changes another phone's update policy. Version zero is the install default. */
internal data class AutomaticUpdates(val version: Long = 0, val allowed: Boolean = true, val aptoide: Boolean = false) {
    init {
        require(version in 0..8_640_000_000_000_000L && (version > 0 || allowed && !aptoide))
    }

    fun next(allowed: Boolean, now: Long = System.currentTimeMillis()) =
        copy(version = maxOf(now, version + 1), allowed = allowed)

    fun withAptoide(enabled: Boolean, now: Long = System.currentTimeMillis()) =
        next(allowed, now).copy(aptoide = enabled)

    fun permitsStoreUpdates(protected: Boolean, interactive: Boolean, charging: Boolean) =
        allowed && protected && !interactive && charging

    fun permitsApk(current: UpdateIdentity?, candidate: UpdateIdentity): Boolean =
        allowed && current != null && current.name == candidate.name &&
            current.version < candidate.version && current.signers.isNotEmpty() &&
            current.signers == candidate.signers

    companion object {
        const val MESSAGE_ID = "ad000000000000000000000000000001"
    }
}

internal data class UpdateIdentity(val name: String, val version: Long, val signers: Set<String>)
