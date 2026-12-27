package org.familly.mdm

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import org.json.JSONObject
import java.util.concurrent.Executors

internal data class SharedBalance(
    val id: String,
    val lease: String = "",
    val credit: Long = 0,
    val remaining: Long = 0,
    val minutes: Int = 0,
    val renewal: Long = 0,
    val peers: List<Long> = emptyList(),
    val punishment: Punishment? = null,
) {
    init {
        require(id.matches(Regex("[0-9a-f]{32}")))
        require(lease.isEmpty() || lease.matches(Regex("[0-9a-f]{32}")))
        require(minutes in 0..1440 && remaining in 0..minutes * 60_000L && credit in 0..minOf(remaining, 30_000L))
        require(peers.size <= 9 && peers.all { it in 0..30_000L })
    }

    // Other screens' unspent seconds are informative only, never local credit.
    val estimatedRemaining get() = minOf(minutes * 60_000L, remaining + peers.sum())

    fun renewed(now: Long) = if (renewal > now) this else SharedBalance(id, punishment = punishment)

    fun spend(ms: Long, peerElapsed: Long = ms): SharedBalance {
        val spent = ms.coerceIn(0L, credit)
        return copy(credit = credit - spent, remaining = remaining - spent,
            peers = peers.map { (it - peerElapsed.coerceAtLeast(0)).coerceAtLeast(0) })
    }
}

/** Reservations are already charged on the relay. Only the plan requirement
 * and active punishment survive a restart, never spendable credit. */
internal class SharedMeter(var balance: SharedBalance?) {
    private var since = -1L
    private var peersSince = -1L
    var billed = 0L
        private set
    var active = false
        private set

    fun tick(now: Long, elapsed: Long, running: Boolean, accessReady: Boolean = true) {
        settle(now, elapsed)
        active = running
        since = if (running && accessReady) elapsed else -1
    }

    // A lease may already be requested while the profile is still in the kiosk.
    // A network response must not start the clock on its own.
    fun settle(now: Long, elapsed: Long) {
        val prior = balance
        if (prior != null) {
            // Peers keep spending their own credit while this screen is
            // paused, using a local bonus or waiting for the kiosk to close.
            val next = if (prior.renewal <= now) prior.renewed(now)
                else prior.spend(if (since < 0) 0 else elapsed - since,
                    if (peersSince < 0) 0 else elapsed - peersSince)
            if (prior.lease == next.lease) billed += prior.credit - next.credit
            balance = next
        }
        if (since >= 0) since = elapsed
        peersSince = elapsed
    }

    fun request(): JSONObject {
        val b = balance
        // Never spend seconds being handed back, even on a fast screen-on.
        if (!active && b != null) balance = b.copy(credit = 0)
        return JSONObject().put("active", active).put("lease", b?.lease.orEmpty()).put("unused", b?.credit ?: 0L)
    }

    fun accept(next: SharedBalance?, started: Long, elapsed: Long, transit: Long = 0L) {
        // Keep billing during the round trip, even if the screen turned off
        // while the request was in flight.
        val own = if (balance?.id == next?.id && balance?.renewal == next?.renewal) billed - started else 0L
        balance = next?.spend(own, transit)
        peersSince = elapsed
        if (since >= 0) since = elapsed
    }
}

internal class SharedTime(private val app: Context, private val profile: String? = null) {
    private val prefs = app.getSharedPreferences("shared_time", Context.MODE_PRIVATE)
    private val meter = SharedMeter((profile ?: prefs.getString("budget", null))?.let { child ->
        val cached = prefs.getString("punishment:$child", null)?.let { Punishment.read(JSONObject(it)) }
        SharedBalance(child, punishment = cached)
    })
    private var pending = false
    private var refreshRequested = false
    private var appsPending = false
    private var due = 0L
    private var generation = 0L
    private var offline = true
    private data class Watch(val relay: FamilyRelay, val link: FamilyLink, val server: String, val revision: String)
    private var watch: Watch? = null
    private var listening = false
    private var interactive = false
    val enabled get() = meter.balance != null
    fun balance(now: Long) = meter.balance?.renewed(now)
    val waiting get() = enabled && offline && meter.balance?.credit == 0L
    @Volatile var allowed: Set<String>? = prefs.getStringSet("allowed", null)
        private set

    companion object {
        private val worker = Executors.newSingleThreadExecutor()
        // A long poll must never delay a pause, a renewal or a lock.
        // The device directory and the active profile each keep a long poll
        // open. Queuing one behind the other delayed time changes by 6 s.
        private val listener = Executors.newFixedThreadPool(2)
    }

    fun clear() {
        generation++
        check(prefs.edit().clear().commit())
        allowed = null
        appsPending = false
        meter.balance = null
        watch = null
        due = 0
    }

    // Keep an active lock through a restart, even if a local bonus remains.
    // Only an authenticated exchange for this child can clear the lock.
    private fun readPunishment(response: JSONObject, child: String, receivedAt: Long): Punishment? {
        val key = "punishment:$child"
        if (!response.has("punishment")) {
            if (prefs.contains(key)) check(prefs.edit().remove(key).commit())
            return null
        }
        val data = response.getJSONObject("punishment")
        val state = Punishment.read(data, receivedAt - response.integer("serverTime"))
        val previous = meter.balance?.punishment
        if (previous?.id != state.id || previous.answered != state.answered || previous.total != state.total) {
            val local = data.put("started", state.started).put("deadline", state.deadline)
            check(prefs.edit().putString(key, local.toString()).commit())
        }
        return state
    }

    // Serialize answers with ordinary time exchanges so an older reply cannot
    // put the previous question back. The caller waits outside ScreenTime's lock.
    fun submit(child: String, answer: JSONObject) = worker.submit<Boolean> {
        val remote = RemoteApprovals(app)
        val link = remote.local()
        val server = remote.relay.server
        try {
            synchronized(ScreenTime) {
                val state = checkNotNull(meter.balance?.punishment)
                check(meter.balance?.id == child && state.id == answer.getString("session") &&
                    state.answered == answer.getInt("index"))
            }
            val sent = SystemClock.elapsedRealtime()
            val response = remote.relay.sharedTime(link, server, JSONObject().put("answer", answer), profile)
            val sampledAt = System.currentTimeMillis() - (SystemClock.elapsedRealtime() - sent) / 2
            synchronized(ScreenTime) {
                check(remote.linked && remote.local().channel == link.channel && remote.relay.configured &&
                    remote.relay.server == server && response.getString("id") == child)
                val balance = checkNotNull(meter.balance)
                check(balance.id == child && balance.punishment?.id == answer.getString("session"))
                val next = readPunishment(response, child, sampledAt)
                meter.balance = balance.copy(punishment = next)
                offline = false
                next == null
            }
        } catch (e: Exception) {
            synchronized(ScreenTime) { due = 0L }
            throw e
        }
    }

    // A manual sync uses the existing exchange queue, including when a
    // request started before the parent changed the assignments.
    fun requestRefresh() {
        refreshRequested = true
    }

    // Called under ScreenTime's monitor. The network never holds it.
    fun apply(local: TimeBudget, now: Long, elapsed: Long, active: Boolean,
              directoryOnly: Boolean = false, accessReady: Boolean = true): TimeBudget {
        val running = active && !directoryOnly && local.needsLease
        val changed = running != meter.active
        interactive = active
        meter.tick(now, elapsed, running, accessReady)
        val finalCheck = !offline && local.punishment?.let { it.waiting && now >= it.deadline } == true
        if (!pending && (refreshRequested || elapsed >= due || changed || (finalCheck && !directoryOnly))) {
            refreshRequested = false
            pending = true
            val epoch = generation
            val billed = meter.billed
            val request = meter.request()
            worker.execute { exchange(request, billed, epoch) }
        } else if (!pending) listen()
        val b = meter.balance ?: return local
        return local.copy(
            shared = b,
            runningSince = if (running && accessReady && b.credit > 0) elapsed else local.runningSince,
        )
    }

    // Called with ScreenTime locked. Each successful PUT replaces the watch,
    // so a late reply from a previous pairing or reservation is harmless.
    private fun listen() {
        val current = watch ?: return
        if (listening || !interactive || offline || pending) return
        listening = true
        listener.execute {
            val changed = runCatching {
                current.relay.timeChanged(current.link, current.server, current.revision, profile)
            }.getOrNull()
            val refresh = synchronized(ScreenTime) {
                listening = false
                if (watch !== current) {
                    listen()
                    false
                } else if (changed == true) {
                    watch = null
                    due = 0L
                    interactive && !pending
                } else {
                    // Retry a failed subscription only after the next ordinary exchange.
                    if (changed == null) watch = null else listen()
                    false
                }
            }
            if (refresh) ScreenTimeService.accessChanged(app)
        }
    }

    private fun exchange(request: JSONObject, billed: Long, epoch: Long) {
        var notify = false
        try {
            val remote = RemoteApprovals(app)
            if (!remote.linked || !remote.relay.configured) return
            val link = remote.local()
            val server = remote.relay.server
            val sent = SystemClock.elapsedRealtime()
            val response = remote.relay.sharedTime(link, server, request, profile)
            val sampled = sent + (SystemClock.elapsedRealtime() - sent) / 2
            val group = if (response.optInt("assigned", 1) == 0) null
                else AppCatalogs(link, response.put("catalogs", JSONObject()), profile)
            // Losing an individual grant never opens a local allowance. The
            // parent-signed directory is the authority on assignment changes.
            if (profile != null) require(group?.budget == profile)
            val next = group?.budget?.let { id ->
                require(response.getString("id") == id)
                val peers = response.optJSONArray("peers")
                SharedBalance(id, response.getString("lease"), response.integer("credit"),
                    response.integer("remaining"), response.getInt("minutes"), response.integer("renewAt"),
                    if (peers == null) emptyList() else List(peers.length()) { peers.getLong(it) })
            }
            val refund = synchronized(ScreenTime) {
                if (epoch != generation || !remote.linked || remote.local().channel != link.channel ||
                    !remote.relay.configured || remote.relay.server != server) return
                val elapsed = SystemClock.elapsedRealtime()
                if (group != null) {
                    val key = "version:${group.family}"
                    require(group.version >= prefs.getLong(key, 0))
                    if (group.version != prefs.getLong(key, 0)) prefs.edit().putLong(key, group.version).apply()
                }
                val directoryChanged = profile == null && group != null &&
                    ScreenTime.applyDirectory(app, group.directory)
                val applyApps = profile == null && allowed != group?.allowed
                if (profile == null && (applyApps || next?.id != meter.balance?.id)) {
                    check(prefs.edit().putString("budget", next?.id).putStringSet("allowed", group?.allowed).commit())
                    allowed = group?.allowed
                    if (applyApps) appsPending = true
                }
                notify = enabled || next != null || applyApps || directoryChanged
                meter.settle(System.currentTimeMillis(), elapsed)
                val transit = elapsed - sampled
                val updated = next?.copy(punishment = readPunishment(response, next.id,
                    System.currentTimeMillis() - transit))
                meter.accept(updated, billed, elapsed, transit)
                watch = response.optString("watch").takeIf { group != null && it.isNotEmpty() }
                    ?.let { Watch(remote.relay, link, server, it) }
                offline = false
                // A lock or switch during the request may have retired this
                // meter. Return its late credit using the original identity.
                if (profile != null && !meter.active && (meter.balance?.credit ?: 0) > 0) {
                    meter.request()
                } else null
            }
            // Finish the return on this serial worker before a new session for
            // the same child can acquire another lease. Never block ScreenTime.
            if (refund != null) runCatching { remote.relay.sharedTime(link, server, refund, profile) }
        } catch (_: Exception) {
            synchronized(ScreenTime) {
                notify = enabled && !offline
                offline = true
            }
        } finally {
            val retryApps = synchronized(ScreenTime) {
                pending = false
                val changed = refreshRequested || meter.active != request.getBoolean("active")
                due = SystemClock.elapsedRealtime() + when {
                    changed -> 0L
                    !enabled -> 20_000L
                    offline -> 4_000L
                    else -> 10_000L
                }
                if (changed) notify = true
                if (!changed && generation == epoch) listen()
                appsPending && generation == epoch
            }
            if (notify) Handler(Looper.getMainLooper()).post {
                ScreenTimeService.accessChanged(app)
                MainActivity.foreground?.timeChanged()
            }
            // Android can temporarily refuse a suspension during a package update.
            // Keep retrying the cached rules even if the next exchange is offline.
            if (retryApps) {
                try {
                    FamilyPolicy(app).refreshProfileApps()
                    synchronized(ScreenTime) { if (generation == epoch) appsPending = false }
                } catch (e: RuntimeException) {
                    Log.w("FamillyTime", "Nouvel essai de contrôle des applications à la prochaine synchronisation.", e)
                }
            }
        }
    }
}
