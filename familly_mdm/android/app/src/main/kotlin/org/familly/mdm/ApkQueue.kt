package org.familly.mdm

import android.content.ContentResolver
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.zip.ZipFile

class ApkQueue(private val context: Context) {
    private val store = ApkStore(File(context.noBackupFilesDir, "requests"))

    fun submit(uri: Uri, expectedPackage: String? = null): String {
        require(uri.scheme == ContentResolver.SCHEME_CONTENT) { "Sélectionnez un fichier APK." }
        try {
            return store.submit({
                checkNotNull(context.contentResolver.openInputStream(uri)) {
                    "Impossible d’ouvrir ce fichier."
                }
            }, expectedPackage) { inspect(it) }
        } catch (e: IOException) {
            throw IllegalStateException("Import impossible. Vérifiez le fichier et l’espace disponible.", e)
        } catch (e: SecurityException) {
            throw IllegalStateException("Accès au fichier refusé. Sélectionnez-le à nouveau.", e)
        }
    }

    internal fun submitFdroid(apk: File, release: FdroidRelease, stillAllowed: () -> Boolean): String =
        store.submit(apk::inputStream, release.packageName, stillAllowed) { file, digest ->
            // Check the private copy before letting Android parse anything from the archive.
            require(file.length() == release.size && digest == release.sha256) {
                "La taille ou l’empreinte de l’APK ne correspond pas au catalogue F-Droid."
            }
            inspect(file, release) + ("apkOrigin" to "fdroid")
        }

    @Suppress("DEPRECATION")
    private fun inspect(file: File, release: FdroidRelease? = null): Map<String, String> {
        val manager = context.packageManager
        val info = requireNotNull(
            manager.getPackageArchiveInfo(file.path, PackageManager.GET_SIGNING_CERTIFICATES)
        ) { "Choisissez un APK complet avec une signature valide." }
        val signers = info.signingInfo?.apkContentsSigners
        val signer = requireNotNull(signers?.firstOrNull()) {
            "La signature de cette application est introuvable."
        }
        val signerSha256 = MessageDigest.getInstance("SHA-256").digest(signer.toByteArray()).hex()
        require(info.packageName != context.packageName) {
            "Le gestionnaire familial ne peut pas se mettre à jour par ce canal."
        }
        val app = requireNotNull(info.applicationInfo) { "Application illisible." }
        if (release != null) {
            require(info.packageName == release.packageName && info.longVersionCode == release.versionCode &&
                signers?.size == 1 && signerSha256 == release.signer) {
                "Le paquet, la version ou le certificat de l’APK ne correspond pas au catalogue F-Droid."
            }
            require(app.minSdkVersion <= Build.VERSION.SDK_INT && app.flags and ApplicationInfo.FLAG_TEST_ONLY == 0 &&
                supportsDeviceAbi(file)) { "Cette version F-Droid est incompatible avec ce téléphone." }
        }
        app.sourceDir = file.path
        app.publicSourceDir = file.path

        // A base.apk may require additional splits even when splitNames is empty.
        val resources = manager.getResourcesForApplication(app)
        resources.assets.openXmlResourceParser("AndroidManifest.xml").use { xml ->
            val ns = "http://schemas.android.com/apk/res/android"
            var event = xml.next()
            while (event != XmlPullParser.START_TAG && event != XmlPullParser.END_DOCUMENT) {
                event = xml.next()
            }
            require(
                event == XmlPullParser.START_TAG && xml.name == "manifest" &&
                    info.splitNames.isNullOrEmpty() &&
                    xml.getAttributeValue(null, "split").isNullOrEmpty() &&
                    !xml.getAttributeBooleanValue(ns, "isSplitRequired", false) &&
                    xml.getAttributeValue(ns, "requiredSplitTypes").isNullOrEmpty()
            ) { "Choisissez un APK universel. Les APK fractionnés ne sont pas pris en charge." }
        }
        val label = app.nonLocalizedLabel ?: resources.getText(app.labelRes, info.packageName)
        return mapOf(
            "packageName" to info.packageName,
            "label" to clean(label.toString()).ifBlank { info.packageName },
            "version" to clean(info.versionName.orEmpty()).ifBlank { info.longVersionCode.toString() },
            "signerSha256" to signerSha256,
        )
    }

    private fun supportsDeviceAbi(file: File): Boolean = ZipFile(file).use { archive ->
        val nativeLibrary = Regex("""lib/([^/]+)/[^/]+\.so""")
        var hasNativeLibraries = false
        for (entry in archive.entries()) {
            val match = nativeLibrary.matchEntire(entry.name) ?: continue
            hasNativeLibraries = true
            if (match.groupValues[1] in Build.SUPPORTED_ABIS) return@use true
        }
        !hasNativeLibraries
    }

    // Both strings come from an untrusted manifest. Remove line breaks and bidi controls.
    private fun clean(value: String) =
        value.take(80).replace(Regex("[\\p{Cc}\\p{Cf}\\p{Zl}\\p{Zp}]"), "").trim()

    fun list(): List<Map<String, Any>> = store.list()
    internal fun startPlayWindow(id: String, deadline: String, version: String) =
        store.startPlayWindow(id, deadline, version)
    internal fun acceptArchive(row: Map<String, Any>) = store.acceptArchive(row)
    fun submitPlay(name: String, target: String? = null) = store.submitPlay(name, target)
    internal fun acceptGroup(listing: GroupListing) = store.acceptGroup(listing)
    internal fun acceptSupervision(name: String, available: Boolean, requested: Boolean) =
        store.acceptSupervision(name, available, requested)
    fun verifiedFile(id: String): File = store.verifiedFile(id)
    fun transition(id: String, from: String, to: String, message: String = "", automatic: Boolean = false): Boolean =
        store.transition(id, from, to, message, automatic)
    fun withdraw(name: String) = store.withdraw(name)
    fun markPlayInstalled(packageName: String): Boolean = store.markPlayInstalled(packageName)
    fun clearHistory() = store.clearHistory()
}

private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }

/** One private snapshot per request. Never reopen the original document after import. */
internal class ApkStore(private val directory: File) {
    private companion object {
        const val MIB = 1024L * 1024L
        val terminal = setOf("denied", "failed", "installed", "approved")
        val indexLock = Any()
        val importLock = Any()
    }

    private val index = File(directory, "requests.json")

    fun list(): List<Map<String, Any>> = synchronized(indexLock) {
        if (!index.exists()) return emptyList()
        val rows = JSONArray(index.readText())
        List(rows.length()) { i ->
            val row = rows.getJSONObject(i)
            row.keys().asSequence().associateWith { key ->
                if (key == "size" || key == "createdAt") row.getLong(key) else row.getString(key)
            }
        }
    }

    private fun save(rows: List<Map<String, Any>>) {
        val temp = File(directory, "requests.tmp")
        temp.outputStream().use {
            it.write(JSONArray(rows).toString().toByteArray())
            it.fd.sync()
        }
        check(temp.renameTo(index)) { "Impossible d’enregistrer la demande." }
    }

    private fun playRequest(name: String) = mapOf(
        "source" to "play", "id" to UUID.randomUUID().toString(),
        "packageName" to name, "status" to "pending", "createdAt" to System.currentTimeMillis(),
        "label" to if (name.isEmpty()) "Application non identifiée" else "Google Play",
        "sha256" to PlayStore.digest(name), "size" to 0L, "version" to "", "signerSha256" to "",
    )

    // A group approval is already decided. It must never become an outgoing
    // request, or turn a local APK or a later request into an approved one.
    fun acceptGroup(listing: GroupListing): Boolean = synchronized(indexLock) {
        require(listing.store == "play")
        val rows = list()
        if (rows.any { it["id"] == listing.id }) return false
        val latest = rows.firstOrNull { it["packageName"] == listing.name }
        if (latest != null && (latest["status"] !in terminal ||
            latest["createdAt"] as Long >= listing.issued)) return false
        check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        val message = if (listing.target != null)
            "Accord reçu. Installation automatique en attente de Google Play."
        else "Accord reçu pour tes appareils. Ouvre Google Play et touche « Installer »."
        val row = listing.row() + mapOf("status" to "approved", "message" to message)
        saveHistory(listOf(row) + rows)
        true
    }

    // A group APK has a separate authenticated grant, not a Play listing or a local import.
    fun acceptArchive(row: Map<String, Any>) = synchronized(indexLock) {
        val rows = list()
        if (rows.any { it["id"] == row["id"] }) return@synchronized
        check(directory.isDirectory || directory.mkdirs())
        val latest = rows.firstOrNull { it["packageName"] == row["packageName"] }
        if (latest != null && (latest["status"] !in terminal ||
            latest["createdAt"] as Long >= row["createdAt"] as Long)) return@synchronized
        saveHistory(listOf(row + ("status" to "approved")) + rows)
    }

    // Resolve only the exact Play listing, including a request left pending by an
    // older version. Never turn a sign-in or service restart into a new request.
    fun acceptSupervision(name: String, available: Boolean, requested: Boolean) = synchronized(indexLock) {
        require(name in GoogleSupervision.packages)
        val rows = list()
        val existing = rows.firstOrNull {
            it["source"] == "play" && it["packageName"] == name &&
                it["sha256"] == PlayStore.digest(name) && (it["status"] == "pending" || it["status"] == "approved")
        }
        if (existing == null) {
            if (!requested || available) return@synchronized
            check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        }
        if (!available && existing?.get("status") == "approved") return@synchronized
        val row = (existing ?: playRequest(name)) + mapOf(
            "status" to if (available) "installed" else "approved",
            "message" to if (available) "Composant de supervision Google disponible."
                else "Supervision Google autorisée. Un parent peut terminer le téléchargement dans Google Play.",
        )
        // Write the decision atomically. No intermediate pending item can reach the relay.
        saveHistory(if (existing == null) listOf(row) + rows else rows.map { if (it === existing) row else it })
    }

    private fun saveHistory(rows: List<Map<String, Any>>) {
        var historyCount = 0
        save(rows.filter { it["status"] !in terminal || ++historyCount <= 50 })
    }

    fun submitPlay(name: String, target: String? = null) = synchronized(importLock) {
        require(name.isEmpty() || PlayStore.validPackage(name)) { "Fiche Google Play invalide." }
        require(target == null || FamilyLink.validManagedPackage(name) && target.matches(Regex("[0-9a-f]{64}"))) {
            "Cette application ne peut pas être demandée."
        }
        check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        synchronized(indexLock) {
            val rows = list()
            val active = rows.filter { it["status"] !in terminal }
            require(active.none { it["packageName"] == name }) {
                "Une demande est déjà en cours pour cette application."
            }
            check(active.size < 8) { "Traitez les demandes en attente avant d’en ajouter d’autres." }
            val request = playRequest(name)
            val row = if (target == null) request else request +
                mapOf("delivery" to FamilyLink.MANAGED_PLAY, "managedTarget" to target)
            save(listOf(row) + rows)
        }
    }

    // Serialize imports separately. Slow document providers must not stall installer callbacks.
    fun submit(
        open: () -> InputStream,
        expectedPackage: String? = null,
        inspect: (File) -> Map<String, String>,
    ) = submit(open, expectedPackage, { true }) { file, _ -> inspect(file) }

    fun submit(
        open: () -> InputStream,
        expectedPackage: String?,
        stillAllowed: () -> Boolean,
        inspect: (File, String) -> Map<String, String>,
    ) = synchronized(importLock) {
        check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        val active = list().filter { it["status"] !in terminal }
        // Recover files left behind by a crash between file creation/deletion and index update.
        directory.listFiles()?.filter { file ->
            file.extension == "apk" && active.none { it["id"] == file.nameWithoutExtension }
        }?.forEach { it.delete() }
        check(active.size < 8) { "Traitez les demandes en attente avant d’en ajouter d’autres." }
        val limit = minOf(
            200 * MIB,
            500 * MIB - active.sumOf { it["size"] as Long },
            directory.usableSpace - 32 * MIB,
        )
        val id = UUID.randomUUID().toString()
        val file = File(directory, "$id.apk")
        try {
            val digest = open().use { input ->
                file.outputStream().use { output ->
                    val hash = hashAndCopy(input, limit, output)
                    output.fd.sync()
                    hash
                }
            }
            val metadata = inspect(file, digest)
            require(expectedPackage == null || metadata["packageName"] == expectedPackage) {
                "Cet APK ne correspond pas à la fiche Google Play partagée."
            }
            val request = metadata + mapOf(
                "id" to id, "status" to "pending", "createdAt" to System.currentTimeMillis(),
                "size" to file.length(), "sha256" to digest,
            )
            synchronized(indexLock) {
                val rows = list()
                require(rows.none {
                    it["packageName"] == request["packageName"] && it["status"] !in terminal
                }) { "Une demande est déjà en cours pour cette application." }
                check(stillAllowed()) { "Les demandes d’installation ne sont plus autorisées." }
                save(listOf(request) + rows)
            }
            id
        } catch (e: Exception) {
            file.delete()
            throw e
        }
    }

    private fun hashAndCopy(input: InputStream, limit: Long, output: OutputStream? = null): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(64 * 1024)
        var total = 0L
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            total += count
            require(count > 0 && total <= limit) {
                "APK trop volumineux (200 Mio maximum) ou espace disponible insuffisant."
            }
            digest.update(buffer, 0, count)
            output?.write(buffer, 0, count)
        }
        require(total > 0) { "Le fichier est vide." }
        return digest.digest().hex()
    }

    fun verifiedFile(id: String): File {
        val row = checkNotNull(list().find { it["id"] == id && it["status"] == "pending" }) {
            "Cette demande n’est plus en attente."
        }
        check(row["source"] != "play") { "Cette demande ne contient aucun APK." }
        val file = File(directory, "$id.apk")
        val size = row["size"] as Long
        check(file.isFile && file.length() == size &&
            file.inputStream().use { hashAndCopy(it, size) } == row["sha256"]
        ) { "Le fichier a changé ou a disparu. Refaites la demande." }
        return file
    }

    fun transition(id: String, from: String, to: String, message: String = "", automatic: Boolean = false): Boolean =
        synchronized(indexLock) {
            val rows = list().toMutableList()
            val position = rows.indexOfFirst { it["id"] == id && it["status"] == from }
            if (position == -1) return false
            val row = rows[position]
            val valid = when {
                row["source"] == "play" -> when {
                    from == "pending" -> to == "denied" ||
                        to == "approved" && PlayStore.validPackage(row["packageName"] as String) &&
                            row["sha256"] == PlayStore.digest(row["packageName"] as String)
                    from == "approved" -> to == "installed" ||
                        (row["delivery"] == FamilyLink.MANAGED_PLAY && to == "failed")
                    else -> false
                }
                from == "approved" && row["archiveGroup"] == "true" -> to == "installed"
                from == "pending" -> to == "installing" || to == "denied" || to == "failed"
                from == "installing" -> to == "installed" || to == "failed"
                else -> false
            }
            if (!valid) return false
            val old = when {
                automatic && to == "installing" -> row + ("automaticUpdate" to "true")
                to == "installed" -> row - "playUntil" - "playFor"
                else -> row
            }
            rows[position] = old + mapOf("status" to to, "message" to message.take(240))
            saveHistory(rows)
            if (to in terminal) File(directory, "$id.apk").delete()
            true
        }

    // Keep the first deadline on the approved row, including after leaving Play.
    // Returning to the listing must never grant another five minutes.
    fun startPlayWindow(id: String, deadline: String, version: String) = synchronized(indexLock) {
        val rows = list().toMutableList()
        val index = rows.indexOfFirst { it["id"] == id }
        check(index >= 0)
        val row = rows[index]
        check(row["status"] in setOf("approved", "installed") && row["source"] == "play" && row["delivery"] == null &&
            row["withdrawn"] != "true" &&
            rows.take(index).none { it["packageName"] == row["packageName"] && it["automaticUpdate"] != "true" })
        if (row["playUntil"] == null || row["playFor"] != null && row["playFor"] != version) {
            rows[index] = row + mapOf("playUntil" to deadline, "playFor" to version)
            save(rows)
        } else check(row["playUntil"] == deadline)
    }

    fun markPlayInstalled(packageName: String): Boolean {
        val request = list().firstOrNull {
            it["source"] == "play" && it["packageName"] == packageName && it["status"] == "approved"
        } ?: return false
        return transition(request["id"] as String, "approved", "installed", "Installée depuis Google Play.")
    }

    // A parent's remote removal supersedes earlier grants for this package.
    fun withdraw(name: String) = synchronized(indexLock) {
        val rows = list()
        if (rows.any { it["packageName"] == name }) save(rows.map { row ->
            if (row["packageName"] == name && row["status"] in setOf("approved", "installed"))
                row + mapOf("withdrawn" to "true", "message" to "Application retirée par le parent.")
            else row
        })
    }

    fun clearHistory() = synchronized(indexLock) {
        if (index.exists()) save(list().filter { it["status"] !in terminal })
    }
}
