package org.familly.mdm

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import org.json.JSONObject
import java.io.File
import java.net.URI
import java.security.DigestOutputStream
import java.security.MessageDigest

/** A Play listing and a parent-pinned file are distinct authorizations. */
internal data class RemoteInstall(
    val id: String, val name: String, val issued: Long, val url: String?, val digest: String?,
) {
    init {
        require(FamilyLink.managedRequestId.matches(id) && syncablePackage(name))
        require((url == null) == (digest == null))
        if (url != null) {
            require(url.length <= 2048 && digest!!.matches(Regex("[0-9a-f]{64}")))
            val uri = URI(url)
            require(uri.scheme == "https" && !uri.host.isNullOrBlank() &&
                uri.rawUserInfo == null && uri.rawFragment == null && uri.port in listOf(-1, 443) &&
                uri.rawPath.startsWith("/") && !url.contains(".."))
        }
    }

    val slot get() = id.replace("-", "").replaceRange(12, 13, "0")

    fun json() = JSONObject().put("id", id).put("packageName", name).put("issued", issued)
        .put("url", url).put("sha256", digest)

    fun listing(): GroupListing {
        require(url == null)
        return GroupListing(id, "play", name, PlayStore.digest(name), issued, null)
    }

    fun download(directory: File, server: UpdateServer): File {
        val uri = URI(requireNotNull(url))
        require(server.base == "https://${uri.rawAuthority}")
        check(directory.isDirectory || directory.mkdirs())
        val base = File(directory, "base.apk")
        val hash = MessageDigest.getInstance("SHA-256")
        val limit = minOf(512L * 1024 * 1024, directory.usableSpace / 3)
        DigestOutputStream(base.outputStream(), hash).use { output ->
            server.get(url.removePrefix(server.base), limit, output)
        }
        require(base.length() > 0 && hash.digest().updateHex() == digest)
        return base
    }

    fun run(context: Context, link: FamilyLink, server: String) {
        val state = AppSync.state(context)
        val remote = RemoteApprovals(context)
        val queue = PlayRequests(context)
        fun permitted() = remote.linked && remote.local().channel == link.channel &&
            remote.relay.configured && remote.relay.server == server && ScreenTime.managed(context) &&
            !ScreenTimeService.configuring && FamilyPolicy(context).enabled && !ManagedPlay.enabled(context) &&
            name !in state.getStringSet("blocked", null).orEmpty() &&
            ScreenTime.restrictApps(context, null)?.contains(name) != false &&
            issued in (System.currentTimeMillis() - 7 * ChildNotice.DAY)..(System.currentTimeMillis() + 300_000) &&
            queue.mayInstall(name, issued) && state.getLong("install:$name", 0) == issued
        if (!permitted()) return
        val installer = ArchiveInstaller(context)
        if (installer.installed(name) != null) return
        val directory = File(context.cacheDir, "parent-install")
        try {
            val uri = URI(requireNotNull(url))
            val apk = download(directory, UpdateServer("https://${uri.rawAuthority}"))
            val release = installer.parentFile(name, apk, issued)
            val result = Intent(context, AppSyncResultReceiver::class.java)
                .setData(Uri.fromParts("package", name, null)).putExtra("retry", "parent:$id")
            val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val callback = PendingIntent.getBroadcast(context, 0, result,
                mutable or PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_UPDATE_CURRENT)
            installer.install(release, callback.intentSender, ::permitted)
        } finally {
            directory.deleteRecursively()
        }
    }
}
