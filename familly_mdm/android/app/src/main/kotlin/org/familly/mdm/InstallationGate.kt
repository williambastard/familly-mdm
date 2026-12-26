package org.familly.mdm

/**
 * Google setup is published by the service before it opens Play. Keep installers
 * out until it ends, and refuse setup if an installer has already claimed work.
 * Never hold a monitor while verifying or streaming a large APK.
 */
internal class InstallationGate(private val googleSetup: () -> Boolean) {
    private var running = 0

    val busy: Boolean get() = synchronized(this) { running > 0 }

    fun tryInstall(action: () -> Unit): Boolean {
        synchronized(this) {
            if (googleSetup()) return false
            running++
        }
        try {
            action()
            return true
        } finally {
            synchronized(this) { running-- }
        }
    }
}
