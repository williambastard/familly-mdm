package org.familly.mdm

import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings

/** The activity, service and phone filter share one serialized ledger in this process. */
internal object ScreenTime {
    private var displayed: ExerciseTurn? = null

    fun managed(context: Context) =
        context.getSystemService(DevicePolicyManager::class.java).isDeviceOwnerApp(context.packageName) &&
            AdminAuth(context).configured

    fun interactive(context: Context) =
        context.getSystemService(PowerManager::class.java).isInteractive &&
            !context.getSystemService(KeyguardManager::class.java).isKeyguardLocked

    private var shared: SharedTime? = null
    private fun sharedTime(context: Context) = shared ?: SharedTime(context.applicationContext).also { shared = it }

    @Synchronized
    fun forgetShared(context: Context) {
        sharedTime(context).clear()
    }

    @Synchronized
    fun restrictApps(context: Context, local: Set<String>?): Set<String>? {
        val allowed = sharedTime(context).allowed ?: return local
        return local?.intersect(allowed) ?: allowed
    }

    private var current: ScreenLedger? = null
    private fun ledger(context: Context) = current ?: ScreenLedger(
        context.getSharedPreferences("screen_time", Context.MODE_PRIVATE)
    ).also { current = it }

    private fun boot(context: Context) =
        Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)

    @Synchronized
    fun sample(context: Context, pause: Boolean = false, close: Boolean = false): TimeBudget {
        val book = ledger(context)
        val end = close || !interactive(context) || MainActivity.foreground?.parentSession == true
        if (end && book.child != null) displayed = null
        val now = System.currentTimeMillis()
        val elapsed = SystemClock.elapsedRealtime()
        val shared = sharedTime(context)
        val active = !pause && !ScreenTimeService.configuring && !end
        val local = book.sample(now, elapsed, boot(context), active, close = end, shared = shared.balance(now))
        return shared.apply(local, now, elapsed, active)
    }

    @Synchronized
    fun allowedApps(context: Context): Set<String>? {
        val book = ledger(context)
        return if (book.needsProfile) emptySet() else book.child?.allowed
    }

    @Synchronized
    fun profileOpen(context: Context) = ledger(context).child != null

    @Synchronized
    fun endProfile(context: Context) {
        if (!managed(context) || ledger(context).profiles.children.isEmpty()) return
        sample(context, close = true)
        if (ScreenShareService.active) ScreenShareService.stop(context)
        ScreenTimeService.accessChanged(context)
    }

    fun unlockProfile(activity: MainActivity, pin: String, currentSession: () -> Boolean) {
        fun ready() = currentSession() && MainActivity.foreground === activity && !activity.parentSession &&
            interactive(activity) && managed(activity) && ScreenTimeService.monitoring && !ScreenTimeService.configuring
        val (profiles, started) = synchronized(this) {
            val book = ledger(activity)
            check(ready() && book.needsProfile && !book.access.blocked) { "Déverrouillage indisponible." }
            book.attempts.checkDelay(SystemClock.elapsedRealtime(), boot(activity))
            book.profiles to book.generation
        }
        // Never block the service's SCREEN_OFF handler during password derivation.
        val profile = profiles.identify(pin)
        fun open() = synchronized(this) {
            check(ready()) { "Session interrompue." }
            val book = ledger(activity)
            book.open(profile, started, SystemClock.elapsedRealtime(), boot(activity))
            displayed = null
            check(!sample(activity).needsProfile) { "Session interrompue." }
            ScreenTimeService.accessChanged(activity)
        }
        if (profile == null) open() else FamilyPolicy(activity).enterProfile(profile.allowed, ::open)
    }

    // Local edits require the live admin session. Remote edits come from the authenticated mailbox.
    fun setProfiles(context: Context, revision: String, rows: List<*>, requireAdmin: (() -> Unit)? = null) {
        check(managed(context))
        val before = synchronized(this) { ledger(context).profiles }
        if (revision != before.revision) {
            if (requireAdmin == null) return
            error("Les profils ont changé. Rouvrez les réglages.")
        }
        val next = try {
            before.replace(rows)
        } catch (e: IllegalArgumentException) {
            if (requireAdmin != null) throw e
            synchronized(this) {
                val book = ledger(context)
                if (before === book.profiles) book.replace(before.rejected(e.message ?: "Profil invalide."), false)
            }
            return
        }
        synchronized(this) {
            requireAdmin?.invoke()
            val book = ledger(context)
            check(before === book.profiles) { "Les profils ont changé." }
            applyProfiles(context, book, next, book.profileSync?.copy(pending = true))
        }
    }

    private fun applyProfiles(context: Context, book: ScreenLedger, next: ChildProfiles, sync: ProfileSync?) {
        sample(context, close = true)
        displayed = null
        book.replace(next, true, sync)
        if (ScreenShareService.active) ScreenShareService.stop(context)
        ScreenTimeService.accessChanged(context)
    }

    @Synchronized
    fun profileSync(context: Context) = ledger(context).profileSync

    // Pairing, local edits and incoming commands use MainActivity's serial
    // worker. Neither network I/O nor decryption holds the timer's monitor.
    fun syncProfiles(context: Context, current: ProfileSync, read: () -> ChildProfiles,
                     publish: (ChildProfiles) -> Unit): Boolean {
        val (previous, local) = synchronized(this) { ledger(context).let { it.profileSync to it.profiles } }
        if (previous == current) return false
        val (ack, next) = current.reconcile(previous, local, read) { publish(local) }
        synchronized(this) {
            val book = ledger(context)
            check(book.profiles === local && book.profileSync == previous)
            if (next === local) {
                book.replace(local, false, ack)
                return false
            }
            applyProfiles(context, book, next, ack)
        }
        Handler(Looper.getMainLooper()).post { MainActivity.foreground?.requestsChanged() }
        return true
    }

    @Synchronized
    fun updateAccess(context: Context, access: DeviceAccess) {
        check(managed(context))
        val book = ledger(context)
        // Revision zero is reserved for revocation of the local pairing.
        if (access.version != 0L && access.version <= book.access.version) return
        sample(context, pause = true, close = access.blocked)
        book.setAccess(access)
        displayed = null
        ScreenTimeService.accessChanged(context)
        if (access.blocked && ScreenShareService.active) ScreenShareService.stop(context)
    }

    @Synchronized
    fun configure(context: Context, rules: TimeRules) {
        check(managed(context))
        val normalized = rules.copy(numbers = TimeoutCalls.normalize(rules.numbers))
        sample(context, pause = true)
        ledger(context).configure(normalized)
    }

    @Synchronized
    fun resetTime(context: Context, reset: TimeReset, local: Boolean = false) {
        check(managed(context))
        val book = ledger(context)
        val applied = (reset.slot != 0 || !sharedTime(context).enabled) &&
            book.resetTime(reset, System.currentTimeMillis(), SystemClock.elapsedRealtime(), boot(context))
        if (!applied) {
            check(!local) { "Compteur déjà renouvelé ou indisponible. Actualisez les réglages." }
            return
        }
        if (book.child == book.profiles.children.getOrNull(reset.slot - 1)) displayed = null
        ScreenTimeService.accessChanged(context)
        android.os.Handler(android.os.Looper.getMainLooper()).post { MainActivity.foreground?.timeChanged() }
    }

    @Synchronized
    fun reading(context: Context, id: String? = null): ReadingProgress? {
        val turn = displayed ?: return null
        if (turn.reading == null || id != null && turn.id != id || !managed(context)) return null
        return turn.reading.takeIf { sample(context).current(turn) }
    }

    @Synchronized
    fun answer(context: Context, id: String, choice: Int?, text: String?, skipReading: Boolean): String? {
        check(managed(context))
        val before = sample(context)
        val turn = checkNotNull(displayed)
        val after = before.answer(id, choice, turn, text, skipReading)
        ledger(context).saveAnswer(after)
        displayed = null
        return when {
            after.earned > before.earned -> "Bravo ! Tu as gagné ${after.rules.bonusMinutes} min."
            after.successes > before.successes -> "Bonne réponse !"
            skipReading -> "Lecture passée. Tu gardes tes étoiles."
            else -> null // The correction stays visible with the next question.
        }
    }

    fun allowedDuringTimeout(context: Context): List<String>? =
        if (managed(context)) sample(context).takeIf { it.locked }?.rules?.numbers else null

    @Synchronized
    fun profileReport(context: Context) = ledger(context).profiles.report() +
        ("canResetTime" to (!sharedTime(context).enabled || ledger(context).profiles.children.isNotEmpty()))

    @Synchronized
    fun snapshot(context: Context, admin: Boolean): Map<String, Any> {
        val b = sample(context)
        return buildMap {
            putAll(b.rules.settings(includeNumbers = admin || b.locked))
            put("remaining", b.displayRemaining)
            if (admin && b.shared == null && !b.needsProfile) {
                put("sampledAt", System.currentTimeMillis())
                put("counting", b.runningSince >= 0 && !b.locked)
            }
            if (b.shared != null) {
                put("shared", true)
                if (b.shared.peers.isNotEmpty() && !admin) {
                    put("peerCredits", b.shared.peers)
                    put("groupRemaining", b.shared.estimatedRemaining)
                    put("bonusRemaining", b.bonusRemaining)
                }
                put("waitingForTime", b.locked && sharedTime(context).waiting &&
                    (b.displayRemaining > 0 || b.shared.renewal == 0L))
                put("checkingTime", b.locked && b.displayRemaining > 0 && !sharedTime(context).waiting)
                if (!admin) put("minutes", if (b.profileId == null) b.shared.minutes
                    else minOf(b.shared.minutes, b.rules.minutes))
            }
            put("earned", b.earned)
            put("renewAt", b.renewAt)
            put("locked", b.locked)
            val book = ledger(context)
            put("needsProfile", b.needsProfile)
            if (admin) {
                put("profiles", book.profiles.summary())
                // A remote report always describes the device defaults, even during a child's session.
                if (book.child != null) put("minutes", book.defaultMinutes)
            } else {
                book.child?.let { put("profileName", it.name) }
            }
            put("accessBlocked", b.access.blocked)
            put("warning", ScreenTimeService.warning)
            put("completedSeries", b.completedSeries)
            put("successes", b.successes)
            if (admin || b.locked) put("filter", TimeoutCalls.hasFilter(context))
            if (!admin && b.canEarn) {
                val settings = ledger(context)
                val turn = checkNotNull(b.turn(
                    ExerciseUpdates.catalog(context), displayed,
                    settings.drawSeed(b), settings.position(b),
                ))
                if (turn !== displayed) ExerciseUpdates.refreshIfDue(context)
                displayed = turn
                put("questionNumber", b.questionNumber)
                put("questionCount", b.questionCount)
                b.lastSolution?.let { put("lastSolution", it) }
                put("exercise", turn.snapshot())
            }
        }
    }
}
