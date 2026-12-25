package org.familly.mdm

import android.content.Context
import org.json.JSONObject

/** All mutations are executed on MainActivity's single serial worker. */
internal class RemoteApprovals(private val context: Context) {
    private val prefs = context.getSharedPreferences("family_links", Context.MODE_PRIVATE)
    val relay = FamilyRelay(context)
    val push by lazy { ParentPush(context) }
    val linked get() = prefs.contains("local")
    private val queue = ApkQueue(context)
    private val appRules = context.getSharedPreferences("synced_app_policy", Context.MODE_PRIVATE)
    private val childApps = context.getSharedPreferences("remote_app_inventory", Context.MODE_PRIVATE)
    private val handledUninstalls = context.getSharedPreferences("remote_uninstalls", Context.MODE_PRIVATE)

    internal fun local() = FamilyLink.parse(prefs.getString("local", null)
        ?: error("Associez d’abord le téléphone du parent."))
    private fun peer(channel: String) = FamilyLink.parse(prefs.getString("key:$channel", null)
        ?: error("Ce téléphone n’est pas associé."))
    private fun name(channel: String) = prefs.getString("name:$channel", "").orEmpty()
    private fun channels() = prefs.all.keys.filter { it.startsWith("key:") }.map { it.removePrefix("key:") }

    fun screenFrame(channel: String): Map<String, Any>? {
        val phone = peer(channel)
        require(phone.channel == channel) { "Association invalide." }
        val frame = relay.getScreen(channel, phone.relayCredential) ?: return null
        check(prefs.contains("key:$channel")) { "Téléphone retiré." }
        return phone.readScreenFrame(frame)
    }

    fun pairCode(): String {
        if (linked) return local().code
        val link = FamilyLink.generate()
        check(prefs.edit().putString("local", link.code).commit())
        return link.code
    }

    fun addChild(label: String, code: String) {
        val link = FamilyLink.parse(code)
        require(label.trim().length in 1..40) { "Indiquez le nom du téléphone." }
        require(channels().size < 10 || link.channel in channels()) { "Dix téléphones sont déjà associés." }
        check(prefs.edit()
            .putString("key:${link.channel}", link.code)
            .putString("name:${link.channel}", label.trim()).commit())
    }

    fun remove(channel: String) {
        val credential = if (channel == "local") null else peer(channel).relayCredential
        val editor = prefs.edit()
        if (channel == "local") editor.remove("local")
        else {
            require(channel in channels())
            prefs.all.keys.filter { it.endsWith(":$channel") || it.startsWith("item:$channel:") }
                .forEach { editor.remove(it) }
        }
        check(editor.commit())
        if (channel != "local") push.remove(channel, credential!!)
    }

    fun children() = channels().map { channel ->
        val apps = runCatching { org.json.JSONArray(appRules.getString("inventory:$channel", "[]")) }
            .getOrNull()?.let { rows -> (0 until rows.length()).map { i ->
                val row = rows.getJSONObject(i)
                mapOf("packageName" to row.getString("packageName"), "label" to row.getString("label"), "blocked" to row.getBoolean("blocked"))
            } } ?: emptyList()
        mapOf("channel" to channel, "name" to name(channel), "apps" to apps)
    }
    fun relayCredential(channel: String) = peer(channel).relayCredential

    fun request(id: String): String {
        val row = queue.list().firstOrNull { it["id"] == id && it["status"] == "pending" }
            ?: error("Demande inconnue.")
        return local().request(row)
    }

    fun receiveRequest(token: String): String {
        require(token.length <= 8192) { "Message trop long." }
        val channel = token.substringAfter('.').substringBefore('.')
        val request = peer(channel).readRequest(token)
        val id = request.getString("id")
        val key = "item:$channel:$id"
        if (prefs.contains(key)) return id
        val old = inbox().filter { it["channel"] == channel }
        val edit = prefs.edit()
        if (old.size >= 50) {
            val last = old.lastOrNull { it["status"] != "pending" }
                ?: error("Trop de demandes en attente pour cet appareil.")
            edit.remove("item:$channel:${last["id"]}")
        }
        check(edit.putString(key, request.toString()).commit())
        return id
    }

    fun inbox(): List<Map<String, Any>> = prefs.all.entries.filter { it.key.startsWith("item:") }
        .map { (key, value) ->
            val channel = key.split(':')[1]
            val row = JSONObject(value as String)
            row.keys().asSequence().associateWith { row.get(it) } +
                mapOf("child" to name(channel), "channel" to channel)
        }.sortedByDescending { (it["createdAt"] as Number).toLong() }

    fun respond(channel: String, id: String, approve: Boolean): String {
        val key = "item:$channel:$id"
        val row = JSONObject(prefs.getString(key, null) ?: error("Demande inconnue."))
        check(row.getString("status") == "pending") { "Décision déjà enregistrée." }
        val answer = peer(channel).answer(row, approve)
        row.put("status", if (approve) "approved" else "denied").put("answer", answer)
        check(prefs.edit().putString(key, row.toString()).commit())
        return answer
    }

    fun receiveAnswer(token: String) {
        val (id, approve) = local().readAnswer(token, queue.list())
        ApprovedInstaller(context).decide(id, approve)
    }

    fun syncChild(playOnly: Boolean = false) {
        fun rows() = queue.list().filter { !playOnly || it["source"] == "play" }
        val link = local()
        if (!playOnly) {
            val inventory = FamilyPolicy(context).apps()
            relay.put(link.channel, "requests", "${"1".padStart(32, '0')}", link.appInventory(inventory), link.relayCredential)
            for (token in relay.get(link.channel, "answers", link.relayCredential)) {
                if (!token.startsWith("F1.${link.channel}.")) continue
                val policy = runCatching { link.readAppPolicy(token) }.getOrNull() ?: continue
                val previous = appRules.getLong("version", 0L)
                if (policy.first >= previous) {
                    FamilyPolicy(context).applySyncedApps(policy.second)
                    if (policy.first > previous) appRules.edit().putLong("version", policy.first)
                        .putString("rules", JSONObject(policy.second).toString()).commit()
                }
            }
        }
        for (answer in relay.get(link.channel, "answers", link.relayCredential)) {
            // Ignore old, forged and already-applied envelopes individually.
            val decision = runCatching { link.readAnswer(answer, rows()) }.getOrNull() ?: continue
            ApprovedInstaller(context).decide(decision.first, decision.second)
        }
        for (command in relay.get(link.channel, "answers", link.relayCredential)) {
            val decoded = runCatching { link.readUninstallCommand(command) }.getOrNull() ?: continue
            val (id, packageName) = decoded
            if (handledUninstalls.getBoolean(id, false)) continue
            val current = FamilyPolicy(context).apps().any { it["packageName"] == packageName }
            if (!current) {
                handledUninstalls.edit().putBoolean(id, true).apply()
                continue
            }
            handledUninstalls.edit().putBoolean(id, true).apply()
            FamilyPolicy(context).uninstallApp(packageName)
        }
        for (row in rows().filter { it["status"] == "pending" }) {
            val id = (row["id"] as String).replace("-", "")
            relay.put(link.channel, "requests", id, link.request(row), link.relayCredential)
        }
        relay.put(link.channel, "requests", "appinventory0000000000000000000000",
            link.appInventory(FamilyPolicy(context).apps()), link.relayCredential)
    }

    fun syncParent() {
        for (channel in channels()) {
            val credential = peer(channel).relayCredential
            val requests = relay.get(channel, "requests", credential)
            for (token in requests) {
                val inventory = runCatching { peer(channel).readAppInventory(token) }.getOrNull() ?: continue
                appRules.edit().putString("inventory:$channel", JSONObject().put("apps", org.json.JSONArray(inventory.map { JSONObject(it) })).getJSONArray("apps").toString()).apply()
            }
            val stored = JSONObject(appRules.getString("rules:$channel", "{}")!!)
            val allRules = stored.keys().asSequence().associateWith { stored.getBoolean(it) }
            val version = appRules.getLong("version:$channel", 0L).coerceAtLeast(1L)
            val policyId = "${version.toString(16).padStart(32, '0').takeLast(32)}"
            val delivered = relay.get(channel, "answers", credential)
            if (delivered.none { runCatching { peer(channel).readAppPolicy(it).first == version }.getOrDefault(false) }) {
                relay.put(channel, "answers", policyId, peer(channel).appPolicy(allRules, version), credential)
            }
            val requested = mutableSetOf<String>()
            for (token in requests) {
                if (!token.startsWith("F1.$channel.")) continue
                val inventory = runCatching { peer(channel).readAppInventory(token) }.getOrNull()
                if (inventory != null) {
                    childApps.edit().putString(channel, JSONObject(mapOf("apps" to inventory)).toString()).apply()
                    continue
                }
                try { requested.add(receiveRequest(token)) } catch (_: IllegalArgumentException) { continue }
            }
            // A relay restart can lose a response before the child reads it.
            // Re-send the original envelope, preserving its original expiration.
            val answers = inbox().filter { it["channel"] == channel && it.containsKey("answer") }
            if (answers.isEmpty()) continue
            val delivered = relay.get(channel, "answers", credential).toSet()
            for (row in answers) {
                val id = row["id"] as String
                val answer = row["answer"] as String
                if (row["sent"] == true && (id !in requested || answer in delivered)) continue
                relay.put(channel, "answers", id.replace("-", ""), answer, credential)
                val key = "item:$channel:$id"
                val item = JSONObject(prefs.getString(key, null)!!)
                prefs.edit().putString(key, item.put("sent", true).toString()).apply()
            }
        }
        push.sync()
    }

    fun setAppBlocked(packageName: String, blocked: Boolean) {
        error("Choisissez un téléphone enfant pour modifier cette application.")
    }

    fun setChildApp(channel: String, packageName: String, blocked: Boolean) {
        require(channel in channels() && PlayStore.validPackage(packageName))
        val key = "rules:$channel"
        val rules = JSONObject(appRules.getString(key, "{}")!!).put(packageName, blocked)
        val version = maxOf(System.currentTimeMillis(), appRules.getLong("version:$channel", 0L) + 1L)
        check(appRules.edit().putLong("version:$channel", version).putString(key, rules.toString()).commit())
    }

    fun uninstallChildApp(channel: String, packageName: String) {
        require(channel in channels() && PlayStore.validPackage(packageName))
        val key = "uninstall:$channel"
        val names = org.json.JSONArray(appRules.getString(key, "[]")!!)
        if ((0 until names.length()).none { names.getString(it) == packageName }) names.put(packageName)
        check(appRules.edit().putString(key, names.toString()).commit())
    }

    fun childrenWithApps(): List<Map<String, Any>> = children().map { child ->
        val channel = child["channel"] as String
        val stored = childApps.getString(channel, null)
        val apps = if (stored == null) emptyList() else runCatching {
            val rows = JSONObject(stored).getJSONArray("apps")
            (0 until rows.length()).map { i ->
                val row = rows.getJSONObject(i)
                mapOf("packageName" to row.getString("packageName"), "label" to row.getString("label"),
                    "blocked" to row.getBoolean("blocked"))
            }
        }.getOrDefault(emptyList())
        child + mapOf("apps" to apps)
    }

    fun uninstallChildApp(channel: String, packageName: String) {
        val installed = childrenWithApps().firstOrNull { it["channel"] == channel }
            ?: error("Téléphone non associé.")
        val apps = installed["apps"] as List<*>
        require(apps.any { (it as? Map<*, *>)?.get("packageName") == packageName }) {
            "Cette application n’apparaît pas dans la dernière liste reçue. Synchronisez le téléphone."
        }
        val id = java.util.UUID.randomUUID().toString().replace("-", "")
        val link = peer(channel)
        relay.put(channel, "answers", id, link.uninstallCommand(id, packageName), link.relayCredential)
    }
}
