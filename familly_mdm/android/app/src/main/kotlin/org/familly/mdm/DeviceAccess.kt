package org.familly.mdm

/** Separate from daily limits, installation rules and individual app suspensions. */
internal data class DeviceAccess(val version: Long = 0, val blocked: Boolean = false) {
    init {
        require(version in 0..8_640_000_000_000_000L && (version > 0 || !blocked))
    }

    fun next(blocked: Boolean, now: Long = System.currentTimeMillis()) =
        DeviceAccess(maxOf(now, version + 1), blocked)

    companion object {
        // One replaceable entry per mailbox, even after many block/release cycles.
        const val MESSAGE_ID = "ac000000000000000000000000000001"
    }
}
