package org.familly.mdm

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import org.json.JSONObject

/** An invalid envelope must not block other decisions. */
internal fun applyDecisions(
    link: FamilyLink,
    answers: List<String>,
    rows: List<Map<String, Any>>,
    decide: (String, Boolean) -> Unit,
) {
    var pending = rows.filter { it["status"] == "pending" }
    var failure: Exception? = null
    for (answer in answers) {
        if (pending.isEmpty()) break
        val (id, approve) = runCatching { link.readAnswer(answer, pending) }.getOrNull() ?: continue
        try {
            decide(id, approve)
        } catch (e: Exception) {
            if (failure == null) failure = e
        }
        pending = pending.filterNot { it["id"] == id }
    }
    failure?.let { throw it }
}

internal class ParentDecision(val id: String, val approve: Boolean, val answer: String)

internal fun <T> latestPolicy(answers: List<String>, read: (String) -> Pair<Long, T>): Pair<Long, T>? =
    answers.mapNotNull { runCatching { read(it) }.getOrNull() }
        .filter { it.first > 0 }.maxByOrNull { it.first }

// Two edits in different tabs may precede the next report from the child.
// Prefer the queued settings only until the phone has applied that version.
internal fun editableSettings(
    report: Map<String, Any>, version: Long, queued: () -> Map<String, Any>,
): Map<String, Any> {
    val applied = (report["deviceVersion"] as? Number)?.toLong() ?: return report
    val time = report["time"] as? Map<*, *> ?: return report
    if (version <= applied) return report
    val settings = queued()
    return report + mapOf(
        "time" to (TimeRules.fromSettings(settings).settings() + ("filter" to (time["filter"] == true))),
        "protected" to (settings.getValue("protected") as Boolean),
    )
}

/** Reconcile only an open request or an unconfirmed local draft, once per request. */
internal fun parentDecisions(
    link: FamilyLink,
    answers: List<String>,
    rows: List<Map<String, Any>>,
): List<ParentDecision> {
    val pending = rows.filter { row ->
        row["channel"] == link.channel && row["sent"] != true &&
            (row["status"] == "pending" || row["answer"] is String)
    }.associate { it["id"] as String to (it + ("status" to "pending")) }.toMutableMap()
    val decisions = mutableListOf<ParentDecision>()
    for (answer in answers) {
        if (pending.isEmpty()) break
        val (id, approve) = runCatching { link.readAnswer(answer, pending.values.toList()) }
            .getOrNull() ?: continue
        pending.remove(id)
        decisions.add(ParentDecision(id, approve, answer))
    }
    return decisions
}

// A previous version may still have queued an approval for a file.
// Preserve the history and allow refusals, without exporting or retrying it.
internal fun maySendDecision(row: JSONObject) = row.opt("status") != "approved" ||
    (!row.has("apkOrigin") && row.opt("source") in setOf("play", "appstore"))

/** All mutations are executed on MainActivity's single serial worker. */
internal class RemoteApprovals(private val context: Context, private val console: Boolean = false) {
    private companion object {
        val statusNetwork = Executors.newSingleThreadExecutor()
        // Accessed only from MainActivity.worker, including completion callbacks.
        val nextStatusCheck = mutableMapOf<String, Long>()
    }

    private fun store(name: String) = context.getSharedPreferences(
        if (console) "parent_console_$name" else name, Context.MODE_PRIVATE)
    private val prefs = store("family_links")
    val relay = FamilyRelay(context, console)
    val push by lazy { ParentPush(context) }
    val linked get() = prefs.contains("local")
    val syncSeconds get() = prefs.getInt("syncSeconds", FamilyRelay.DEFAULT_SYNC_SECONDS)
        .coerceIn(FamilyRelay.syncRange)
    fun setSyncSeconds(seconds: Int) {
        require(seconds in FamilyRelay.syncRange) { "Choisissez un délai de 2 à 30 secondes." }
        check(prefs.edit().putInt("syncSeconds", seconds).commit())
    }

    // Only advance after a successful sync, never just because a signal was received.
    private val requestTags = ConcurrentHashMap<String, String>()

    fun subscribe(channel: String): Boolean? {
        val server = relay.server
        val credential = peer(channel).relayCredential
        val tag = relay.subscribe(channel, "requests", credential, server, requestTags[channel], syncSeconds)
            ?: return null
        check(server == relay.server && peer(channel).relayCredential == credential)
        // A second parent can answer without changing the child's requests ETag.
        return tag != requestTags[channel] || inbox().any {
            it["channel"] == channel && it["sent"] != true
        }
    }
    private val queue = PlayRequests(context)
    private val appRules = store("synced_app_policy")
    private val handledUninstalls = context.getSharedPreferences("remote_uninstalls", Context.MODE_PRIVATE)

    private fun JSONObject.toMap(): Map<String, Any> = keys().asSequence().associateWith { key ->
        when (val value = get(key)) {
            is JSONObject -> value.toMap()
            is org.json.JSONArray -> (0 until value.length()).map { index ->
                when (val item = value.get(index)) {
                    is JSONObject -> item.toMap()
                    else -> item
                }
            }
            else -> value
        }
    }

    internal fun local() = FamilyLink.parse(prefs.getString("local", null)
        ?: error("Associez d’abord le téléphone du parent."))
    private fun peer(channel: String) = FamilyLink.parse(prefs.getString("key:$channel", null)
        ?: error("Ce téléphone n’est pas associé."))
    private fun name(channel: String) = prefs.getString("name:$channel", "").orEmpty()
    private fun channels() = prefs.all.keys.filter { it.startsWith("key:") }.map { it.removePrefix("key:") }

    fun screenFrame(channel: String, previous: String?): Map<String, Any>? {
        val phone = peer(channel)
        require(phone.channel == channel) { "Association invalide." }
        val update = relay.getScreen(channel, phone.relayCredential, previous) ?: return null
        check(prefs.contains("key:$channel")) { "Téléphone retiré." }
        val frame = update.frame ?: return mapOf("unchanged" to true)
        val decoded = phone.readScreenFrame(frame) ?: return null
        return if (update.tag == null) decoded else decoded + ("tag" to update.tag)
    }

    fun inviteScreen(channel: String): String {
        check(relay.configured && !prefs.getBoolean("ios:$channel", false)) { "Partage indisponible." }
        val phone = peer(channel)
        val (id, invitation) = phone.screenInvitation()
        relay.put(phone.channel, "answers", ScreenInvitation.SLOT, invitation, phone.relayCredential)
        return id
    }

    fun screenReply(channel: String, id: String): Boolean? {
        val phone = peer(channel)
        val messages = relay.get(phone.channel, "requests", phone.relayCredential)
        return phone.screenReplyFor(messages, id)
    }

    private val invitations by lazy { ScreenInvitations(context) }

    fun pendingScreenInvite() = if (linked && relay.configured) invitations.pending(local(), relay.server) else null

    fun answerScreenInvite(id: String, accepted: Boolean) {
        val link = local()
        val server = relay.server
        invitations.consume(link, server, id)
        // Never block the Android consent callback on a network round trip.
        MainActivity.worker.execute {
            runCatching {
                if (linked && local().channel == link.channel && relay.configured && relay.server == server) {
                    relay.put(link.channel, "requests", ScreenInvitation.SLOT,
                        link.screenReply(id, accepted), link.relayCredential)
                }
            }
        }
    }

    fun pairCode(): String {
        if (linked) return local().code
        val link = FamilyLink.generate()
        check(prefs.edit().putString("local", link.code).commit())
        return link.code
    }

    fun familyDevices(parent: Boolean): List<Map<String, String>> {
        if (!parent) {
            val wasLinked = linked
            val code = pairCode()
            if (!wasLinked && relay.configured) PlaySyncJob.refresh(context)
            return listOf(mapOf("code" to code, "channel" to local().channel, "platform" to "android"))
        }
        return channels().map { channel ->
            mapOf("name" to name(channel), "code" to peer(channel).code, "channel" to channel,
                "platform" to if (prefs.getBoolean("ios:$channel", false)) "ios" else "android")
        }
    }

    fun familyRelay(server: String?, parent: Boolean) {
        val enabled = parent && !console && push.enabled
        val changed = relay.configureFamily(server) {
            if (parent && !console) push.disconnect()
        }
        if (changed) {
            if (!parent) invitations.clear()
            requestTags.clear()
            if (enabled) push.enable()
        }
    }

    fun familyApply(devices: List<*>, removeChannels: List<*>, server: String?) {
        val existing = channels().toSet()
        val changes = FamilyImport(existing, devices, removeChannels)
        familyRelay(server, parent = true)
        changes.removals.forEach(::remove)
        for (device in changes.additions) {
            addChild(device.name, device.link.code, device.platform)
        }
        if (!console && push.enabled && changes.additions.any { it.link.channel !in existing }) push.sync()
    }

    fun forgetConsole() {
        check(console)
        requestTags.clear()
        check(prefs.edit().clear().commit())
        check(appRules.edit().clear().commit())
        relay.configure("", "")
    }

    fun addChild(label: String, code: String, platform: String? = null) {
        val link = FamilyLink.parse(code)
        require(label.trim().length in 1..40) { "Indiquez le nom du téléphone." }
        require(channels().size < 10 || link.channel in channels()) { "Dix téléphones sont déjà associés." }
        if (prefs.getString("key:${link.channel}", null) == link.code && name(link.channel) == label.trim() &&
            (platform == null || prefs.getBoolean("ios:${link.channel}", false) == (platform == "ios"))) return
        val edit = prefs.edit()
            .putString("key:${link.channel}", link.code)
            .putString("name:${link.channel}", label.trim())
        if (platform != null) edit.putBoolean("ios:${link.channel}", platform == "ios")
        check(edit.commit())
    }

    fun remove(channel: String) {
        require(!console || channel != "local")
        val credential = if (channel == "local") null else peer(channel).relayCredential
        val editor = prefs.edit()
        if (channel == "local") editor.remove("local").remove("localResetNonce")
        else {
            require(channel in channels())
            prefs.all.keys.filter { it.endsWith(":$channel") || it.startsWith("item:$channel:") }
                .forEach { editor.remove(it) }
        }
        check(editor.commit())
        if (channel == "local") {
            invitations.clear()
            ArchiveSync.clear(context)
            AppSync.state(context).edit().clear().commit()
            ChildAlerts.clear(context)
            ChildNotices(context).clear()
        }
        if (channel == "local" && ScreenTime.managed(context)) {
            ScreenTime.forgetShared(context)
            ScreenTime.updateAccess(context, DeviceAccess())
            FamilyPolicy(context).refreshProfileApps()
        }
        if (channel != "local") {
            requestTags.remove(channel)
            if (!console) push.remove(channel, credential!!)
        }
    }

    fun children() = channels().map { channel ->
        val apps = runCatching { org.json.JSONArray(appRules.getString("inventory:$channel", "[]")!!) }
            .getOrNull()?.let { rows -> (0 until rows.length()).map { i ->
                val row = rows.getJSONObject(i)
                mapOf("packageName" to row.getString("packageName"), "label" to row.getString("label"), "blocked" to row.getBoolean("blocked"), "system" to row.optBoolean("system"))
            } } ?: emptyList()
        val settings = runCatching {
            val report = JSONObject(appRules.getString("device-state:$channel", "{}")!!).toMap()
            editableSettings(report, appRules.getLong("profile-version:$channel", 0L)) {
                JSONObject(appRules.getString("profile:$channel", null)!!).toMap()
            }
        }.getOrDefault(emptyMap())
        val access = childAccess(channel)
        mapOf("channel" to channel, "name" to name(channel), "apps" to apps, "settings" to settings,
            "platform" to if (prefs.getBoolean("ios:$channel", false)) "ios" else "android",
            "managedPlay" to prefs.contains("managedTarget:$channel"),
            "canFactoryReset" to (childResetNonce(channel) != null),
            "autoUpdates" to childUpdates(channel).allowed,
            "autoUpdatesPending" to prefs.getBoolean("updatesPending:$channel", false),
            "accessBlocked" to access.blocked, "accessPending" to prefs.getBoolean("accessPending:$channel", false))
    }
    fun relayCredential(channel: String) = peer(channel).relayCredential

    fun request(id: String): String {
        val row = queue.list().firstOrNull { it["id"] == id && it["status"] == "pending" }
            ?: error("Demande inconnue.")
        check(row["delivery"] != FamilyLink.MANAGED_PLAY) { "Cette demande nécessite le relais familial." }
        return local().request(row)
    }

    fun receiveRequest(token: String): String {
        require(token.length <= 8192) { "Message trop long." }
        val channel = token.substringAfter('.').substringBefore('.')
        val request = peer(channel).readRequest(token)
        val id = request.opt("id")
        require(id is String && runCatching { java.util.UUID.fromString(id).toString() }.getOrNull() == id &&
            (request.opt("sha256") as? String)?.matches(Regex("[0-9a-f]{64}")) == true &&
            request.opt("createdAt") is Number) { "Demande invalide." }
        require(!request.has("delivery") || !prefs.getBoolean("ios:$channel", false)) {
            "Google Play géré nécessite un appareil Android."
        }
        val key = "item:$channel:$id"
        prefs.getString(key, null)?.let {
            val stored = JSONObject(it)
            require(stored.opt("delivery") == request.opt("delivery") &&
                stored.opt("managedTarget") == request.opt("managedTarget") &&
                (!request.has("delivery") || stored.opt("packageName") == request.opt("packageName"))) {
                "La demande d’installation a changé."
            }
            return id
        }
        val edit = makeRoom(channel)
        if (request.optString("source") == "appstore") edit.putBoolean("ios:$channel", true)
        check(edit.putString(key, request.toString()).commit())
        return id
    }

    private fun makeRoom(channel: String): android.content.SharedPreferences.Editor {
        val old = inbox().filter { it["channel"] == channel }
        val edit = prefs.edit()
        if (old.size >= 50) {
            val last = old.lastOrNull { it["status"] != "pending" &&
                (it["delivery"] != FamilyLink.MANAGED_PLAY && it["groupStore"] == null || it["sent"] == true) }
                ?: error("Trop de demandes en attente pour cet appareil.")
            edit.remove("item:$channel:${last["id"]}")
        }
        return edit
    }

    fun inbox() = inbox(forSync = false)

    private fun inbox(forSync: Boolean): List<Map<String, Any>> = prefs.all.entries.filter { it.key.startsWith("item:") }
        .map { (key, value) ->
            val channel = key.split(':')[1]
            val row = JSONObject(value as String)
            // Only locally confirmed approvals can be retried. Never expose them for clipboard export.
            val localApproval = row.remove("managedAnswer")
            if (row.opt("delivery") == FamilyLink.MANAGED_PLAY && row.opt("status") == "approved") {
                row.remove("answer")
                if (forSync && localApproval is String) row.put("answer", localApproval)
            }
            if (!maySendDecision(row)) row.remove("answer")
            row.keys().asSequence().associateWith { row.get(it) } +
                mapOf("child" to name(channel), "channel" to channel)
        }.sortedByDescending { (it["createdAt"] as Number).toLong() }

    private fun requireManagedPlaySession(channel: String) {
        check(!prefs.getBoolean("ios:$channel", false)) { "Google Play géré nécessite un appareil Android." }
        check(MainActivity.foreground?.parentSession == true) { "Déverrouillez l’espace parent." }
        check(relay.configured) { "Configurez le relais familial pour utiliser Google Play géré." }
    }

    fun managedPlayStatus(channel: String, id: String): String? {
        requireManagedPlaySession(channel)
        val row = JSONObject(prefs.getString("item:$channel:$id", null) ?: error("Demande inconnue."))
        check(row.opt("delivery") == FamilyLink.MANAGED_PLAY && row.opt("status") == "approved" &&
            row.optBoolean("sent")) { "Accord en attente de synchronisation." }
        return relay.managedPlayStatus(peer(channel), id, relay.server)
    }

    fun respond(channel: String, id: String, approve: Boolean): String? {
        val key = "item:$channel:$id"
        val row = JSONObject(prefs.getString(key, null) ?: error("Demande inconnue."))
        check(row.getString("status") == "pending") { "Décision déjà enregistrée." }
        val link = peer(channel)
        val managed = approve && link.managedPackage(row) != null
        if (managed) requireManagedPlaySession(channel)
        check(!approve || !row.has("apkOrigin") && row.opt("source") in setOf("play", "appstore")) { "Demandez une fiche de la boutique." }
        val answer = link.answer(row, approve)
        row.put("status", if (approve) "approved" else "denied")
            .put(if (managed) "managedAnswer" else "answer", answer)
        check(prefs.edit().putString(key, row.toString()).commit())
        // Persist first so syncParent can retry the same decision after a lost response.
        if (managed || relay.configured) publishDecision(link, id, answer)
        return if (managed) null else answer
    }

    fun shareApproval(channel: String, from: String, id: String, managed: Boolean) {
        require(channel != from && from in channels() && FamilyLink.managedRequestId.matches(id))
        check(relay.configured)
        val link = peer(channel)
        val original = JSONObject(prefs.getString("item:$from:$id", null) ?: error("Demande inconnue."))
        val target = prefs.getString("managedTarget:$channel", null)
        check(managed == (target != null)) { "Le mode d’installation a changé." }
        if (managed) requireManagedPlaySession(channel)
        val ios = prefs.getBoolean("ios:$channel", false)
        val listing = GroupListing.fromApproval(original, ios, target)
        val answer = link.groupAnswer(listing)
        val row = JSONObject(listing.row()).put("groupStore", listing.store)
        val requestId = row.getString("id")
        row.put("status", "approved").put(if (managed) "managedAnswer" else "answer", answer)
        check(makeRoom(channel).putString("item:$channel:$requestId", row.toString()).commit())
        publishDecision(link, requestId, answer)
    }

    private fun mergeDecisions(link: FamilyLink, delivered: List<String>) {
        val decisions = parentDecisions(link, delivered, inbox(forSync = true))
        if (decisions.isEmpty()) return
        val edit = prefs.edit()
        for (decision in decisions) {
            val key = "item:${link.channel}:${decision.id}"
            val row = JSONObject(prefs.getString(key, null)!!)
            row.put("status", if (decision.approve) "approved" else "denied").put("sent", true)
            if (row.opt("delivery") == FamilyLink.MANAGED_PLAY) {
                // A competing parent's install order must not become our own order.
                if (row.opt("managedAnswer") != decision.answer) row.remove("managedAnswer")
                if (row.opt("answer") != decision.answer) row.remove("answer")
            } else {
                row.put("answer", decision.answer)
            }
            edit.putString(key, row.toString())
        }
        check(edit.commit())
    }

    private fun publishDecision(link: FamilyLink, id: String, answer: String) {
        val key = "item:${link.channel}:$id"
        val row = JSONObject(prefs.getString(key, null)!!)
        try {
            // A conflict earlier in this batch may already have superseded the draft.
            val managed = link.managedPackage(row)
            if (managed != null && row.opt("status") == "approved") {
                if (row.opt("managedAnswer") != answer) return
                requireManagedPlaySession(link.channel)
                relay.putManagedPlay(link, id, row.getString("managedTarget"), managed, answer)
            } else {
                if (row.opt("answer") != answer) return
                relay.put(link.channel, "answers", id.replace("-", ""), answer, link.relayCredential)
            }
        } catch (conflict: FamilyRelay.DecisionConflict) {
            // A concurrent reply won. If the read fails the next sync will reconcile the draft.
            runCatching { mergeDecisions(link, relay.get(link.channel, "answers", link.relayCredential)) }
            throw conflict
        }
        check(prefs.edit().putString(key, row.put("sent", true).toString()).commit())
    }

    fun receiveAnswer(token: String) {
        val rows = queue.list()
        val (id, approve) = local().readAnswer(token, rows)
        check(rows.none { it["id"] == id && it["delivery"] == FamilyLink.MANAGED_PLAY }) {
            "Synchronisez le téléphone avec le relais pour recevoir cette décision."
        }
        PlayDecisions(context).decide(id, approve)
    }

    // Keep status lookups off the policy worker. A missing result must not delay other decisions.
    fun refreshManagedPlay(link: FamilyLink) {
        val ids = runCatching {
            queue.list().filter { it["source"] == "play" && it["delivery"] == FamilyLink.MANAGED_PLAY &&
                it["status"] == "approved" }.map { it["id"] as String }.toSet()
        }.getOrNull() ?: return
        nextStatusCheck.keys.retainAll(ids)
        if (ids.isEmpty()) return
        val server = runCatching { relay.server }.getOrNull() ?: return
        fun samePair() = linked && local().channel == link.channel && relay.configured && relay.server == server
        for (id in ids) {
            if (SystemClock.elapsedRealtime() < (nextStatusCheck[id] ?: 0L)) continue
            nextStatusCheck[id] = Long.MAX_VALUE // in flight
            statusNetwork.execute {
                val status = runCatching {
                    if (samePair()) relay.managedPlayStatus(link, id, server) else null
                }.getOrNull()
                MainActivity.worker.execute {
                    nextStatusCheck.remove(id)
                    runCatching {
                        if (!samePair()) return@runCatching
                        // Applied is terminal for the relay. The package callback still has to confirm installation.
                        nextStatusCheck[id] = when (status) {
                            "applied" -> Long.MAX_VALUE
                            "queued" -> SystemClock.elapsedRealtime() + 15_000L
                            else -> SystemClock.elapsedRealtime() + 60_000L
                        }
                        if (status == "failed" && queue.transition(id, "approved", "failed",
                            "Autorisation refusée par le service de gestion. Contactez l’administrateur.")) {
                            Handler(Looper.getMainLooper()).post { MainActivity.foreground?.requestsChanged() }
                        }
                    }
                }
            }
        }
    }

    private fun childResetNonce(channel: String): String? =
        if (prefs.getBoolean("ios:$channel", false) || prefs.contains("managedTarget:$channel")) null
        else prefs.getString("resetNonce:$channel", null)

    fun factoryResetChild(channel: String, expectedName: String) {
        check(relay.configured) { "Configurez le relais familial." }
        val link = peer(channel)
        val nonce = childResetNonce(channel)
        check(channel == link.channel && name(channel) == expectedName && nonce != null) {
            "Vérifiez l’appareil et synchronisez ses réglages avant de réinitialiser."
        }
        // Never save or automatically retry a destructive command.
        relay.put(channel, "answers", FamilyLink.RESET_SLOT, link.factoryReset(nonce), link.relayCredential)
    }

    fun sendChildMessage(channel: String, text: String) {
        check(relay.configured) { "Configurez le relais familial." }
        val link = peer(channel)
        val (id, message) = link.childMessage(text)
        relay.put(link.channel, "answers", id, message, link.relayCredential)
    }

    fun applyAnswers(link: FamilyLink, answers: List<String>) {
        val decisions = PlayDecisions(context)
        applyDecisions(link, answers, queue.list(), decisions::decide)
        val target = ManagedPlay.target(context)
        for (token in answers) {
            val listing = runCatching { link.readGroupPlay(token, target) }.getOrNull() ?: continue
            decisions.approveGroup(listing)
        }
    }

    private var lastReceipt: DeviceAccess? = null

    private fun reportAccess(link: FamilyLink, access: DeviceAccess) {
        relay.put(link.channel, "requests", DeviceAccess.MESSAGE_ID,
            link.deviceAccess(access, receipt = true), link.relayCredential)
        lastReceipt = access
    }

    // Access commands must also work with an empty install queue and while in lock task mode.
    fun applyAccess(link: FamilyLink, answers: List<String>) {
        if (!ScreenTime.managed(context)) return
        val command = link.latestAccess(answers) ?: return
        ScreenTime.updateAccess(context, command)
        val access = ScreenTime.sample(context).access
        if (lastReceipt != access) reportAccess(link, access)
    }

    fun restoreAccess(): String {
        check(ScreenTime.managed(context))
        val access = ScreenTime.sample(context).access
        if (!access.blocked) return "Le blocage est déjà levé."
        val restored = access.next(false)
        ScreenTime.updateAccess(context, restored)
        if (linked && relay.configured && runCatching { reportAccess(local(), restored) }.isFailure) {
            return "Blocage levé sur ce téléphone. Les autres appareils seront informés à la reconnexion."
        }
        return "Blocage parental levé."
    }

    private var lastUpdatesReport: AutomaticUpdates? = null

    fun reportLocalTime() {
        if (linked && relay.configured && ScreenTime.managed(context)) {
            reportSettings(local(), FamilyPolicy(context))
        }
    }

    private fun reportSettings(link: FamilyLink, policy: FamilyPolicy) {
        val updates = policy.automaticUpdates
        val state = mutableMapOf<String, Any>("protected" to policy.enabled,
            "deviceVersion" to appRules.getLong("deviceVersion", 0L),
            "autoUpdates" to updates.allowed, "autoUpdatesVersion" to updates.version,
            "time" to (ScreenTime.snapshot(context, true) - "profiles"))
        if (policy.canFactoryReset) {
            state["resetNonce"] = prefs.getString("localResetNonce", null) ?: FamilyLink.newResetNonce().also {
                check(prefs.edit().putString("localResetNonce", it).commit())
            }
        }
        val maintenance = mapOf(
            "version" to "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
            "managedUpdates" to ManagedUpdate.available(policy),
            "appUpdate" to ManagedUpdate.snapshot(context),
            "catalog" to runCatching { ExerciseUpdates.snapshot(context) }.getOrNull(),
            "playClicks" to PlayAttemptService.enabled(context),
            "resetPermission" to (policy.resetAccess == FactoryResetAccess.NEEDS_PERMISSION),
        )
        // Never displace the profile acknowledgement with optional status.
        val profiles = mapOf("profiles" to ScreenTime.profileReport(context))
        val extra = mapOf("maintenance" to maintenance)
        val report = sequenceOf(state + profiles + extra, state + profiles, state + extra, state)
            .map(link::deviceState).first { it.length <= 8192 }
        relay.put(link.channel, "requests", "00000000000000000000000000000002", report, link.relayCredential)
        lastUpdatesReport = updates
    }

    private fun applyUpdates(link: FamilyLink, answers: List<String>, report: Boolean) {
        val command = link.latestUpdates(answers) ?: return
        if (!ScreenTime.managed(context)) return
        val policy = FamilyPolicy(context)
        if (command.version > policy.automaticUpdates.version) {
            policy.setAutomaticUpdates(command)
            ScreenTimeService.refresh(context)
            android.os.Handler(android.os.Looper.getMainLooper()).post { MainActivity.foreground?.requestsChanged() }
        }
        if (report && lastUpdatesReport != policy.automaticUpdates) reportSettings(link, policy)
    }

    fun syncChild(requestsOnly: Boolean = false, received: List<String>? = null) {
        val link = local()
        val answers = received ?: relay.get(link.channel, "answers", link.relayCredential)
        if (relay.configured && ScreenTime.managed(context) &&
            link.consumeFactoryReset(answers, prefs.getString("localResetNonce", null)) {
                prefs.edit().remove("localResetNonce").commit()
            }) {
            FamilyPolicy(context).factoryReset()
            return
        }
        runCatching { invitations.receive(link, relay.server, answers) }
        // Independent of the install queue, access state and successful policy reports.
        val notices = answers.mapNotNull { runCatching { link.readChildMessage(it) }.getOrNull() }
        val receivedNotices = runCatching { ChildAlerts.receive(context, notices) }
        // Enforce parental access before any update checks, installation decisions or settings reports.
        applyAccess(link, answers)
        if (ScreenTime.managed(context)) {
            applyMaintenance(link, answers)
            for (token in answers) {
                val reset = runCatching { link.readTimeReset(token) }.getOrNull() ?: continue
                ScreenTime.resetTime(context, reset)
            }
        }
        applyUpdates(link, answers, report = requestsOnly)
        if (!requestsOnly) {
            val familyPolicy = FamilyPolicy(context)
            if (familyPolicy.owner) {
                for (token in answers) {
                    val edit = runCatching { link.readChildProfiles(token) }.getOrNull() ?: continue
                    ScreenTime.setProfiles(context, edit.getValue("revision") as String,
                        edit.getValue("children") as List<*>)
                }
                for (token in answers) {
                    if (!token.startsWith("F1.${link.channel}.")) continue
                    val policy = runCatching { link.readAppPolicy(token) }.getOrNull() ?: continue
                    val previous = appRules.getLong("version", 0L)
                    if (policy.first >= previous) {
                        check(AppSync.state(context).edit()
                            .putStringSet("blocked", policy.second.filterValues { it }.keys).commit())
                        familyPolicy.applySyncedApps(policy.second)
                        if (policy.first > previous) appRules.edit().putLong("version", policy.first).commit()
                    }
                }
                for (token in answers) {
                    val (version, settings) = runCatching { link.readDeviceSettings(token) }.getOrNull() ?: continue
                    val previous = appRules.getLong("deviceVersion", 0L)
                    if (version <= previous) continue
                    ScreenTime.configure(context, TimeRules.fromSettings(settings))
                    familyPolicy.setProtection(settings["protected"] as Boolean)
                    ScreenTimeService.refresh(context)
                    appRules.edit().putLong("deviceVersion", version).commit()
                }
            }
        }
        applyAnswers(link, answers)
        refreshManagedPlay(link)
        receivedNotices.getOrThrow()
        for (row in queue.list().filter { it["status"] == "pending" }) {
            val id = (row["id"] as String).replace("-", "")
            relay.put(link.channel, "requests", id, link.request(row), link.relayCredential)
        }
        // A managed tablet can be the target of an approval before its first request.
        ManagedPlay.target(context)?.let { target ->
            relay.put(link.channel, "requests", "00000000000000000000000000000002",
                link.deviceState(mapOf("managedTarget" to target)), link.relayCredential)
        }
        if (requestsOnly) return
        val familyPolicy = FamilyPolicy(context)
        for (command in answers) {
            val (id, packageName) = runCatching { link.readUninstallCommand(command) }.getOrNull() ?: continue
            if (handledUninstalls.getBoolean(id, false)) continue
            if (familyPolicy.owner && familyPolicy.apps().any { it["packageName"] == packageName && it["system"] != true }) {
                familyPolicy.uninstallApp(packageName)
            }
            handledUninstalls.edit().putBoolean(id, true).apply()
        }
        if (familyPolicy.owner) {
            val state = AppSync.state(context)
            val commands = answers.mapNotNull { runCatching { link.readInstallCommand(it) }.getOrNull() }
            for (command in commands.sortedByDescending { it.issued }) {
                val key = "install:${command.name}"
                if (state.getLong(key, 0) >= command.issued) continue
                // Consume before running. A retained message cannot undo a later uninstall.
                check(state.edit().putLong(key, command.issued).commit())
                if (command.url == null) {
                    PlayDecisions(context).approveGroup(command.listing())
                } else {
                    AppSync.install(context, command, link, relay.server)
                }
            }
            // Confirm settings even if the application inventory exceeds the relay limit.
            reportSettings(link, familyPolicy)
            val inventory = familyPolicy.apps()
            AppSync.refresh(context)
            val pages = link.inventoryPages(inventory)
            for (index in pages.indices.reversed()) {
                val slot = if (index == 0) "00000000000000000000000000000001" else
                    "ba" + index.toString(16).padStart(30, '0')
                relay.put(link.channel, "requests", slot, pages[index], link.relayCredential)
            }
        }
    }

    fun maintainChild(channel: String, name: String) {
        val link = peer(channel)
        val action = DeviceMaintenance.parse(name)
        check(relay.configured && !prefs.getBoolean("ios:$channel", false) &&
            !prefs.contains("managedTarget:$channel") &&
            JSONObject(appRules.getString("device-state:$channel", "{}")!!).has("maintenance")) {
            "Synchronisez d’abord cet Android géré."
        }
        relay.put(channel, "answers", action.slot, link.maintenance(action), link.relayCredential)
    }

    private fun applyMaintenance(link: FamilyLink, answers: List<String>) {
        val server = relay.server
        for (token in answers) {
            val request = runCatching { link.readMaintenance(token) }.getOrNull() ?: continue
            val action = request.action
            val key = "maintenance:${link.channel}:${action.wire}"
            // The mailbox retains commands. Commit before dispatch, including
            // across restarts, so a replay cannot clear later history.
            if (!request.fresh(System.currentTimeMillis(), prefs.getLong(key, 0))) continue
            check(prefs.edit().putLong(key, request.issued).commit())
            if (action == DeviceMaintenance.HISTORY) {
                queue.clearHistory(request.issued)
                continue
            }
            val worker = if (action == DeviceMaintenance.CATALOG) ExerciseUpdates.worker else MainActivity.updateWorker
            worker.execute {
                fun current() = runCatching {
                    linked && local().channel == link.channel && relay.configured &&
                        relay.server == server && ScreenTime.managed(context)
                }.getOrDefault(false)
                if (!current()) return@execute
                runCatching {
                    when (action) {
                        DeviceMaintenance.CATALOG -> ExerciseUpdates.checkForUpdates(context, manual = true)
                        DeviceMaintenance.CHECK -> ManagedUpdate(context).checkForUpdate()
                        DeviceMaintenance.UPDATE -> if (FamilyPolicy(context).guarded) {
                            ManagedUpdate(context).run(manual = true)
                        }
                        DeviceMaintenance.HISTORY -> Unit
                    }
                    Unit
                }
                MainActivity.worker.execute {
                    runCatching { if (current()) reportLocalTime() }
                }
            }
        }
    }

    fun syncParent(only: String? = null) {
        var managedError: RuntimeException? = null
        for (channel in only?.let { listOf(it) } ?: channels()) {
            val link = peer(channel)
            val credential = link.relayCredential
            var tag: String? = null
            val requests = relay.get(channel, "requests", credential) { tag = it }
            val requested = mutableSetOf<String>()
            for (token in requests) {
                if (!token.startsWith("F1.$channel.")) continue
                try { requested.add(receiveRequest(token)) } catch (_: IllegalArgumentException) { continue }
            }
            val delivered = relay.get(channel, "answers", credential)
            mergeDecisions(link, delivered)
            // A relay restart can lose a response before the child reads it.
            // Re-send the original envelope, preserving its original expiration.
            for (row in inbox(forSync = true).filter { it["channel"] == channel && it.containsKey("answer") }) {
                val id = row["id"] as String
                val answer = row["answer"] as String
                if (row["sent"] == true && (id !in requested || answer in delivered)) continue
                try {
                    publishDecision(link, id, answer)
                } catch (_: FamilyRelay.DecisionConflict) {
                    // The winner is reconciled in publishDecision. Continue with unrelated requests.
                } catch (_: FamilyLink.ExpiredManagedApproval) {
                    // Never refresh an expired order. Only a new parent action can create another one.
                    val key = "item:$channel:$id"
                    val current = JSONObject(prefs.getString(key, null) ?: continue)
                    if (current.optBoolean("sent") || current.opt("managedAnswer") != answer) continue
                    if (answer in delivered) {
                        current.put("sent", true)
                    } else {
                        if (current.has("groupStore")) {
                            check(prefs.edit().remove(key).commit())
                            continue
                        }
                        current.remove("managedAnswer")
                        current.remove("sent")
                        current.put("status", "pending")
                    }
                    check(prefs.edit().putString(key, current.toString()).commit())
                } catch (e: RuntimeException) {
                    if (row["delivery"] != FamilyLink.MANAGED_PLAY || row["status"] != "approved" ||
                        MainActivity.foreground?.parentSession != true) throw e
                    // A missing binding or expired approval must not block other requests and policies.
                    if (managedError == null) managedError = e
                }
            }
            runCatching { link.readInventory(requests) }.getOrNull()?.let { inventory ->
                appRules.edit().putString("inventory:$channel", JSONObject().put("apps", org.json.JSONArray(inventory.map { JSONObject(it) })).getJSONArray("apps").toString()).apply()
            }
            for (token in requests) {
                val report = runCatching { link.readDeviceState(token) }.getOrNull() ?: continue
                prefs.edit().putString("resetNonce:$channel", report["resetNonce"] as? String).apply()
                if (report["platform"] == "ios") {
                    prefs.edit().putBoolean("ios:$channel", true).apply()
                    continue
                }
                val target = report["managedTarget"] as? String
                prefs.edit().putString("managedTarget:$channel", target).apply()
                if (target != null) continue
                val updates = AutomaticUpdates((report["autoUpdatesVersion"] as Number).toLong(),
                    report["autoUpdates"] as Boolean)
                if (updates.version >= childUpdates(channel).version) saveUpdates(channel, updates, pending = false)
                appRules.edit().putString("device-state:$channel", JSONObject(report - "resetNonce").toString()).apply()
            }
            val sent = link.latestUpdates(delivered)
            val updates = childUpdates(channel)
            if (sent != null && sent.version > updates.version) {
                saveUpdates(channel, sent, pending = true)
            } else if (prefs.getBoolean("updatesPending:$channel", false) && sent != updates) {
                sendUpdates(link, updates)
            }
            syncAccess(link, requests, delivered)
            syncPolicies(link, delivered)
            tag?.let { requestTags[channel] = it } ?: requestTags.remove(channel)
        }
        if (!console) push.sync(only)
        managedError?.let { throw it }
    }

    /** A freshly paired parent has no policy to publish. Import newer rules before future edits. */
    private fun syncPolicies(link: FamilyLink, delivered: List<String>) {
        val channel = link.channel
        val apps = latestPolicy(delivered, link::readAppPolicy)
        val version = appRules.getLong("version:$channel", 0L)
        if (apps != null && apps.first > version) {
            check(appRules.edit().putLong("version:$channel", apps.first)
                .putString("rules:$channel", JSONObject(apps.second).toString()).commit())
        } else if (version > (apps?.first ?: 0L)) {
            val stored = JSONObject(appRules.getString("rules:$channel", null)!!)
            val rules = stored.keys().asSequence().associateWith { stored.getBoolean(it) }
            relay.put(channel, "answers", version.toString(16).padStart(32, '0'),
                link.appPolicy(rules, version), link.relayCredential)
        }
        val profile = latestPolicy(delivered, link::readDeviceSettings)
        val settingsVersion = appRules.getLong("profile-version:$channel", 0L)
        if (profile != null && profile.first > settingsVersion) {
            check(appRules.edit().putLong("profile-version:$channel", profile.first)
                .putString("profile:$channel", JSONObject(profile.second).toString()).commit())
        } else if (settingsVersion > (profile?.first ?: 0L)) {
            val settings = JSONObject(appRules.getString("profile:$channel", null)!!).toMap()
            relay.put(channel, "answers", "e${settingsVersion.toString(16).padStart(31, '0')}",
                link.deviceSettings(settings, settingsVersion), link.relayCredential)
        }
    }

    fun setAppBlocked(packageName: String, blocked: Boolean) {
        error("Choisissez un téléphone enfant pour modifier cette application.")
    }

    private fun childUpdates(channel: String) = AutomaticUpdates(
        prefs.getLong("updatesVersion:$channel", 0), prefs.getBoolean("updatesAllowed:$channel", true))

    private fun saveUpdates(channel: String, updates: AutomaticUpdates, pending: Boolean) {
        check(prefs.edit().putLong("updatesVersion:$channel", updates.version)
            .putBoolean("updatesAllowed:$channel", updates.allowed)
            .putBoolean("updatesPending:$channel", pending).commit())
    }

    private fun sendUpdates(link: FamilyLink, updates: AutomaticUpdates) {
        relay.put(link.channel, "answers", AutomaticUpdates.MESSAGE_ID,
            link.automaticUpdates(updates), link.relayCredential)
    }

    fun setChildUpdates(channel: String, allowed: Boolean) {
        check(relay.configured) { "Configurez le relais familial." }
        val link = peer(channel)
        val updates = childUpdates(channel).next(allowed)
        saveUpdates(channel, updates, pending = true)
        sendUpdates(link, updates)
    }

    private fun childAccess(channel: String) = DeviceAccess(
        prefs.getLong("accessVersion:$channel", 0), prefs.getBoolean("accessBlocked:$channel", false))

    private fun android.content.SharedPreferences.Editor.putAccess(
        channel: String, access: DeviceAccess, pending: Boolean,
    ) = putLong("accessVersion:$channel", access.version)
        .putBoolean("accessBlocked:$channel", access.blocked)
        .putBoolean("accessPending:$channel", pending)

    private fun sendAccess(link: FamilyLink, access: DeviceAccess) {
        relay.put(link.channel, "answers", DeviceAccess.MESSAGE_ID, link.deviceAccess(access), link.relayCredential)
    }

    fun setChildAccess(targets: List<String>, blocked: Boolean, requireSession: () -> Unit) {
        check(relay.configured) { "Configurez le relais familial." }
        val known = channels()
        require(targets.size in 1..10 && targets.all { it in known }) { "Sélection de téléphones invalide." }
        val commands = targets.distinct().associateWith { childAccess(it).next(blocked) }
        val edit = prefs.edit()
        for ((channel, access) in commands) edit.putAccess(channel, access, pending = true)
        check(edit.commit()) { "Impossible d’enregistrer le blocage." }
        val failed = mutableListOf<String>()
        for ((channel, access) in commands) {
            requireSession()
            runCatching { sendAccess(peer(channel), access) }.onFailure { failed.add(name(channel)) }
        }
        check(failed.isEmpty()) {
            "Envoi en attente pour ${failed.joinToString()}. Nouvel essai à la prochaine synchronisation."
        }
    }

    private fun syncAccess(link: FamilyLink, requests: List<String>, answers: List<String>) {
        val channel = link.channel
        val saved = childAccess(channel)
        val sent = link.latestAccess(answers)
        val receipt = link.latestAccess(requests, receipt = true)
        val latest = listOfNotNull(receipt, sent, saved).maxBy { it.version }
        val pending = latest != receipt && (latest.version > saved.version ||
            prefs.getBoolean("accessPending:$channel", false))
        if (latest != saved || pending != prefs.getBoolean("accessPending:$channel", false)) {
            check(prefs.edit().putAccess(channel, latest, pending).commit())
        }
        if (pending && latest != sent) sendAccess(link, latest)
    }

    fun setChildApp(channel: String, packageName: String, blocked: Boolean) {
        require(channel in channels() && PlayStore.validPackage(packageName))
        val key = "rules:$channel"
        val rules = JSONObject(appRules.getString(key, "{}")!!).put(packageName, blocked)
        val version = nextVersion(channel)
        check(appRules.edit().putLong("version:$channel", version).putString(key, rules.toString()).commit())
    }

    fun resetChildTime(channel: String, reset: TimeReset) {
        check(relay.configured && channel in channels() && !prefs.getBoolean("ios:$channel", false) &&
            !prefs.contains("managedTarget:$channel")) { "Android entièrement géré requis." }
        val report = JSONObject(appRules.getString("device-state:$channel", "{}")!!).optJSONObject("profiles")
        check(report != null && report.optBoolean("canResetTime") && report.getString("revision") == reset.revision &&
            reset.targets(report.getJSONArray("children").length())) { "Synchronisez les profils de cet appareil." }
        val link = peer(channel)
        relay.put(channel, "answers", reset.messageId, link.timeReset(reset), link.relayCredential)
    }

    fun setChildProfiles(channel: String, profiles: Map<String, Any>) {
        check(relay.configured) { "Configurez le relais familial." }
        val link = peer(channel)
        val report = JSONObject(appRules.getString("device-state:$channel", "{}")!!).optJSONObject("profiles")
        check(report != null && !report.optBoolean("familyManaged") && report.getString("revision") == profiles["revision"]) {
            "Synchronisez les profils de cet appareil."
        }
        relay.put(channel, "answers", ChildProfiles.SLOT, link.childProfiles(profiles), link.relayCredential)
    }

    fun setChildSettings(channels: List<String>, settings: Map<String, Any>) {
        require(channels.isNotEmpty() && channels.size <= 10 && channels.all { it in channels() })
        val rules = TimeRules.fromSettings(settings)
        require(rules.numbers.size <= 20)
        val normalized = rules.settings() + ("protected" to requireNotNull(settings["protected"] as? Boolean))
        for (channel in channels.distinct()) {
            val version = maxOf(System.currentTimeMillis(), appRules.getLong("profile-version:$channel", 0L) + 1L)
            check(appRules.edit().putLong("profile-version:$channel", version)
                .putString("profile:$channel", JSONObject(normalized).toString()).commit())
        }
    }

    fun installChildApp(channel: String, packageName: String, url: String?, digest: String?) {
        check(relay.configured && channel in channels() && !prefs.getBoolean("ios:$channel", false) &&
            !prefs.contains("managedTarget:$channel")) { "Android entièrement géré requis." }
        val link = peer(channel)
        val command = RemoteInstall(java.util.UUID.randomUUID().toString(), packageName,
            System.currentTimeMillis(), url, digest)
        relay.put(channel, "answers", command.slot, link.installCommand(command), link.relayCredential)
    }

    fun uninstallChildApp(channel: String, packageName: String) {
        require(channel in channels() && PlayStore.validPackage(packageName))
        val apps = children().first { it["channel"] == channel }["apps"] as List<*>
        require(apps.any { it is Map<*, *> && it["packageName"] == packageName && it["system"] != true }) {
            "Cette application n’apparaît pas dans la dernière liste reçue. Synchronisez le téléphone."
        }
        val id = java.util.UUID.randomUUID().toString().replace("-", "")
        relay.put(channel, "answers", id, peer(channel).uninstallCommand(id, packageName), peer(channel).relayCredential)
    }

    private fun nextVersion(channel: String) = maxOf(System.currentTimeMillis(), appRules.getLong("version:$channel", 0L) + 1L)
}
