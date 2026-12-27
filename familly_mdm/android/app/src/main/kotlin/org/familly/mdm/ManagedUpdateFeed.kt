package org.familly.mdm

import java.io.File
import java.net.URL
import java.security.DigestOutputStream
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection

internal data class ManagedPackage(
    val packageName: String,
    val versionCode: Long,
    val versionName: String,
    val certificateSha256: String,
    val debuggable: Boolean,
)

internal data class ManagedRelease(
    val target: ManagedPackage,
    val sizeBytes: Long,
    val sha256: String,
    val downloadUrl: String,
) {
    fun verifyArchive(actual: ManagedPackage) {
        require(actual == target) { "L’APK ne correspond pas à la mise à jour attendue." }
    }
}

/** Only the configured HTTPS server can supply bytes. Trust comes from the installed APK. */
internal class ManagedUpdateFeed(
    baseUrl: String,
    open: (URL) -> HttpsURLConnection = { it.openConnection() as HttpsURLConnection },
) {
    private val server = UpdateServer(baseUrl, open)

    fun check(current: ManagedPackage): ManagedRelease? {
        require(!current.debuggable)
        val parent = current.packageName == "org.familly.mdm.parent"
        val json = server.metadata(if (parent) "/version-parent.json" else "/version.json")
        require(json.get("packageName") == current.packageName)
        require(json.get("certificateSha256") == current.certificateSha256)
        val code = json.integer("versionCode")
        require(code in 1L..Int.MAX_VALUE.toLong())
        if (code <= current.versionCode) return null

        val name = json.get("versionName") as? String ?: error("Nom de version absent.")
        require(name.isNotBlank() && name.length <= 100 && name.none { it.isISOControl() })
        val size = json.integer("sizeBytes")
        require(size in 1L..200L * 1024 * 1024)
        val hash = json.get("sha256") as? String ?: error("Empreinte absente.")
        require(hash.matches(Regex("[0-9a-f]{64}")))
        val prefix = if (parent) "familly-parent" else "familly-mdm"
        val url = "${server.base}/$prefix-$code-${hash.take(12)}.apk"
        require(json.get("downloadUrl") == url)
        return ManagedRelease(current.copy(versionCode = code, versionName = name), size, hash, url)
    }

    fun download(release: ManagedRelease, apk: File) {
        val path = release.downloadUrl.removePrefix(server.base)
        val digest = MessageDigest.getInstance("SHA-256")
        DigestOutputStream(apk.outputStream(), digest).use { server.get(path, release.sizeBytes, it) }
        require(apk.length() == release.sizeBytes && digest.digest().updateHex() == release.sha256) {
            "Taille ou empreinte de la mise à jour incorrecte."
        }
    }
}
