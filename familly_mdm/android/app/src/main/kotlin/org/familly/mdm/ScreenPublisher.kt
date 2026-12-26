package org.familly.mdm

import android.content.Context

/** One local consent is valid only for the current association and relay. */
internal class ScreenPublisher(private val context: Context, private val isCurrent: () -> Boolean) {
    companion object {
        fun eligible(context: Context): Boolean {
            val role = context.getSharedPreferences("device", Context.MODE_PRIVATE)
            if (!AdminAuth(context).configured || role.getBoolean("parent", false) ||
                MainActivity.foreground?.parentSession == true || !ScreenTime.interactive(context) ||
                ScreenTime.allowedDuringTimeout(context) != null) return false
            val remote = RemoteApprovals(context)
            return remote.linked && remote.relay.configured
        }
    }

    private val remote = RemoteApprovals(context)
    private val link = remote.local()
    private val server = remote.relay.server

    fun checkAccess() {
        check(isCurrent() && eligible(context) && remote.local().channel == link.channel && remote.relay.server == server)
    }

    fun hasViewer() = remote.relay.hasScreenViewer(link.channel, server, link.relayCredential)

    fun send(jpeg: ByteArray, capturedAt: Long) {
        checkAccess()
        val frame = link.screenFrame(jpeg, capturedAt)
        check(isCurrent())
        remote.relay.putScreen(link.channel, frame, server, link.relayCredential)
    }

    fun close() {
        remote.relay.clearScreen(link.channel, server, link.relayCredential)
    }
}
