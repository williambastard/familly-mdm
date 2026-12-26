package org.familly.mdm

/** Separate revision so changing a time budget (including a group edit) never
 * changes another phone's update policy. Version zero is the install default. */
internal data class AutomaticUpdates(val version: Long = 0, val allowed: Boolean = true) {
    init {
        require(version in 0..8_640_000_000_000_000L && (version > 0 || allowed))
    }

    fun next(allowed: Boolean, now: Long = System.currentTimeMillis()) =
        AutomaticUpdates(maxOf(now, version + 1), allowed)

    fun permitsStoreUpdates(protected: Boolean, interactive: Boolean, charging: Boolean) =
        allowed && protected && !interactive && charging

    companion object {
        const val MESSAGE_ID = "ad000000000000000000000000000001"
    }
}
