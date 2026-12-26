package org.familly.mdm

/** One local choice. All times use elapsedRealtime, never the device wall clock. */
internal class ScreenShareSession(val untilLock: Boolean, startedAt: Long) {
    private val deadline = if (untilLock) null else startedAt + 120_000L

    fun remaining(now: Long): Long? = deadline?.let { (it - now).coerceAtLeast(0L) }
    fun expired(now: Long) = deadline != null && now >= deadline

    // Only the publishing worker queries the relay. The short mode also works with older relays.
    private var nextCheck = 0L
    private var watching = false

    fun shouldPublish(now: Long, hasViewer: () -> Boolean): Boolean {
        if (expired(now)) return false
        if (!untilLock) return true
        if (now >= nextCheck) {
            watching = hasViewer()
            nextCheck = now + 2_000L
        }
        return watching
    }
}
