package org.familly.mdm

import org.json.JSONObject
import org.json.JSONArray
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * One random secret per child, transferred in person by the admin.
 * Transport (clipboard or relay) never has to be trusted with decisions.
 */
internal class FamilyLink private constructor(private val key: ByteArray) {
    companion object {
        private val random = SecureRandom()
        private const val invalid = "Code incorrect ou téléphone non associé."
        private const val day = 86_400_000L
        private const val MAX_JPEG = 240 * 1024
        const val RESET_SLOT = "af000000000000000000000000000001"
        private val resetNonce = Regex("[0-9a-f]{32}")
        fun newResetNonce() = ByteArray(16).also(random::nextBytes).hex()
        const val MANAGED_PLAY = "managed-play"
        val managedRequestId = Regex("[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}")
        private val targetDigest = Regex("[0-9a-f]{64}")
        fun validManagedPackage(name: String) = PlayStore.validPackage(name) &&
            name != PlayStore.STORE && name != "com.google.android.apps.work.clouddpc"
        private fun hmac(secret: ByteArray, text: String) = Mac.getInstance("HmacSHA256").run {
            init(SecretKeySpec(secret, "HmacSHA256"))
            doFinal(text.toByteArray(Charsets.UTF_8))
        }
        private fun validJpeg(bytes: ByteArray) = bytes.size in 4..MAX_JPEG &&
            bytes[0] == 0xff.toByte() && bytes[1] == 0xd8.toByte() &&
            bytes[bytes.size - 2] == 0xff.toByte() && bytes.last() == 0xd9.toByte()
        private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }
        fun generate() = FamilyLink(ByteArray(16).also(random::nextBytes))

        fun parse(input: String): FamilyLink {
            val text = input.filterNot { it.isWhitespace() || it == '-' }.lowercase()
            require(Regex("[0-9a-f]{36}").matches(text)) { invalid }
            val key = ByteArray(16) { i -> text.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
            val link = FamilyLink(key)
            require(text.endsWith(link.channel.take(4))) { invalid }
            return link
        }
    }

    val channel = MessageDigest.getInstance("SHA-256").digest(key).hex().take(32)
    val relayCredential: String get() = hmac(key, "familly/relay/v1").hex()
    private val approvalKey get() = hmac(key, "familly/managed-play/v1")
    internal val managedPlayKey: String get() = approvalKey.hex()
    val code get() = (key.hex() + channel.take(4)).chunked(4).joinToString("-")

    private fun cipher(mode: Int, purpose: String, iv: ByteArray): Cipher {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv))
        cipher.updateAAD("familly/1/$channel/$purpose".toByteArray())
        return cipher
    }

    private fun seal(purpose: String, body: JSONObject): String {
        val iv = ByteArray(12).also(random::nextBytes)
        val data = cipher(Cipher.ENCRYPT_MODE, purpose, iv).doFinal(body.toString().toByteArray())
        return "F1.$channel." + Base64.getUrlEncoder().withoutPadding().encodeToString(iv + data)
    }

    private fun open(purpose: String, token: String): JSONObject {
        try {
            require(token.length <= 8192 && token.startsWith("F1.$channel."))
            val bytes = Base64.getUrlDecoder().decode(token.substringAfterLast('.'))
            require(bytes.size > 28)
            val payload = cipher(Cipher.DECRYPT_MODE, purpose, bytes.copyOf(12))
                .doFinal(bytes, 12, bytes.size - 12)
            return JSONObject(String(payload, Charsets.UTF_8))
        } catch (_: Exception) {
            throw IllegalArgumentException(invalid)
        }
    }

    // Older parents must not consume a managed request as an ordinary Play approval.
    fun request(row: Map<String, Any>): String = seal(
        if (row["delivery"] == MANAGED_PLAY) "managed-play-request" else "request", JSONObject(row))

    fun childMessage(text: String, now: Long = System.currentTimeMillis()): Pair<String, String> {
        // The relay reserves UUIDv4 identifiers for installation decisions.
        val id = java.util.UUID.randomUUID().toString().replace("-", "").replaceRange(12, 13, "0")
        val notice = ChildNotice.message(id, now, text, now)
        return id to seal("child-message", JSONObject()
            .put("id", id).put("issued", now).put("text", notice.text))
    }

    fun readChildMessage(token: String, now: Long = System.currentTimeMillis()): ChildNotice {
        val body = open("child-message", token)
        val issued = body.get("issued")
        require(issued is Long || issued is Int)
        return ChildNotice.message(body.get("id") as String, (issued as Number).toLong(),
            body.get("text") as String, now)
    }

    fun automaticUpdates(rule: AutomaticUpdates): String {
        require(rule.version > 0)
        return seal("automatic-updates", JSONObject()
            .put("version", rule.version).put("allowed", rule.allowed))
    }

    fun latestUpdates(messages: List<String>): AutomaticUpdates? = messages.mapNotNull { token ->
        runCatching {
            val body = open("automatic-updates", token)
            val version = body.get("version")
            require(version is Int || version is Long)
            AutomaticUpdates((version as Number).toLong(), body.get("allowed") as Boolean)
                .takeIf { it.version > 0 }
        }.getOrNull()
    }.maxByOrNull { it.version }

    fun deviceAccess(access: DeviceAccess, receipt: Boolean = false): String {
        require(access.version > 0)
        return seal(if (receipt) "device-access-state" else "device-access",
            JSONObject().put("version", access.version).put("blocked", access.blocked))
    }

    fun latestAccess(messages: List<String>, receipt: Boolean = false): DeviceAccess? {
        val purpose = if (receipt) "device-access-state" else "device-access"
        return messages.mapNotNull { token ->
            runCatching {
                val body = open(purpose, token)
                val version = body.get("version")
                require(version is Int || version is Long)
                DeviceAccess((version as Number).toLong(), body.get("blocked") as Boolean)
                    .takeIf { it.version > 0 }
            }.getOrNull()
        }.maxByOrNull { it.version }
    }

    fun appPolicy(packages: Map<String, Boolean>, version: Long): String =
        seal("app-policy", JSONObject().put("version", version).put("packages", JSONObject(packages)))

    fun readAppPolicy(token: String): Pair<Long, Map<String, Boolean>> {
        val body = open("app-policy", token)
        val packages = body.getJSONObject("packages")
        require(packages.length() <= 500)
        val rules = packages.keys().asSequence().associateWith { name ->
            require(PlayStore.validPackage(name))
            packages.getBoolean(name)
        }
        return body.getLong("version") to rules
    }

    fun appInventory(apps: List<Map<String, Any>>): String = seal("app-inventory", JSONObject()
        .put("apps", JSONArray(apps.take(50).map { JSONObject().put("packageName", it["packageName"])
            .put("label", (it["label"] as? String).orEmpty().take(60)).put("blocked", it["blocked"]) })))

    fun readAppInventory(token: String): List<Map<String, Any>> {
        val rows = open("app-inventory", token).getJSONArray("apps")
        require(rows.length() <= 50)
        return (0 until rows.length()).map { index ->
            val row = rows.getJSONObject(index)
            val name = row.getString("packageName")
            require(PlayStore.validPackage(name) && name != "org.familly.mdm")
            val label = row.getString("label").take(60)
            mapOf("packageName" to name, "label" to label,
                "blocked" to row.getBoolean("blocked"))
        }
    }

    fun deviceState(state: Map<String, Any>): String = seal("device-state", JSONObject(state))

    fun factoryReset(nonce: String, now: Long = System.currentTimeMillis()): String {
        require(resetNonce.matches(nonce))
        return seal("factory-reset", JSONObject().put("nonce", nonce).put("issued", now))
    }

    // The mailbox retains messages. Consume the child's one-use nonce durably before
    // calling Android, even if Android refuses or the clocks disagree.
    fun consumeFactoryReset(
        messages: List<String>, nonce: String?, now: Long = System.currentTimeMillis(),
        invalidate: () -> Boolean,
    ): Boolean {
        if (nonce == null || !resetNonce.matches(nonce)) return false
        for (message in messages) {
            val body = runCatching { open("factory-reset", message) }.getOrNull() ?: continue
            if (body.opt("nonce") != nonce) continue
            val issued = body.opt("issued")
            if (issued !is Long && issued !is Int) continue
            check(invalidate()) { "Impossible d’enregistrer la demande de réinitialisation." }
            return (issued as Number).toLong() in (now - 300_000L + 1)..(now + 10_000L)
        }
        return false
    }

    fun readDeviceState(token: String): Map<String, Any> {
        val body = open("device-state", token)
        if (body.optString("platform") == "ios") return mapOf("platform" to "ios")
        if (body.has("managedTarget")) {
            val target = body.get("managedTarget")
            require(target is String && targetDigest.matches(target))
            return mapOf("managedTarget" to target)
        }
        val time = body.getJSONObject("time")
        val numbers = time.getJSONArray("numbers")
        require(numbers.length() <= 20)
        val cleanNumbers = (0 until numbers.length()).map { numbers.getString(it) }
        val updates = if (body.has("autoUpdates")) AutomaticUpdates(
            body.getLong("autoUpdatesVersion"), body.get("autoUpdates") as Boolean,
        ) else AutomaticUpdates()
        val nonce = (body.opt("resetNonce") as? String)?.takeIf(resetNonce::matches)
        return mapOf("protected" to body.getBoolean("protected"),
            "autoUpdates" to updates.allowed, "autoUpdatesVersion" to updates.version, "time" to mapOf(
            "minutes" to time.getInt("minutes"), "numbers" to cleanNumbers,
            "level" to time.getInt("level"), "bonus" to time.getInt("bonus"),
            "repeat" to time.getBoolean("repeat"), "filter" to time.optBoolean("filter", false),
        )) + if (nonce == null) emptyMap() else mapOf("resetNonce" to nonce)
    }

    fun deviceSettings(settings: Map<String, Any>, version: Long): String =
        seal("device-settings", JSONObject().put("version", version).put("settings", JSONObject(settings)))

    fun readDeviceSettings(token: String): Pair<Long, Map<String, Any>> {
        val body = open("device-settings", token)
        val settings = readDeviceStateSettings(body.getJSONObject("settings"))
        return body.getLong("version") to settings
    }

    private fun readDeviceStateSettings(time: JSONObject): Map<String, Any> {
        val minutes = time.getInt("minutes")
        val level = time.getInt("level")
        val bonus = time.getInt("bonus")
        val numbers = time.getJSONArray("numbers")
        require(minutes in 1..1440 && level in 0..5 && bonus in 0..1440 && numbers.length() <= 20)
        return mapOf("protected" to time.getBoolean("protected"), "minutes" to minutes,
            "numbers" to (0 until numbers.length()).map { numbers.getString(it) }, "level" to level,
            "bonus" to bonus, "repeat" to time.getBoolean("repeat"))
    }

    fun uninstallCommand(id: String, packageName: String, now: Long = System.currentTimeMillis()): String =
        seal("uninstall", JSONObject().put("id", id).put("packageName", packageName).put("issued", now))

    fun readUninstallCommand(token: String, now: Long = System.currentTimeMillis()): Pair<String, String> {
        val body = open("uninstall", token)
        val id = body.getString("id")
        val name = body.getString("packageName")
        val issued = body.getLong("issued")
        require(Regex("[0-9a-f]{32}").matches(id) && PlayStore.validPackage(name) &&
            issued in (now - 7 * 86_400_000L)..(now + 60_000L))
        return id to name
    }

    fun screenInvitation(now: Long = System.currentTimeMillis()): Pair<String, String> {
        val id = java.util.UUID.randomUUID().toString().replace("-", "")
        return id to seal("screen-invite", JSONObject().put("id", id).put("issued", now))
    }

    fun readScreenInvitation(token: String, now: Long = System.currentTimeMillis()): ScreenInvitation {
        val body = open("screen-invite", token)
        val issued = body.get("issued")
        require(issued is Long || issued is Int)
        val invite = ScreenInvitation(body.get("id") as String, (issued as Number).toLong())
        require(invite.valid(now))
        return invite
    }

    fun screenReply(id: String, accepted: Boolean): String =
        seal("screen-reply", JSONObject().put("id", id).put("accepted", accepted))

    fun screenReplyFor(messages: List<String>, id: String): Boolean? = messages.firstNotNullOfOrNull { token ->
        runCatching {
            val reply = open("screen-reply", token)
            require(reply.get("id") == id)
            reply.get("accepted") as Boolean
        }.getOrNull()
    }

    // CryptoKit's combined representation. The capture time is authenticated with the image.
    fun screenFrame(jpeg: ByteArray, now: Long = System.currentTimeMillis()): ByteArray {
        require(validJpeg(jpeg)) { "Image de partage invalide." }
        val iv = ByteArray(12).also(random::nextBytes)
        val data = ByteBuffer.allocate(8 + jpeg.size).putLong(now).put(jpeg).array()
        return iv + cipher(Cipher.ENCRYPT_MODE, "screen", iv).doFinal(data)
    }

    fun readScreenFrame(bytes: ByteArray, now: Long = System.currentTimeMillis()): Map<String, Any>? {
        try {
            require(bytes.size in 40..(MAX_JPEG + 36))
            val payload = cipher(Cipher.DECRYPT_MODE, "screen", bytes.copyOf(12))
                .doFinal(bytes, 12, bytes.size - 12)
            val capturedAt = ByteBuffer.wrap(payload).long
            if (capturedAt !in (now - 5_000)..(now + 5_000)) return null
            val jpeg = payload.copyOfRange(8, payload.size)
            require(validJpeg(jpeg))
            return mapOf("capturedAt" to capturedAt, "jpeg" to jpeg)
        } catch (_: Exception) {
            throw IllegalArgumentException("Image invalide. Vérifiez l’association des téléphones.")
        }
    }

    // Validate persisted requests as well, including those received before delivery was supported.
    fun managedPackage(request: JSONObject): String? {
        require(request.has("managedTarget") == request.has("delivery")) { invalid }
        if (!request.has("delivery")) return null
        val id = request.opt("id")
        val name = request.opt("packageName")
        val target = request.opt("managedTarget")
        val date = request.opt("createdAt")
        val size = request.opt("size")
        require(request.opt("delivery") == MANAGED_PLAY && request.opt("source") == "play" &&
            target is String && targetDigest.matches(target) &&
            id is String && managedRequestId.matches(id) && name is String && validManagedPackage(name) &&
            request.opt("sha256") == PlayStore.digest(name) && (date is Int || date is Long) &&
            (date as Number).toLong() in 0L..8_640_000_000_000_000L &&
            (size is Int || size is Long) && (size as Number).toLong() == 0L &&
            request.opt("version") == "" && request.opt("signerSha256") == "") { invalid }
        return name
    }

    fun readRequest(token: String): JSONObject {
        val ordinary = runCatching { open("request", token) }.getOrNull()
        val request = ordinary ?: open("managed-play-request", token)
        require(request.has("delivery") == (ordinary == null)) { invalid }
        if (request.opt("apkOrigin") == "apkcombo" && request.opt("source") == "play") {
            val name = request.optString("packageName")
            require(!request.has("delivery") && !request.has("managedTarget") &&
                request.opt("status") == "pending" && managedRequestId.matches(request.optString("id")) &&
                PlayStore.eligibleForApkCombo(name) && request.opt("sha256") == PlayStore.downloadDigest(name) &&
                request.optLong("size", -1) == 0L && request.opt("version") == "" &&
                request.opt("signerSha256") == "" && request.optLong("createdAt", -1L) in 0L..8_640_000_000_000_000L) { invalid }
            return JSONObject().put("source", "play").put("apkOrigin", "apkcombo")
                .put("id", request.getString("id")).put("status", "pending").put("label", "APKCombo")
                .put("packageName", name).put("sha256", PlayStore.downloadDigest(name))
                .put("createdAt", request.getLong("createdAt")).put("size", 0).put("version", "").put("signerSha256", "")
        }
        if (request.has("apkOrigin")) {
            require(request.opt("apkOrigin") in setOf("fdroid", "apkcombo") && !request.has("source") &&
                !request.has("delivery") && PlayStore.validPackage(request.optString("packageName")) &&
                targetDigest.matches(request.optString("sha256")) &&
                targetDigest.matches(request.optString("signerSha256")) &&
                request.optLong("size") in 1..200L * 1024 * 1024) { invalid }
        }
        require(request.opt("status") == "pending") { invalid }
        managedPackage(request)?.let { name ->
            // Only listing metadata crosses into the inbox. Local publish state is private to this parent.
            return JSONObject().put("source", "play").put("delivery", MANAGED_PLAY)
                .put("managedTarget", request.getString("managedTarget"))
                .put("id", request.getString("id")).put("status", "pending").put("label", "Google Play")
                .put("packageName", name).put("sha256", PlayStore.digest(name))
                .put("createdAt", request.getLong("createdAt")).put("size", 0).put("version", "").put("signerSha256", "")
        }
        if (request.has("source")) {
            val name = request.optString("packageName")
            if (request.optString("source") == "appstore") {
                val digest = MessageDigest.getInstance("SHA-256").digest("appstore:$name".toByteArray()).hex()
                val id = request.optString("id")
                require(Regex("[1-9][0-9]{0,17}").matches(name) &&
                    runCatching { java.util.UUID.fromString(id).toString() }.getOrNull() == id &&
                    request.optString("sha256") == digest && request.optString("label").length in 1..120 &&
                    request.optLong("createdAt", -1L) in 0L..8_640_000_000_000_000L) { invalid }
                // Only authenticated request metadata belongs in the parent inbox.
                return JSONObject().put("source", "appstore").put("id", id).put("status", "pending")
                    .put("label", request.getString("label")).put("packageName", name)
                    .put("sha256", digest).put("createdAt", request.getLong("createdAt"))
                    .put("size", 0).put("version", "").put("signerSha256", "")
            }
            require(request.optString("source") == "play" &&
                (name.isEmpty() || PlayStore.validPackage(name)) &&
                request.optString("sha256") == PlayStore.digest(name)) { invalid }
        }
        // Fields describing a parent's reply must only originate from a validated decision.
        request.remove("groupStore")
        request.remove("managedAnswer")
        request.remove("answer")
        request.remove("sent")
        return request
    }

    fun answer(request: JSONObject, approve: Boolean, now: Long = System.currentTimeMillis(),
               archiveKey: String? = null): String {
        require(!approve || request.optString("source") != "play" ||
            PlayStore.validPackage(request.optString("packageName"))) { "Application non identifiée." }
        val body = JSONObject().put("id", request.getString("id")).put("sha256", request.getString("sha256"))
            .put("approve", approve).put("issued", now)
        if (archiveKey != null) {
            require(approve && !request.has("delivery") && request.optString("source") != "appstore" &&
                request.opt("apkOrigin") != "apkcombo" &&
                targetDigest.matches(archiveKey) && validManagedPackage(request.getString("packageName")))
            body.put("archiveKey", archiveKey).put("packageName", request.getString("packageName"))
                .put("archiveSigner", request.optString("signerSha256"))
        }
        return seal("answer", body)
    }

    fun groupAnswer(listing: GroupListing, archiveKey: String? = null): String {
        require(archiveKey == null || listing.store == "play" && listing.target == null && targetDigest.matches(archiveKey))
        return seal("answer", JSONObject()
            .put("id", listing.id).put("approve", true).put("issued", listing.issued)
            .put("groupStore", listing.store).put("packageName", listing.name)
            .put("sha256", listing.digest).put("managedTarget", listing.target)
            .put("archiveKey", archiveKey))
    }

    fun archiveAnswer(row: JSONObject, key: String): String {
        require(targetDigest.matches(key) && !row.has("source") && validManagedPackage(row.getString("packageName")))
        return seal("answer", JSONObject().put("groupStore", "apk").put("approve", true)
            .put("archiveKey", key).put("archiveSigner", row.getString("signerSha256"))
            .put("id", row.getString("id")).put("issued", row.getLong("createdAt"))
            .put("packageName", row.getString("packageName")).put("sha256", row.getString("sha256"))
            .put("version", row.getString("version")).put("size", row.getLong("size")))
    }

    fun archiveGrant(token: String, stored: Boolean = false): JSONObject {
        val body = open("answer", token)
        if (!stored) issuedAt(body, System.currentTimeMillis())
        val name = body.getString("packageName")
        val signer = body.optString("archiveSigner")
        val group = body.optString("groupStore")
        require(body.opt("approve") == true && !body.has("managedTarget") && validManagedPackage(name) &&
            name !in GoogleSupervision.packages && managedRequestId.matches(body.getString("id")) &&
            targetDigest.matches(body.getString("archiveKey")) && targetDigest.matches(body.getString("sha256")) &&
            (signer.isEmpty() && group in setOf("", "play") && body.getString("sha256") == PlayStore.digest(name) ||
                targetDigest.matches(signer) && group in setOf("", "apk")))
        return body
    }

    fun readGroupPlay(token: String, target: String?, now: Long = System.currentTimeMillis()): GroupListing {
        val body = open("answer", token)
        require(body.opt("groupStore") == "play" && body.opt("approve") == true &&
            body.opt("managedTarget") == target) { invalid }
        return GroupListing(body.getString("id"), "play", body.getString("packageName"),
            body.getString("sha256"), issuedAt(body, now), target)
    }

    class ExpiredManagedApproval : IllegalArgumentException("Accord Google Play géré expiré.")

    // Reconstruct from the exact stored ciphertext, including its original issuance time on retries.
    fun managedPlayProof(id: String, target: String, name: String, answer: String,
                         now: Long = System.currentTimeMillis()): Pair<Long, String> {
        require(managedRequestId.matches(id) && targetDigest.matches(target) && validManagedPackage(name)) { invalid }
        val body = open("answer", answer)
        require(body.opt("id") == id && body.opt("sha256") == PlayStore.digest(name) &&
            body.opt("approve") == true) { invalid }
        val issued = issuedAt(body, now, managed = true)
        val protocol = if (body.has("groupStore")) {
            require(body.opt("groupStore") == "play" && body.opt("managedTarget") == target &&
                body.opt("packageName") == name) { invalid }
            "managed-play/group/v1"
        } else "managed-play/v1"
        val message = listOf(protocol, channel, id.replace("-", ""), target, name, issued.toString(), answer)
            .joinToString("\n")
        return issued to hmac(approvalKey, message).hex()
    }

    private fun issuedAt(response: JSONObject, now: Long, managed: Boolean = false): Long {
        val timestamp = response.opt("issued")
        require(timestamp is Int || timestamp is Long) { invalid }
        val issued = (timestamp as Number).toLong()
        if (managed && issued <= now - 7 * day) throw ExpiredManagedApproval()
        require(issued in (now - 7 * day)..(now + 5 * 60_000L)) {
            "Réponse expirée. Vérifiez la date des deux appareils."
        }
        return issued
    }

    fun readAnswer(token: String, rows: List<Map<String, Any>>, now: Long = System.currentTimeMillis()): Pair<String, Boolean> {
        val response = open("answer", token)
        issuedAt(response, now)
        val id = response.opt("id")
        val digest = response.opt("sha256")
        val approve = response.opt("approve")
        require(id is String && id.isNotBlank() && digest is String && digest.isNotBlank() &&
            approve is Boolean) { invalid }
        require(rows.any {
            it["id"] == id && it["status"] == "pending" && it["sha256"] == digest &&
                (!approve || it["source"] != "play" || PlayStore.validPackage(it["packageName"] as? String ?: ""))
        }) { "La demande correspondante a déjà été traitée ou est inconnue." }
        return id to approve
    }
}
