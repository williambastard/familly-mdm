package org.familly.mdm

import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.SharedPreferences
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import java.security.SecureRandom
import java.time.ZoneId

/** The activity, service and phone filter share one serialized ledger in this process. */
internal object ScreenTime {
    private val random = SecureRandom()
    private var displayed: ExerciseTurn? = null

    fun managed(context: Context) =
        context.getSystemService(DevicePolicyManager::class.java).isDeviceOwnerApp(context.packageName) &&
            AdminAuth(context).configured

    fun interactive(context: Context) =
        context.getSystemService(PowerManager::class.java).isInteractive &&
            !context.getSystemService(KeyguardManager::class.java).isKeyguardLocked

    private fun prefs(context: Context) = context.getSharedPreferences("screen_time", Context.MODE_PRIVATE)

    private fun read(p: SharedPreferences) = TimeBudget(
        rules = TimeRules(
            minutes = p.getInt("minutes", 30),
            numbers = p.getString("numbers", "").orEmpty().lines().filter(String::isNotEmpty),
            level = p.getInt("level", 0),
            bonusMinutes = p.getInt("bonus", 0),
            repeatBonus = p.getBoolean("repeat", false),
        ),
        renewAt = p.getLong("renew", 0),
        used = p.getLong("used", 0),
        earned = p.getLong("earned", 0),
        bonusUsed = p.getLong("bonusUsed", 0),
        runningSince = p.getLong("since", -1),
        boot = p.getInt("boot", -1),
        seed = p.getLong("seed", 0),
        index = p.getInt("index", 0),
        successes = p.getInt("successes", 0),
        mistakes = p.getInt("mistakes", 0),
        lastSolution = p.getString("lastSolution", null),
        access = DeviceAccess(p.getLong("accessVersion", 0), p.getBoolean("accessBlocked", false)),
    )

    private fun save(context: Context, budget: TimeBudget, sync: Boolean, answered: Boolean = false) {
        val settings = prefs(context)
        val edit = settings.edit()
            .putInt("minutes", budget.rules.minutes)
            .putString("numbers", budget.rules.numbers.joinToString("\n"))
            .putInt("level", budget.rules.level)
            .putInt("bonus", budget.rules.bonusMinutes)
            .putBoolean("repeat", budget.rules.repeatBonus)
            .putLong("renew", budget.renewAt)
            .putLong("used", budget.used)
            .putLong("earned", budget.earned)
            .putLong("bonusUsed", budget.bonusUsed)
            .putLong("since", budget.runningSince)
            .putInt("boot", budget.boot)
            .putLong("seed", budget.seed)
            .putInt("index", budget.index)
            .putInt("successes", budget.successes)
            .putInt("mistakes", budget.mistakes)
            .putString("lastSolution", budget.lastSolution)
            .putLong("accessVersion", budget.access.version)
            .putBoolean("accessBlocked", budget.access.blocked)
        if (answered) {
            // Advance the shuffle atomically with the answer, independently of daily bonus resets.
            val key = "position.${budget.rules.level}"
            val position = settings.getInt(key, 0)
            edit.putInt(key, if (position == Int.MAX_VALUE) 0 else position + 1)
                .putLong("drawSeed", settings.getLong("drawSeed", budget.seed))
        }
        if (sync) check(edit.commit()) { "Enregistrement du temps impossible." }
        else edit.apply()
    }

    @Synchronized
    fun sample(context: Context, pause: Boolean = false): TimeBudget {
        val prior = read(prefs(context))
        val active = !pause && interactive(context) && MainActivity.foreground?.parentSession != true &&
            !ScreenTimeService.configuring
        val budget = prior.tick(
            System.currentTimeMillis(), SystemClock.elapsedRealtime(),
            Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1),
            active, ZoneId.systemDefault(), random::nextLong,
        )
        // Checkpoint regularly, and always on sleep, wake, reboot or a boundary.
        if (budget != prior && (budget.renewAt != prior.renewAt || budget.boot != prior.boot ||
                budget.runningSince < 0 || prior.runningSince < 0 || budget.used - prior.used >= 20_000)) {
            save(context, budget, sync = false)
        }
        return budget
    }

    @Synchronized
    fun updateAccess(context: Context, access: DeviceAccess) {
        check(managed(context))
        // Revision zero is reserved for revocation of the local pairing.
        if (access.version != 0L && access.version <= read(prefs(context)).access.version) return
        val paused = sample(context, pause = true)
        save(context, paused.copy(access = access), sync = true)
        displayed = null
        ScreenTimeService.accessChanged(context)
        if (access.blocked && ScreenShareService.active) ScreenShareService.stop(context)
    }

    @Synchronized
    fun configure(context: Context, rules: TimeRules) {
        check(managed(context))
        val normalized = rules.copy(numbers = TimeoutCalls.normalize(rules.numbers))
        save(context, sample(context).configure(normalized), sync = true)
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
        save(context, after, sync = true, answered = true)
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
    fun snapshot(context: Context, admin: Boolean): Map<String, Any> {
        val b = sample(context)
        return buildMap {
            put("minutes", b.rules.minutes)
            put("remaining", b.remaining)
            put("earned", b.earned)
            put("renewAt", b.renewAt)
            put("locked", b.locked)
            put("accessBlocked", b.access.blocked)
            put("warning", ScreenTimeService.warning)
            put("bonus", b.rules.bonusMinutes)
            put("level", b.rules.level)
            put("repeat", b.rules.repeatBonus)
            put("successes", b.successes)
            if (admin || b.locked) {
                put("numbers", b.rules.numbers)
                put("filter", TimeoutCalls.hasFilter(context))
            }
            if (!admin && b.canEarn) {
                val settings = prefs(context)
                val turn = checkNotNull(b.turn(
                    ExerciseUpdates.catalog(context), displayed,
                    settings.getLong("drawSeed", b.seed), settings.getInt("position.${b.rules.level}", 0),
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
