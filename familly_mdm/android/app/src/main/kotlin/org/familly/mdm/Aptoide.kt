package org.familly.mdm

import android.content.Context
import android.os.Build
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import java.net.URLEncoder
import java.util.concurrent.Executors

/** The UI can select a release ID, never a download URL or an installer. */
internal data class AptoideRelease(
    val id: Long, val name: String, val label: String, val version: String,
    val code: Long, val size: Long, val path: String, val certificate: String,
) {
    fun row() = mapOf("id" to id, "packageName" to name, "label" to label,
        "version" to version, "code" to code, "size" to size)
}

internal object Aptoide {
    const val STORE = "cm.aptoide.pt"
    // The current signing certificate published at https://aptoide.com/.well-known/assetlinks.json.
    // The catalogue is not a source of trust for installation of the store itself.
    const val STORE_SIGNER = "73534d45c1345a4783c7eff2cf6038551ab5fdf09673f32c68c3b0864baa80e4"
    val network = Executors.newSingleThreadExecutor()
    private val catalog = UpdateServer("https://ws75.aptoide.com")
    private val pool = UpdateServer("https://pool.apk.aptoide.com")
    private val slug = Regex("[a-z0-9][a-z0-9-]{0,80}")
    private val path = Regex("/apps/[a-zA-Z0-9_+.-]+[.]apk")
    private val controls = Regex("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]")
    private val excluded = photoPackages + GoogleSupervision.packages + setOf(GoogleSupervision.SERVICES, PlayStore.STORE,
        "com.google.android.apps.work.clouddpc", "org.familly.mdm.parent")
    const val LIMIT = 200L * 1024 * 1024

    // A shared link only prefills a search. Never load a URL from a share intent.
    fun sharedSearch(text: String): String? {
        if (text.length !in 1..4096) return null
        val link = text.trim().split(Regex("\\s+")).singleOrNull { it.startsWith("https://") } ?: return null
        val uri = runCatching { URI(link) }.getOrNull() ?: return null
        val host = uri.host ?: return null
        if (uri.rawAuthority != host || uri.rawPath !in setOf("", "/", "/app", "/app/")) return null
        val parts = host.split('.')
        if (parts.size != 4 || parts[2] != "aptoide" || parts[3] != "com" ||
            !parts[1].matches(Regex("[a-z]{2}(-[a-z]{2})?"))) return null
        return parts.first().takeIf(slug::matches)
    }

    private fun get(route: String): JSONObject {
        val buffer = ByteArrayOutputStream()
        catalog.get("/api/7/$route", 2L * 1024 * 1024, buffer)
        return JSONObject(buffer.toString("UTF-8")).also {
            check(it.getJSONObject("info").getString("status") == "OK")
        }
    }

    fun release(data: JSONObject, store: Boolean = false): AptoideRelease {
        val id = data.getLong("id")
        val name = data.getString("package")
        require((name == STORE) == store)
        val file = data.getJSONObject("file")
        val size = file.getLong("filesize")
        val code = file.getLong("vercode")
        // Reject rollback to an older store binary, even with a valid publisher signature.
        if (store) require(code >= 13014)
        val link = URI(file.getString("path"))
        val cert = file.getJSONObject("signature").getString("sha1").replace(":", "").lowercase()
        require(id > 0 && code > 0 && size in 1..LIMIT && PlayStore.validPackage(name) && name !in excluded &&
            data.getJSONObject("store").getString("name") == "apps" &&
            data.isNull("pay") && data.isNull("obb") && data.isNull("aab") &&
            file.getJSONObject("malware").getString("rank") == "TRUSTED" &&
            cert.matches(Regex("[0-9a-f]{40}")) && link.scheme == "https" &&
            link.rawAuthority == "pool.apk.aptoide.com" && link.rawFragment == null && link.rawQuery == null &&
            path.matches(link.rawPath) && !link.rawPath.contains(".."))
        fun safe(value: String) = value.replace(controls, "").trim().take(80)
        return AptoideRelease(id, name, safe(data.getString("name")).ifBlank { name },
            safe(file.getString("vername")).ifBlank { code.toString() }, code, size, link.rawPath, cert)
    }

    fun downloadStore(context: Context, apk: File, allowed: () -> Boolean): ArchiveRelease {
        val data = get("app/getMeta/package_name=$STORE/store_name=apps").getJSONObject("data")
        val item = release(data, store = true)
        check(context.cacheDir.usableSpace > 2 * item.size + 32L * 1024 * 1024)
        check(allowed())
        apk.outputStream().buffered().use { pool.get(item.path, item.size, it) }
        check(allowed() && apk.length() == item.size)
        // ArchiveInstaller verifies the actual APK against all three pinned fields before opening a session.
        return ArchiveRelease(STORE, item.code, STORE_SIGNER, listOf(apk))
    }

    fun search(query: String): List<Map<String, Any>> {
        val value = sharedSearch(query) ?: query.trim()
        require(value.length in 2..90 && !controls.containsMatchIn(value) &&
            value.matches(Regex("[\\p{L}\\p{N} ._'-]+")) && !value.contains("..")) {
            "Saisis un nom d’application ou le lien de sa fiche Aptoide."
        }
        val term = URLEncoder.encode(value, "UTF-8").replace("+", "%20")
        return try {
            val list = get("apps/search/query=$term/limit=20/store_name=apps")
                .getJSONObject("datalist").getJSONArray("list")
            (0 until minOf(list.length(), 20)).mapNotNull { i ->
                runCatching { release(list.getJSONObject(i)) }.getOrNull()
            }.distinctBy { it.name }.map { it.row() }
        } catch (_: Exception) {
            error("Catalogue Aptoide indisponible. Réessaie plus tard.")
        }
    }

    fun request(context: Context, id: Long, name: String, code: Long, allowed: () -> Boolean) {
        require(id > 0 && code > 0 && PlayStore.validPackage(name))
        val queue = ApkQueue(context)
        val active = queue.list().filter { it["status"] in setOf("pending", "installing") }
        check(active.size < 8 && active.none { it["packageName"] == name }) {
            "Une demande est déjà en cours ou la liste est pleine."
        }
        val release = try {
            val data = get("app/getMeta/app_id=$id").getJSONObject("data")
            val hardware = data.getJSONObject("file").getJSONObject("hardware")
            val cpus = hardware.optJSONArray("cpus")
            require(hardware.getInt("sdk") <= Build.VERSION.SDK_INT &&
                (cpus == null || cpus.length() == 0 || (0 until cpus.length()).any {
                    cpus.getString(it) in Build.SUPPORTED_ABIS
                }))
            release(data).also { require(it.id == id && it.name == name && it.code == code) }
        } catch (_: Exception) {
            error("Cette version Aptoide est indisponible ou incompatible avec ce téléphone.")
        }
        check(context.cacheDir.usableSpace > 2 * release.size + 32L * 1024 * 1024) { "Espace libre insuffisant." }
        val temp = File(context.cacheDir, "aptoide-download.part")
        try {
            check(allowed()) { "Demande interrompue." }
            try {
                temp.outputStream().buffered().use { pool.get(release.path, release.size, it) }
            } catch (_: Exception) {
                error("Téléchargement Aptoide interrompu. Réessaie avec une connexion stable.")
            }
            check(allowed() && temp.length() == release.size) { "Fichier incomplet ou demande interrompue." }
            queue.submitAptoide(temp, release, allowed)
        } finally {
            temp.delete()
        }
        MainActivity.worker.execute { PlaySyncJob.refresh(context, immediate = true) }
    }
}
