package org.familly.mdm

import org.json.JSONObject
import java.security.MessageDigest
import java.util.UUID

/** An approval for a second device carries the exact store listing. Never
 * interpret a package name as approval to install an APK with that name. */
internal data class GroupListing(
    val id: String,
    val store: String,
    val name: String,
    val digest: String,
    val issued: Long,
    val target: String?,
) {
    init {
        require(FamilyLink.managedRequestId.matches(id))
        when (store) {
            "play" -> {
                require(PlayStore.validPackage(name) && digest == PlayStore.digest(name))
                if (target != null) require(FamilyLink.validManagedPackage(name) &&
                    target.matches(Regex("[0-9a-f]{64}")))
            }
            "appstore" -> {
                require(target == null && name.matches(Regex("[1-9][0-9]{0,17}")))
                require(digest == MessageDigest.getInstance("SHA-256")
                    .digest("appstore:$name".toByteArray()).joinToString("") { "%02x".format(it) })
            }
            else -> error("Fiche de boutique requise.")
        }
    }

    fun row(): Map<String, Any> = buildMap {
        put("id", id)
        put("source", store)
        put("packageName", name)
        put("sha256", digest)
        put("createdAt", issued)
        put("label", if (store == "play") "Google Play" else "App Store · $name")
        put("size", 0L)
        put("signerSha256", "")
        put("version", "")
        if (target != null) {
            put("delivery", FamilyLink.MANAGED_PLAY)
            put("managedTarget", target)
        }
    }

    companion object {
        fun fromApproval(original: JSONObject, ios: Boolean, target: String?): GroupListing {
            require(original.opt("status") == "approved" && original.opt("sent") == true &&
                original.opt("source") == (if (ios) "appstore" else "play") && !original.has("groupStore")) {
                "Accord de la boutique manquant ou incompatible."
            }
            return GroupListing(UUID.randomUUID().toString(), original.getString("source"),
                original.getString("packageName"), original.getString("sha256"), System.currentTimeMillis(), target)
        }
    }
}
