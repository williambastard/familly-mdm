package org.familly.mdm

import android.content.SharedPreferences
import java.security.SecureRandom
import java.time.ZoneId

/** Accessed under ScreenTime's monitor. Only balances survive a process restart, never a login. */
internal class ScreenLedger(private val p: SharedPreferences) {
    private val random = SecureRandom()
    var profiles = p.getString("childProfiles", null)?.let(ChildProfiles::decode) ?: ChildProfiles().also {
        check(p.edit().putString("childProfiles", it.encode()).commit())
    }
        private set
    var child: ChildProfile? = null
        private set
    var generation = 0L
        private set
    val needsProfile get() = child == null && profiles.children.isNotEmpty()
    val access get() = DeviceAccess(p.getLong("accessVersion", 0), p.getBoolean("accessBlocked", false))
    val defaultMinutes get() = p.getInt("minutes", 30)
    private val defaults get() = TimeRules(
        minutes = defaultMinutes,
        numbers = p.getString("numbers", "").orEmpty().lines().filter(String::isNotEmpty),
        level = p.getInt("level", 0),
        bonusMinutes = p.getInt("bonus", 0),
        questionsPerSeries = p.getInt("questionsPerSeries", TimeRules.DEFAULT_QUESTIONS),
        seriesPerDay = if (p.getBoolean("repeat", false)) null else p.getInt("seriesPerDay", 1),
    )

    // Unprefixed keys preserve the original single-user ledger, including when profiles are disabled.
    private fun read(profile: ChildProfile?): TimeBudget {
        val key = profile?.prefix.orEmpty()
        val rules = profile?.rules(defaults) ?: defaults
        return TimeBudget(
            rules = rules,
            renewAt = p.getLong(key + "renew", 0),
            used = p.getLong(key + "used", 0),
            earned = p.getLong(key + "earned", 0),
            completedSeries = if (p.contains(key + "completedSeries")) p.getInt(key + "completedSeries", 0)
                else TimeBudget.legacySeries(p.getLong(key + "earned", 0), rules.bonusMinutes),
            bonusUsed = p.getLong(key + "bonusUsed", 0),
            runningSince = p.getLong(key + "since", -1),
            boot = p.getInt(key + "boot", -1),
            seed = p.getLong(key + "seed", 0),
            index = p.getInt(key + "index", 0),
            successes = p.getInt(key + "successes", 0),
            mistakes = p.getInt(key + "mistakes", 0),
            lastSolution = p.getString(key + "lastSolution", null),
            access = access, profileId = profile?.id,
        )
    }

    private fun SharedPreferences.Editor.write(profile: ChildProfile?, budget: TimeBudget): SharedPreferences.Editor {
        val key = profile?.prefix.orEmpty()
        return putLong(key + "renew", budget.renewAt)
            .putLong(key + "used", budget.used)
            .putLong(key + "earned", budget.earned)
            .putInt(key + "completedSeries", budget.completedSeries)
            .putLong(key + "bonusUsed", budget.bonusUsed)
            .putLong(key + "since", budget.runningSince)
            .putInt(key + "boot", budget.boot)
            .putLong(key + "seed", budget.seed)
            .putInt(key + "index", budget.index)
            .putInt(key + "successes", budget.successes)
            .putInt(key + "mistakes", budget.mistakes)
            .putString(key + "lastSolution", budget.lastSolution)
    }

    fun configure(rules: TimeRules) {
        val edit = p.edit()
            .putInt("minutes", rules.minutes)
            .putString("numbers", rules.numbers.joinToString("\n"))
            .putInt("level", rules.level)
            .putInt("bonus", rules.bonusMinutes)
            .putInt("questionsPerSeries", rules.questionsPerSeries)
            .putBoolean("repeat", rules.seriesPerDay == null)
            .putInt("seriesPerDay", rules.seriesPerDay ?: 1)
            .write(null, read(null).configure(rules))
        for (profile in profiles.children) {
            edit.write(profile, read(profile).configure(profile.rules(rules)))
        }
        check(edit.commit()) { "Enregistrement du temps impossible." }
    }

    fun setAccess(next: DeviceAccess) {
        check(p.edit().putLong("accessVersion", next.version).putBoolean("accessBlocked", next.blocked).commit())
    }

    fun replace(next: ChildProfiles, accepted: Boolean) {
        val edit = p.edit().putString("childProfiles", next.encode())
        if (accepted) {
            check(child == null)
            for (removed in profiles.children.filter { old -> next.children.none { it.id == old.id } }) {
                p.all.keys.filter { it.startsWith(removed.prefix) }.forEach { edit.remove(it) }
            }
            edit.remove("pinFailures").remove("pinTime").remove("pinBoot")
            generation++
        }
        check(edit.commit()) { "Enregistrement des profils impossible." }
        profiles = next
    }

    val attempts get() = CodeAttempts(p.getInt("pinFailures", 0), p.getLong("pinTime", 0), p.getInt("pinBoot", -1))

    fun open(profile: ChildProfile?, started: Long, elapsed: Long, boot: Int) {
        check(needsProfile && !access.blocked && started == generation) { "Session interrompue." }
        if (profile == null) {
            val failure = attempts.failed(elapsed, boot)
            check(p.edit().putInt("pinFailures", failure.failures).putLong("pinTime", failure.last)
                .putInt("pinBoot", failure.boot).commit())
            error("Code incorrect. Réessaie.")
        }
        check(profile in profiles.children)
        // Discard a stale checkpoint from a killed process. The intervening time was locked.
        check(p.edit().remove(profile.prefix + "since").remove("pinFailures")
            .remove("pinTime").remove("pinBoot").commit())
        child = profile
    }

    fun sample(now: Long, elapsed: Long, boot: Int, active: Boolean, close: Boolean = false): TimeBudget {
        if (close) generation++
        if (!needsProfile) {
            val prior = read(child)
            val budget = prior.tick(now, elapsed, boot, active && !close, ZoneId.systemDefault(), random::nextLong)
            if (budget != prior && (budget.renewAt != prior.renewAt || budget.boot != prior.boot ||
                    budget.runningSince < 0 || prior.runningSince < 0 || budget.used - prior.used >= 20_000)) {
                p.edit().write(child, budget).apply()
            }
            if (!close || child == null) return budget
            child = null
        }
        return TimeBudget(rules = defaults, access = access, needsProfile = true)
    }

    private fun positionKey(b: TimeBudget) = child?.prefix.orEmpty() + "position.${b.rules.level}"
    private val seedKey get() = child?.prefix.orEmpty() + "drawSeed"
    fun drawSeed(b: TimeBudget) = p.getLong(seedKey, b.seed)
    fun position(b: TimeBudget) = p.getInt(positionKey(b), 0)

    fun saveAnswer(b: TimeBudget) {
        check(!needsProfile && b.profileId == child?.id)
        val position = position(b)
        check(p.edit().write(child, b)
            .putInt(positionKey(b), if (position == Int.MAX_VALUE) 0 else position + 1)
            .putLong(seedKey, drawSeed(b)).commit()) { "Enregistrement du temps impossible." }
    }
}
