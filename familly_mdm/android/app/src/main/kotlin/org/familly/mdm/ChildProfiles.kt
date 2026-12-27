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
) {
    val prefix get() = "child.$id."
    fun rules(defaults: TimeRules) = minutes?.let { defaults.copy(minutes = it) } ?: defaults
    fun summary() = buildMap<String, Any> {
        put("id", id)
        put("allowed", allowed.toList())
        put("name", name)
        minutes?.let { put("minutes", it) }
    }
}

/** Only summaries leave the managed device. A revision authorizes one replacement of this list. */
internal class ChildProfiles(
    val revision: String = newId(),
    private val salt: ByteArray = ByteArray(16).also(SecureRandom()::nextBytes),
    val children: List<ChildProfile> = emptyList(),
    private val error: String? = null,
) {
    companion object {
        const val SLOT = "ad000000000000000000000000000001"
        const val LIMIT = 10

        fun decode(json: String): ChildProfiles {
            val stored = JSONObject(json)
            val rows = stored.getJSONArray("children")
            return ChildProfiles(stored.getString("revision"), Base64.getDecoder().decode(stored.getString("salt")),
                List(rows.length()) { index ->
                    val row = rows.getJSONObject(index)
                    ChildProfile(row.getString("id"), row.getString("name"), row.opt("minutes") as? Int,
                        row.getString("verifier"), row.getJSONArray("allowed").let { apps ->
                            List(apps.length()) { apps.getString(it) }.toSet()
                        })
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

    fun encode(): String = JSONObject(summary())
        .put("salt", Base64.getEncoder().encodeToString(salt))
        .put("children", JSONArray(children.map { JSONObject(it.summary()).put("verifier", it.verifier) }))
        .toString()

    // A random salt per device lets one derivation identify the profile without a name picker.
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
            if (json.opt("canResetTime") == true) put("canResetTime", true)
            if (json.has("error")) put("error", json.getString("error"))
        }
    }
}
