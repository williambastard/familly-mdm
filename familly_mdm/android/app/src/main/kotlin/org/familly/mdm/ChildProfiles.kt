package org.familly.mdm

import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID

private fun newId() = UUID.randomUUID().toString().replace("-", "")
private val childCode = Regex("[0-9]{4,8}")

internal class ChildProfile(
    val id: String,
    val name: String,
    val minutes: Int?,
    val verifier: String,
    val allowed: Set<String>,
    val unrestricted: Boolean = false,
    val planned: Boolean = false,
) {
    val appPolicy get() = allowed.takeUnless { unrestricted }
    val prefix get() = "child.$id."
    // A profile with a family schedule has one daily allowance on the relay.
    // The tablet's local default must not impose another, shorter allowance.
    fun rules(defaults: TimeRules) = if (planned) defaults.copy(minutes = 1440)
        else minutes?.let { defaults.copy(minutes = it) } ?: defaults
    fun summary() = buildMap<String, Any> {
        put("id", id)
        put("allowed", allowed.toList())
        put("name", name)
        minutes?.let { put("minutes", it) }
        if (unrestricted) put("unrestricted", true)
        if (planned) put("planned", true)
    }
}

/** Parents receive summaries only. A revision authorizes one replacement of this list. */
internal class ChildProfiles(
    val revision: String = newId(),
    private val salt: ByteArray = ByteArray(16).also(SecureRandom()::nextBytes),
    val children: List<ChildProfile> = emptyList(),
    private val error: String? = null,
) {
    companion object {
        const val SLOT = "ad000000000000000000000000000001"
        const val LIMIT = 10

        fun decode(json: String) = read(JSONObject(json))

        fun fromShared(stored: JSONObject): ChildProfiles {
            require(!stored.has("error"))
            val profiles = read(stored)
            val id = Regex("[0-9a-f]{32}")
            require(id.matches(profiles.revision) && profiles.salt.size == 16)
            val names = mutableSetOf<String>()
            val ids = mutableSetOf<String>()
            val codes = mutableSetOf<String>()
            for (child in profiles.children) {
                require(id.matches(child.id) && ids.add(child.id))
                require(child.name.length in 1..32 && child.name.trim() == child.name &&
                    child.name.none { it.isISOControl() } && names.add(child.name.lowercase()))
                require(child.minutes == null || child.minutes in 1..1440)
                val code = Base64.getDecoder().decode(child.verifier)
                require(code.size == 32 && Base64.getEncoder().encodeToString(code) == child.verifier &&
                    codes.add(child.verifier))
                require(child.allowed.all(PlayStore::validPackage))
            }
            return profiles
        }

        // The restricted grant parser accepts integer flags. Local JSON from
        // earlier builds can also contain real booleans.
        private fun JSONObject.flag(key: String): Boolean {
            val value = opt(key) ?: return false
            if (value is Boolean) return value
            require(value == 0 || value == 1) { "Indicateur de profil invalide." }
            return value == 1
        }

        private fun read(stored: JSONObject): ChildProfiles {
            val rows = stored.getJSONArray("children")
            require(rows.length() <= LIMIT)
            return ChildProfiles(stored.get("revision") as String, Base64.getDecoder().decode(stored.get("salt") as String),
                List(rows.length()) { index ->
                    val row = rows.getJSONObject(index)
                    ChildProfile(row.get("id") as String, row.get("name") as String, row.opt("minutes") as Int?,
                        row.get("verifier") as String, row.getJSONArray("allowed").let { apps ->
                            List(apps.length()) { apps.get(it) as String }.toSet()
                        }, row.flag("unrestricted"), row.flag("planned"))
                }, stored.opt("error") as? String)
        }
    }

    fun summary() = buildMap<String, Any> {
        put("revision", revision)
        put("children", children.map { it.summary() })
        error?.let { put("error", it) }
    }

    // The relay caps each encrypted message at 8 KiB. Share package names across siblings.
    fun report(): Map<String, Any> {
        val packages = children.flatMap { it.allowed }.distinct()
        val indexes = packages.withIndex().associate { it.value to it.index }
        return summary() + mapOf("packages" to packages, "children" to children.map { child ->
            child.summary() + ("allowed" to child.allowed.map { indexes.getValue(it) })
        })
    }

    // Local storage only. Device reports must use the public summary.
    fun encode(): String = JSONObject(summary())
        .put("salt", Base64.getEncoder().encodeToString(salt))
        .put("children", JSONArray(children.map { JSONObject(it.summary()).put("verifier", it.verifier) }))
        .toString()

    // A revoked catalog must never inherit another child's permissions.
    fun catalogApps(profile: String?): Set<String>? {
        val owner = children.find { it.id == profile } ?: return emptySet()
        return owner.appPolicy
    }

    // A random salt per list lets one derivation identify the profile without a name picker.
    fun identify(pin: String): ChildProfile? {
        if (!childCode.matches(pin)) return null
        val candidate = derivePassword(pin, salt)
        return children.firstOrNull { MessageDigest.isEqual(Base64.getDecoder().decode(it.verifier), candidate) }
    }

    fun rejected(reason: String) = ChildProfiles(newId(), salt, children, reason)

    fun replace(rows: List<*>): ChildProfiles {
        require(rows.size <= LIMIT) { "Maximum de $LIMIT profils par appareil." }
        val result = mutableListOf<ChildProfile>()
        for (item in rows) {
            val row = requireNotNull(item as? Map<*, *>) { "Profil invalide." }
            val previous = if ("id" in row) requireNotNull(children.find { it.id == row["id"] }) {
                "Ce profil n’existe plus."
            } else null
            val name = (row["name"] as? String).orEmpty().trim()
            require(name.length in 1..32 && name.none { it.isISOControl() }) { "Prénom invalide." }
            require(result.none { it.id == previous?.id || it.name.equals(name, ignoreCase = true) }) {
                "Choisissez des prénoms différents."
            }
            val minutes = row["minutes"] as? Int
            require("minutes" !in row || minutes != null && minutes in 1..1440) { "Durée invalide." }
            val verifier = if ("pin" !in row && previous != null) previous.verifier else {
                val pin = (row["pin"] as? String).orEmpty()
                require(childCode.matches(pin)) { "Choisissez un code de 4 à 8 chiffres." }
                Base64.getEncoder().encodeToString(derivePassword(pin, salt))
            }
            require(result.none { it.verifier == verifier }) { "Chaque enfant doit avoir un code différent." }
            val apps = requireNotNull(row["allowed"] as? List<*>) { "Applications manquantes." }
            val allowed = apps.map {
                require(it is String && PlayStore.validPackage(it)) { "Application invalide." }
                it
            }.toSet()
            result.add(ChildProfile(previous?.id ?: newId(), name, minutes, verifier, allowed))
        }
        return if (result.isEmpty()) ChildProfiles() else ChildProfiles(newId(), salt, result)
    }
}

/** One persistent attempt limit across all profiles, including after a restart. */
internal data class CodeAttempts(val failures: Int = 0, val last: Long = 0, val boot: Int = -1) {
    fun failed(now: Long, currentBoot: Int) = CodeAttempts((failures + 1).coerceAtMost(10), now, currentBoot)

    fun checkDelay(now: Long, currentBoot: Int) {
        if (failures < 5) return
        val since = if (boot == currentBoot && last <= now) last else 0
        val delay = (30_000L shl (failures - 5)).coerceAtMost(600_000L) - (now - since)
        check(delay <= 0) { "Trop de tentatives. Réessaie dans ${(delay + 999) / 1000} s." }
    }
}

/** Roster snapshots have no PINs. Commands may carry a new code inside the encrypted envelope. */
internal fun readProfiles(json: JSONObject, command: Boolean): Map<String, Any> {
    val revision = json.get("revision") as String
    require(revision.matches(Regex("[0-9a-f]{32}")))
    val apps = json.getJSONArray("packages")
    val packages = List(apps.length()) { apps.get(it) as String }
    require(packages.all(PlayStore::validPackage))
    val rows = json.getJSONArray("children")
    require(rows.length() <= ChildProfiles.LIMIT)
    val children = List(rows.length()) { index ->
        val item = rows.getJSONObject(index)
        val allowed = item.getJSONArray("allowed")
        val indices = List(allowed.length()) { allowed.get(it) as Int }
        require(indices.all { it in packages.indices })
        buildMap<String, Any> {
            if (!command || item.has("id")) put("id", item.get("id") as String)
            put("name", item.get("name") as String)
            if (item.has("minutes")) put("minutes", item.get("minutes") as Int)
            if (command && item.has("pin")) put("pin", item.get("pin") as String)
            put("allowed", if (command) indices.map { packages[it] } else indices)
        }
    }
    return buildMap {
        put("revision", revision)
        put("children", children)
        if (!command) {
            put("packages", packages)
            if (json.opt("familyManaged") == true) put("familyManaged", true)
            if (json.opt("canResetTime") == true) put("canResetTime", true)
            if (json.has("error")) put("error", json.getString("error"))
        }
    }
}
