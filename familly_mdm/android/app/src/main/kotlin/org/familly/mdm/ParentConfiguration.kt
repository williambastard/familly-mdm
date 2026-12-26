package org.familly.mdm

/** A local, in-memory exception to the kiosk. Never change the child's saved access or quota. */
internal class ParentConfiguration(
    private val startedAt: Long, private val access: DeviceAccess, val googleSetup: Boolean = false,
) {
    companion object {
        const val DURATION_MS = 5 * 60_000L
    }

    fun remaining(now: Long, interactive: Boolean, current: DeviceAccess): Long {
        if (!interactive || now < startedAt || (current.blocked && current != access)) return 0L
        return (DURATION_MS - (now - startedAt)).coerceAtLeast(0L)
    }
}
