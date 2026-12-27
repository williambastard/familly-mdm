package org.familly.mdm

import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings

/** The activity, service and phone filter share one serialized ledger in this process. */
internal object ScreenTime {
    private var displayed: ExerciseTurn? = null

    fun managed(context: Context) =
        context.getSystemService(DevicePolicyManager::class.java).isDeviceOwnerApp(context.packageName) &&
            AdminAuth(context).configured

    fun interactive(context: Context): Boolean {
        if (!context.getSystemService(PowerManager::class.java).isInteractive) return false
        val keyguard = context.getSystemService(KeyguardManager::class.java)
        return !keyguard.isKeyguardLocked && !keyguard.isDeviceLocked
    }

    // The device watches the directory even while waiting for a PIN. A
    // separate lease is held only by the authenticated child.
    private var personal: SharedTime? = null
    private var shared: SharedTime? = null
    private fun sharedTime(context: Context) = shared ?: SharedTime(context.applicationContext).also { shared = it }

    @Synchronized
    fun refreshDirectory(context: Context) {
        sharedTime(context).requestRefresh()
        sample(context)
    }

    @Synchronized
    fun forgetShared(context: Context) {
        applyDirectory(context, null)
        sharedTime(context).clear()
    }

    @Synchronized
    fun restrictApps(context: Context, local: Set<String>?): Set<String>? {
        val book = ledger(context)
        val allowed = if (book.familyManaged) {
            if (book.profiles.children.any { it.unrestricted }) null
            else book.profiles.children.flatMapTo(mutableSetOf()) { it.allowed }
        } else sharedTime(context).allowed
        if (allowed == null) return local
        return local?.intersect(allowed) ?: allowed
    }

    // Device-wide installs may serve several children. A background transfer,
    // however, must still be permitted for this particular catalog owner.
    @Synchronized
    fun transferApps(context: Context, profile: String?): Set<String>? {
        val book = ledger(context)
        if (!book.familyManaged) return if (profile == null) sharedTime(context).allowed else emptySet()
        return book.profiles.catalogApps(profile)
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
        val foreground = MainActivity.foreground
        val end = close || !interactive(context) || foreground?.parentSession == true
        if (end && book.child != null) displayed = null
        val now = System.currentTimeMillis()
        val elapsed = SystemClock.elapsedRealtime()
        val shared = sharedTime(context)
        val active = !pause && !ScreenTimeService.configuring && !end && foreground?.enteringParentPassword != true
        // A valid PIN can open the profile before Android releases the kiosk.
        // Request any required credit now, but only spend it once access is available.
        val ready = !book.needsProfile && (book.child == null ||
            context.getSystemService(ActivityManager::class.java).lockTaskModeState != ActivityManager.LOCK_TASK_MODE_LOCKED)
        val counting = active && ready
        if (book.familyManaged) {
            val child = book.child
            if (child?.planned == true && personal == null) {
                personal = SharedTime(context.applicationContext, child.id)
            }
            val local = book.sample(now, elapsed, boot(context), counting, close = end, shared = personal?.balance(now))
            shared.apply(local, now, elapsed, active, directoryOnly = true)
            val counted = personal?.apply(local, now, elapsed, active, accessReady = ready) ?: local
            if (end) personal = null
            return counted
        }
        val local = book.sample(now, elapsed, boot(context), counting, close = end, shared = shared.balance(now))
        return shared.apply(local, now, elapsed, active, accessReady = ready)
    }

    @Synchronized
    fun allowedApps(context: Context): Set<String>? {
        val book = ledger(context)
        return if (book.needsProfile) emptySet() else book.child?.appPolicy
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
        if (profile == null) open() else FamilyPolicy(activity).enterProfile(profile.appPolicy, ::open)
    }

    @Synchronized
    fun applyDirectory(context: Context, next: ChildProfiles?): Boolean {
        val book = ledger(context)
        if (!book.directoryChanged(next)) return false
        sample(context, close = true)
        displayed = null
        book.installDirectory(next)
        if (ScreenShareService.active) ScreenShareService.stop(context)
        ScreenTimeService.accessChanged(context)
        AppSync.refresh(context)
        return true
    }

    // Local edits require the live admin session. Remote edits come from the authenticated mailbox.
    fun setProfiles(context: Context, revision: String, rows: List<*>, requireAdmin: (() -> Unit)? = null) {
        check(managed(context))
        val before = synchronized(this) {
            val book = ledger(context)
            if (book.familyManaged) {
                if (requireAdmin == null) return
                error("Modifiez ces profils dans Mes enfants sur le téléphone parent.")
            }
            book.profiles
        }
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
            sample(context, close = true)
            displayed = null
            book.replace(next, true)
            if (ScreenShareService.active) ScreenShareService.stop(context)
            ScreenTimeService.accessChanged(context)
        }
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

    fun answer(context: Context, id: String, choice: Int?, text: String?, skipReading: Boolean): String? {
        val (pending, message) = synchronized(this) {
            check(managed(context))
            val before = sample(context)
            val turn = checkNotNull(displayed) { "Question expirée." }
            val punishment = before.punishment
                ?: return answerBonus(context, before, turn, id, choice, text, skipReading)
            check(!before.access.blocked && !before.needsProfile && !skipReading) { "Question indisponible." }
            val answer = punishment.answer(before.rules.level, turn, id, choice, text)
            val feedback = if (!answer.getBoolean("correct")) {
                "Erreur · +1 min. La bonne réponse était « ${turn.exercise.solution} »."
            } else if (punishment.deadline <= System.currentTimeMillis()) {
                "Bonne réponse ! Le compteur est déjà à zéro."
            } else "Bonne réponse · −1 min !"
            val source = personal ?: sharedTime(context)
            source.submit(checkNotNull(before.shared).id, answer) to feedback
        }
        // The serialized network worker also needs our monitor to apply the result.
        return try {
            if (pending.get()) "Punition terminée !" else message
        } catch (_: java.util.concurrent.ExecutionException) {
            error("Réponse non confirmée. Vérifie ta connexion et la question affichée.")
        }
    }

    private fun answerBonus(
        context: Context, before: TimeBudget, turn: ExerciseTurn, id: String, choice: Int?, text: String?,
        skipReading: Boolean,
    ): String? {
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
    fun profileRevision(context: Context) = ledger(context).profiles.revision

    @Synchronized
    fun profileReport(context: Context) = ledger(context).profileReport(sharedTime(context).enabled)

    @Synchronized
    fun snapshot(context: Context, admin: Boolean): Map<String, Any> {
        val b = sample(context)
        return buildMap {
            putAll(b.rules.settings(includeNumbers = admin || b.locked))
            put("remaining", b.displayRemaining)
            if (!admin) put("counting", b.counting)
            if (admin && b.shared == null && !b.needsProfile) {
                put("used", b.used)
                put("sampledAt", System.currentTimeMillis())
                put("counting", b.counting)
            }
            if (b.shared != null) {
                put("shared", true)
                if (b.shared.peers.isNotEmpty() && !admin) {
                    put("peerCredits", b.shared.peers)
                    put("groupRemaining", b.shared.estimatedRemaining)
                    put("bonusRemaining", b.bonusRemaining)
                }
                put("waitingForTime", b.punishment == null && b.locked && (personal ?: sharedTime(context)).waiting &&
                    (b.displayRemaining > 0 || b.shared.renewal == 0L))
                put("checkingTime", b.punishment == null && b.locked && b.displayRemaining > 0 &&
                    !(personal ?: sharedTime(context)).waiting)
                if (!admin) put("minutes", if (b.profileId == null) b.shared.minutes
                    else minOf(b.shared.minutes, b.rules.minutes))
            }
            put("earned", b.earned)
            put("renewAt", b.renewAt)
            put("locked", b.locked)
            val book = ledger(context)
            put("needsProfile", b.needsProfile)
            if (admin) {
                put("profiles", book.profiles.summary() + ("familyManaged" to book.familyManaged))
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
            val punishment = b.punishment
            if (!admin && !b.access.blocked && !b.needsProfile && punishment != null) {
                put("punishment", punishment.snapshot(System.currentTimeMillis()))
                put("punishmentOffline", (personal ?: sharedTime(context)).waiting)
                if (!punishment.waiting) {
                    val turn = punishment.turn(b.rules.level, ExerciseUpdates.catalog(context), displayed)
                    if (turn !== displayed) ExerciseUpdates.refreshIfDue(context)
                    displayed = turn
                    put("exercise", turn.snapshot())
                } else displayed = null
            } else if (!admin && b.canEarn) {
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
