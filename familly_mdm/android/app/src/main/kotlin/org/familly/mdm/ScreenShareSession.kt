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

/** One capture/upload at a time. Never queue another frame behind a slow network. */
internal class ScreenPacing {
    var quality = 68
        private set

    fun uploaded(bytes: Int, elapsedMs: Long) {
        // Avoid reacting to the latency of a tiny update on an otherwise still screen.
        quality = when {
            elapsedMs > 95 && bytes > 24 * 1024 -> maxOf(36, quality - 8)
            elapsedMs <= 55 || bytes < 12 * 1024 -> minOf(68, quality + 2)
            else -> quality
        }
    }

    fun delay(elapsedMs: Long, attached: Boolean): Long =
        ((if (attached) 50L else 500L) - elapsedMs).coerceAtLeast(0L)
}
