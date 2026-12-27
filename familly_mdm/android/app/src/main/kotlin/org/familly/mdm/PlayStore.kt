package org.familly.mdm

import java.net.URI
import java.security.MessageDigest

/** Only the package identifier crosses the encrypted family link. Discard tracking
 * parameters, referral text and all other content from Android's share sheet. */
internal object PlayStore {
    const val STORE = "com.android.vending"
    private val packagePattern = Regex("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+")

    fun validPackage(value: String) = value.length in 3..255 &&
        value != "org.familly.mdm" && packagePattern.matches(value)

    fun eligibleForApkCombo(name: String) = FamilyLink.validManagedPackage(name) &&
        name !in GoogleSupervision.packages && name != GoogleSupervision.SERVICES && name != "org.familly.mdm.parent"

    // A download authorization can neither open Play nor approve a specific APK.
    fun downloadDigest(name: String) = MessageDigest.getInstance("SHA-256")
        .digest("apkcombo:$name".toByteArray()).joinToString("") { "%02x".format(it) }

    fun packageFromLink(text: String): String? {
        if (text.length !in 1..4096) return null
        val url = text.trim().split(Regex("\\s+")).singleOrNull {
            it.startsWith("https://") || it.startsWith("market://")
        } ?: return null
        val uri = runCatching { URI(url) }.getOrNull() ?: return null
        if (uri.rawFragment != null || !(
                uri.scheme == "https" && uri.rawAuthority == "play.google.com" &&
                    uri.rawPath == "/store/apps/details" ||
                uri.scheme == "market" && uri.rawAuthority == "details" && uri.rawPath == ""
            )) return null
        val fields = uri.rawQuery?.split('&') ?: return null
        if (fields.any { !it.substringBefore('=').matches(Regex("[a-zA-Z0-9_]+")) }) return null
        return fields.singleOrNull { it.startsWith("id=") }?.substring(3)?.takeIf(::validPackage)
    }

    // A click is only an advisory signal. Some versions expose just the button
    // label. Never infer a package from a display name, search result or previous tap.
    fun clickedPackage(sender: String?, labels: List<String>): String? {
        if (sender != STORE || labels.none { it.trim().lowercase() in setOf("installer", "install") }) return null
        return labels.mapNotNull(::packageFromLink).distinct().singleOrNull().orEmpty()
    }

    fun digest(name: String) = MessageDigest.getInstance("SHA-256")
        .digest("play:$name".toByteArray()).joinToString("") { "%02x".format(it) }
}
