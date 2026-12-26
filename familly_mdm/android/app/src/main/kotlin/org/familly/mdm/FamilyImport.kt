package org.familly.mdm

/** Validate the entire directory before changing the relay, subscriptions or local pairings. */
internal class FamilyImport(existing: Set<String>, devices: List<*>, removeChannels: List<*>) {
    class Device(val name: String, val link: FamilyLink, val platform: String?)

    val additions: List<Device>
    val removals: Set<String>

    init {
        require(devices.size <= 10) { "Une famille peut associer dix appareils enfants." }
        val channels = mutableSetOf<String>()
        additions = devices.map {
            val row = it as? Map<*, *> ?: error("Appareil familial invalide.")
            val link = FamilyLink.parse(row["code"] as? String ?: error("Code d’association manquant."))
            require(row["channel"] == link.channel && channels.add(link.channel)) {
                "Canal familial incorrect ou en double."
            }
            val name = (row["name"] as? String)?.trim().orEmpty()
            require(name.length in 1..40) { "Indiquez le nom du téléphone." }
            val platform = row["platform"]
            require(platform == null || platform == "ios" || platform == "android") {
                "Plateforme inconnue."
            }
            Device(name, link, platform as String?)
        }
        val removed = removeChannels.map {
            require(it is String && it.matches(Regex("[0-9a-f]{32}")) && it !in channels) {
                "Suppression d’appareil invalide."
            }
            it
        }.toSet()
        removals = existing.intersect(removed)
        require(((existing - removals) + channels).size <= 10) { "Dix téléphones sont déjà associés." }
    }
}
