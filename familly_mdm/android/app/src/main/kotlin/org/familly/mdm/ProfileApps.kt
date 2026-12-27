package org.familly.mdm

/**
 * Android has one suspension flag per app. Track which suspensions belong only to
 * a profile, so switching children can never undo a device-wide suspension.
 */
internal class ProfileApps(
    private val suspended: Map<String, Boolean>,
    private val temporary: Set<String>,
) {
    fun globallyBlocked(name: String) = suspended[name] == true && name !in temporary

    fun apply(
        allowed: Set<String>?,
        rules: Map<String, Boolean>,
        save: (Set<String>) -> Unit,
        suspend: (List<String>, Boolean) -> Set<String>,
    ) {
        val profileOnly = mutableSetOf<String>()
        val block = mutableListOf<String>()
        val release = mutableListOf<String>()
        for ((name, blocked) in suspended) {
            val global = rules[name] ?: globallyBlocked(name)
            val restricted = allowed != null && name !in allowed
            if (restricted && !global) profileOnly.add(name)
            if (global || restricted) {
                if (!blocked) block.add(name)
            } else if (blocked) release.add(name)
        }
        // Block first and retain ownership of any releases Android refused.
        val refused = if (block.isEmpty()) emptySet() else suspend(block, true)
        val pending = release.filterTo(mutableSetOf()) { it in temporary }
        val intermediate = (profileOnly - refused) + pending
        if (intermediate != temporary) save(intermediate)
        check(refused.isEmpty()) { "Android n’a pas pu bloquer ${refused.joinToString()}. Profil verrouillé." }
        if (release.isNotEmpty()) {
            val failed = suspend(release, false)
            if (pending.isNotEmpty()) save(profileOnly + (pending intersect failed))
            check(failed.isEmpty()) { "Android n’a pas pu réactiver ${failed.joinToString()}." }
        }
    }
}
