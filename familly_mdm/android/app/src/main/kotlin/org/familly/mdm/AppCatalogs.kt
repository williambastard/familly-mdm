package org.familly.mdm

import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

internal fun syncablePackage(name: String) = FamilyLink.validManagedPackage(name) &&
    name != "org.familly.mdm.parent" && name != GoogleSupervision.SERVICES &&
    name !in GoogleSupervision.packages && name !in photoPackages

// The two policies may arrive in different orders. Keep the more restrictive
// decision until both the catalog grant and the device policy allow the app.
internal fun syncPermitted(name: String, grant: Set<String>?, device: Set<String>?, blocked: Set<String>) =
    grant?.contains(name) != false && device?.contains(name) != false && name !in blocked

private val digestPattern = Regex("[0-9a-f]{64}")
private val random = SecureRandom()

internal data class CatalogApp(val name: String, val version: Long, val signer: String, val installedAt: Long) {
    init {
        require(syncablePackage(name) && version > 0 && digestPattern.matches(signer) && installedAt > 0)
    }

    fun matches(info: ArchiveInfo) = name == info.name && version == info.version && signer == info.signer

    fun json() = JSONArray().put(name).put(version).put(signer).put(installedAt)
}

internal fun ArchiveRelease.entry() = CatalogApp(name, version, signer, installedAt)

/** An authenticated parent grant binds this device to a single set of peers.
 * The relay stores only opaque identifiers, grants and encrypted catalogs. */
internal class AppCatalogs(link: FamilyLink, response: JSONObject) {
    val member = MessageDigest.getInstance("SHA-256").digest(link.appSecret("auth")).updateHex()
    val grant = response.get("grant") as String
    private val key: ByteArray
    val family: String
    val version: Long
    val budget: String?
    val profileGroup: String
    val allowed: Set<String>?
    val scope: String
    val entries: Map<String, List<CatalogApp>>

    init {
        require(grant.length in 1..16384)
        val data = open(grant, link.appSecret("grant"), member)
        budget = if (data.has("budget")) data.get("budget") as String else null
        allowed = if (!data.has("allowed")) null else data.getJSONArray("allowed").let { apps ->
            List(apps.length()) { apps.get(it) as String }.toSet().also { names ->
                require(names.all(PlayStore::validPackage))
            }
        }
        family = data.get("family") as String
        version = data.integer("version")
        key = Base64.getUrlDecoder().decode(data.get("key") as String)
        scope = MessageDigest.getInstance("SHA-256").digest(key).updateHex()
        require(key.size == 32 && version > 0 && family.matches(Regex("[0-9a-f]{32}")))
        // Grants predating shared profiles may only identify the child via
        // the budget. A legacy group without a plan is bound to this key.
        val group = if (data.has("profileGroup")) data.get("profileGroup") as String else budget
        require(group == null || group.matches(Regex("[0-9a-f]{32}")))
        profileGroup = "$family:${group ?: scope}"
        val ids = data.getJSONArray("members")
        require(ids.length() in 1..10)
        val members = List(ids.length()) { ids.get(it) as String }
        require(members.all(digestPattern::matches) && member in members && members.distinct() == members)
        val catalogs = response.getJSONObject("catalogs")
        require(catalogs.length() <= members.size)
        entries = catalogs.keys().asSequence().associateWith { source ->
            require(source in members)
            val token = catalogs.get(source) as String
            require(token.length in 1..196608)
            val rows = open(token, key, "catalog/$source").getJSONArray("apps")
            require(rows.length() <= 1024)
            List(rows.length()) { index ->
                val row = rows.getJSONArray(index)
                require(row.length() == 4)
                CatalogApp(row.get(0) as String, row.getLong(1), row.get(2) as String, row.getLong(3))
            }.also { require(it.distinctBy(CatalogApp::name).size == it.size) }
        }
    }

    private fun cipher(mode: Int, key: ByteArray, iv: ByteArray, scope: String) =
        Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv, 0, 12))
            updateAAD("familly/apps/v1/$scope".toByteArray())
        }

    private fun open(text: String, secret: ByteArray, scope: String): JSONObject {
        val bytes = Base64.getUrlDecoder().decode(text)
        require(bytes.size > 28)
        return parseUpdateObject(cipher(Cipher.DECRYPT_MODE, secret, bytes, scope)
            .doFinal(bytes, 12, bytes.size - 12))
    }

    private fun seal(bytes: ByteArray, purpose: String): String {
        val iv = ByteArray(12).also(random::nextBytes)
        val encrypted = iv + cipher(Cipher.ENCRYPT_MODE, key, iv, purpose).doFinal(bytes)
        return Base64.getUrlEncoder().withoutPadding().encodeToString(encrypted).also { require(it.length <= 196608) }
    }

    fun publish(apps: Collection<CatalogApp>): ByteArray {
        val bytes = JSONObject().put("apps", JSONArray(apps.map { it.json() })).toString().toByteArray()
        val catalog = seal(bytes, "catalog/$member")
        return JSONObject().put("grant", grant).put("catalog", catalog).toString().toByteArray()
    }

    fun publishProfiles(profiles: ChildProfiles, base: Long): ByteArray {
        require(base in 0 until Long.MAX_VALUE)
        val token = seal(profiles.shared().toString().toByteArray(), "profiles/${base + 1}")
        return JSONObject().put("grant", grant).put("version", base).put("profiles", token).toString().toByteArray()
    }

    fun readProfiles(token: String, version: Long): ChildProfiles {
        require(version > 0 && token.length in 1..196608)
        return ChildProfiles.fromShared(open(token, key, "profiles/$version"))
    }

    fun archiveKey(source: String, app: CatalogApp): ByteArray = Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(key, "HmacSHA256"))
        doFinal("familly/apps/v1/apk/$source/${app.name}/${app.installedAt}".toByteArray())
    }

    // One candidate per package. A conflicting signing identity needs human review.
    fun candidates(): List<Pair<String, CatalogApp>> = entries.filterKeys { it != member }
        .flatMap { (source, apps) -> apps.map { source to it } }
        .groupBy { it.second.name }.values.mapNotNull { copies ->
            if (copies.map { it.second.signer }.distinct().size > 1) null
            else copies.maxBy { it.second.version }
        }
}
