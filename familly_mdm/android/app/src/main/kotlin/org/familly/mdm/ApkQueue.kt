package org.familly.mdm

import android.content.ContentResolver
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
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

    fun submit(uri: Uri, expectedPackage: String? = null, apkCombo: Boolean = false,
               stillAllowed: () -> Boolean = { true }): String {
        require(uri.scheme == ContentResolver.SCHEME_CONTENT) { "Sélectionnez un fichier APK." }
        if (apkCombo) require(!expectedPackage.isNullOrEmpty() && stillAllowed()) { "Demande interrompue." }
        try {
            return store.submit({
                checkNotNull(context.contentResolver.openInputStream(uri)) {
                    "Impossible d’ouvrir ce fichier."
                }
            }, expectedPackage, stillAllowed) { file, _ ->
                if (apkCombo) inspect(file, apkCombo = true) + ("apkOrigin" to "apkcombo")
                else inspect(file)
            }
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
    private fun inspect(file: File, release: FdroidRelease? = null, apkCombo: Boolean = false): Map<String, String> {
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
        }
        if (release != null || apkCombo) {
            require(signers?.size == 1 && app.minSdkVersion <= Build.VERSION.SDK_INT &&
                app.flags and ApplicationInfo.FLAG_TEST_ONLY == 0 && supportsDeviceAbi(file)) {
                "Cette version est incompatible avec ce téléphone."
            }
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
    internal fun commitInstalling(id: String, commit: () -> Unit) = store.commitInstalling(id, commit)
    fun transition(id: String, from: String, to: String, message: String = "", automatic: Boolean = false): Boolean =
        store.transition(id, from, to, message, automatic)
    fun withdraw(name: String, through: Long = System.currentTimeMillis()) {
        if (!ManagedPlay.enabled(context)) store.withdraw(name, through)
    }
    fun withdrawGrant(id: String) {
        if (!ManagedPlay.enabled(context)) store.withdrawGrant(id)
    }
    fun markPlayInstalled(packageName: String): Boolean = store.markPlayInstalled(packageName)
    fun clearHistory() = store.clearHistory()
}

private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }

/** One private snapshot per request. Never reopen the original document after import. */
internal class ApkStore(private val directory: File) {
    private companion object {
        const val MIB = 1024L * 1024L
        const val REMOVED = "Application désinstallée. Demande un nouvel accord pour la réinstaller."
        val terminal = setOf("denied", "failed", "installed", "approved", "withdrawn")
        val revocable = setOf("pending", "installing", "approved", "installed")
        val indexLock = Any()
        val importLock = Any()
    }

    private val index = File(directory, "requests.json")

    // Keep revocations outside the bounded history, but commit both in one rename.
    private class Snapshot(val rows: List<Map<String, Any>>, val withdrawals: JSONObject) {
        fun revoked(name: String, id: String, issued: Long) =
            withdrawals.has("id:$id") || issued <= withdrawals.optLong("through:$name", -1L)
    }

    private fun Map<String, Any>.withdrawn(message: String) = this - "playUntil" - "playFor" + mapOf(
        "status" to "withdrawn", "withdrawn" to "true", "message" to message,
    )

    fun list(): List<Map<String, Any>> = synchronized(indexLock) { load().rows }

    private fun load(): Snapshot {
        if (!index.exists()) return Snapshot(emptyList(), JSONObject())
        val text = index.readText().trimStart()
        // Existing installations stored just the array of requests.
        val state = if (text.startsWith("[")) null else JSONObject(text)
        val rows = state?.getJSONArray("requests") ?: JSONArray(text)
        val withdrawals = state?.getJSONObject("withdrawals") ?: JSONObject()
        val requests = List(rows.length()) { i ->
            val row = rows.getJSONObject(i)
            val request = row.keys().asSequence().associateWith { key ->
                if (key == "size" || key == "createdAt") row.getLong(key) else row.getString(key)
            }
            // Older versions only flagged removed approvals. Their request date
            // is the latest lower bound we have for the uninstall.
            if (state == null && request["withdrawn"] == "true" && request["status"] in revocable &&
                request["delivery"] == null && request["packageName"] !in GoogleSupervision.packages) {
                val key = "through:${request["packageName"]}"
                withdrawals.put(key, maxOf(row.getLong("createdAt"), withdrawals.optLong(key, -1L)))
                request.withdrawn(REMOVED)
            } else request
        }
        return Snapshot(requests, withdrawals)
    }

    private fun Snapshot.save(rows: List<Map<String, Any>>) {
        val temp = File(directory, "requests.tmp")
        val data = JSONArray(rows)
        val text = if (withdrawals.length() == 0) data.toString() else
            JSONObject().put("requests", data).put("withdrawals", withdrawals).toString()
        temp.outputStream().use {
            it.write(text.toByteArray())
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
        val state = load()
        if (listing.target == null && state.revoked(listing.name, listing.id, listing.issued)) return false
        val rows = state.rows
        if (rows.any { it["id"] == listing.id }) return false
        val latest = rows.firstOrNull { it["packageName"] == listing.name }
        if (latest != null && (latest["status"] !in terminal ||
            latest["createdAt"] as Long >= listing.issued)) return false
        check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        val message = if (listing.target != null)
            "Accord reçu. Installation automatique en attente de Google Play."
        else "Accord reçu pour tes appareils. Ouvre Google Play et touche « Installer »."
        val row = listing.row() + mapOf("status" to "approved", "message" to message)
        state.saveHistory(listOf(row) + rows)
        true
    }

    // A group APK has a separate authenticated grant, not a Play listing or a local import.
    fun acceptArchive(row: Map<String, Any>) = synchronized(indexLock) {
        val state = load()
        if (state.revoked(row["packageName"] as String, row["id"] as String, row["createdAt"] as Long))
            return@synchronized
        val rows = state.rows
        if (rows.any { it["id"] == row["id"] }) return@synchronized
        check(directory.isDirectory || directory.mkdirs())
        val latest = rows.firstOrNull { it["packageName"] == row["packageName"] }
        if (latest != null && (latest["status"] !in terminal ||
            latest["createdAt"] as Long >= row["createdAt"] as Long)) return@synchronized
        state.saveHistory(listOf(row + ("status" to "approved")) + rows)
    }

    // Resolve only the exact Play listing, including a request left pending by an
    // older version. Never turn a sign-in or service restart into a new request.
    fun acceptSupervision(name: String, available: Boolean, requested: Boolean) = synchronized(indexLock) {
        require(name in GoogleSupervision.packages)
        val state = load()
        val rows = state.rows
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
        state.saveHistory(if (existing == null) listOf(row) + rows else rows.map { if (it === existing) row else it })
    }

    private fun Snapshot.saveHistory(rows: List<Map<String, Any>>) {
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
            val state = load()
            val rows = state.rows
            val active = rows.filter { it["status"] !in terminal }
            require(active.none { it["packageName"] == name }) {
                "Une demande est déjà en cours pour cette application."
            }
            check(active.size < 8) { "Traitez les demandes en attente avant d’en ajouter d’autres." }
            val request = playRequest(name)
            val row = if (target == null) request else request +
                mapOf("delivery" to FamilyLink.MANAGED_PLAY, "managedTarget" to target)
            state.save(listOf(row) + rows)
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
                val state = load()
                val rows = state.rows
                require(rows.none {
                    it["packageName"] == request["packageName"] && it["status"] !in terminal
                }) { "Une demande est déjà en cours pour cette application." }
                check(stillAllowed()) { "Les demandes d’installation ne sont plus autorisées." }
                state.save(listOf(request) + rows)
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
        val row = checkNotNull(list().find {
            it["id"] == id && it["status"] == "pending" && it["withdrawn"] != "true"
        }) {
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
            val state = load()
            val rows = state.rows.toMutableList()
            val position = rows.indexOfFirst { it["id"] == id && it["status"] == from }
            if (position == -1) return false
            val row = rows[position]
            if (row["withdrawn"] == "true") return false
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
            state.saveHistory(rows)
            if (to in terminal) File(directory, "$id.apk").delete()
            true
        }

    // The APK copy can overlap a withdrawal. Serialize just the final Android
    // handoff with withdrawals, never the copy or a wait for the installer result.
    fun commitInstalling(id: String, commit: () -> Unit) = synchronized(indexLock) {
        check(load().rows.any { it["id"] == id && it["status"] == "installing" && it["withdrawn"] != "true" }) {
            "Cette installation n’est plus autorisée."
        }
        commit()
    }

    // Keep the first deadline on the approved row, including after leaving Play.
    // Returning to the listing must never grant another five minutes.
    fun startPlayWindow(id: String, deadline: String, version: String) = synchronized(indexLock) {
        val state = load()
        val rows = state.rows.toMutableList()
        val index = rows.indexOfFirst { it["id"] == id }
        check(index >= 0)
        val row = rows[index]
        check(row["status"] in setOf("approved", "installed") && row["source"] == "play" && row["delivery"] == null &&
            row["withdrawn"] != "true" &&
            rows.take(index).none { it["packageName"] == row["packageName"] && it["automaticUpdate"] != "true" })
        if (row["playUntil"] == null || row["playFor"] != null && row["playFor"] != version) {
            rows[index] = row + mapOf("playUntil" to deadline, "playFor" to version)
            state.save(rows)
        } else check(row["playUntil"] == deadline)
    }

    fun markPlayInstalled(packageName: String): Boolean = synchronized(indexLock) {
        val request = load().rows.firstOrNull {
            it["packageName"] == packageName && it["automaticUpdate"] != "true"
        } ?: return false
        if (request["source"] != "play" || request["delivery"] != null) return false
        transition(request["id"] as String, "approved", "installed", "Installée depuis Google Play.")
    }

    // A local uninstall invalidates earlier requests even if the group approval
    // has not yet arrived. A delayed uninstall must not revoke a newer request.
    fun withdraw(name: String, through: Long = System.currentTimeMillis()) = synchronized(indexLock) {
        if (name.isBlank() || name in GoogleSupervision.packages) return@synchronized
        val state = load()
        val key = "through:$name"
        if (through <= state.withdrawals.optLong(key, -1L)) return@synchronized
        state.withdrawals.put(key, through)
        state.withdrawMatching(REMOVED) {
            it["packageName"] == name && it["createdAt"] as Long <= through
        }
    }

    // A different device can revoke the backup without uninstalling the app here.
    fun withdrawGrant(id: String) = synchronized(indexLock) {
        val state = load()
        if (state.withdrawals.has("id:$id")) return@synchronized
        val row = state.rows.firstOrNull { it["id"] == id }
        if (row != null && (row["delivery"] != null || row["packageName"] in GoogleSupervision.packages))
            return@synchronized
        state.withdrawals.put("id:$id", true)
        state.withdrawMatching("Sauvegarde retirée. Demande un nouvel accord pour réinstaller l’application.") {
            it["id"] == id
        }
    }

    private fun Snapshot.withdrawMatching(message: String, matches: (Map<String, Any>) -> Boolean) {
        val files = mutableListOf<File>()
        val updated = rows.map { row ->
            if (row["delivery"] != null || row["status"] !in revocable || !matches(row)) return@map row
            val id = row["id"] as String
            if (row["source"] != "play" && row["archiveGroup"] != "true" && FamilyLink.managedRequestId.matches(id))
                files.add(File(directory, "$id.apk"))
            row.withdrawn(message)
        }
        check(directory.isDirectory || directory.mkdirs()) { "Stockage local inaccessible." }
        saveHistory(updated)
        files.forEach { it.delete() }
    }

    fun clearHistory() = synchronized(indexLock) {
        if (index.exists()) {
            val state = load()
            state.save(state.rows.filter { it["status"] !in terminal })
        }
    }
}
