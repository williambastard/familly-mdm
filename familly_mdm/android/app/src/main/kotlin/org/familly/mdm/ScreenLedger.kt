package org.familly.mdm

import android.content.SharedPreferences
import java.security.SecureRandom
import java.time.Instant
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
    private fun read(profile: ChildProfile?, group: Boolean = false): TimeBudget {
        val key = profile?.prefix.orEmpty() + if (group) "group." else ""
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

    private fun SharedPreferences.Editor.write(
        profile: ChildProfile?, budget: TimeBudget, group: Boolean = false,
    ): SharedPreferences.Editor {
        val key = profile?.prefix.orEmpty() + if (group) "group." else ""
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
        for (profile in listOf(null) + profiles.children) {
            val next = profile?.rules(rules) ?: rules
            edit.write(profile, read(profile).configure(next))
            if (p.contains(profile?.prefix.orEmpty() + "group.id")) {
                edit.write(profile, read(profile, group = true).configure(next), group = true)
            }
        }
        check(edit.commit()) { "Enregistrement du temps impossible." }
    }

    fun setAccess(next: DeviceAccess) {
        check(p.edit().putLong("accessVersion", next.version).putBoolean("accessBlocked", next.blocked).commit())
    }

    fun resetTime(reset: TimeReset, now: Long, elapsed: Long, boot: Int): Boolean {
        if (familyManaged || reset.revision != profiles.revision || !reset.targets(profiles.children.size)) return false
        val profile = profiles.children.getOrNull(reset.slot - 1)
        val key = profile?.prefix.orEmpty() + "lastTimeReset"
        if (reset.issued <= p.getLong(key, 0)) return false
        val prior = read(profile)
        val zone = ZoneId.systemDefault()
        val start = Instant.ofEpochMilli(prior.renewAt).atZone(zone).minusDays(1).toInstant().toEpochMilli()
        if (prior.renewAt <= now || reset.issued < start) return false
        // Settle the interval up to the reset. Carry only the unspent reward
        // into the new counter, without reopening any completed series.
        val paused = prior.tick(now, elapsed, boot, false, zone, random::nextLong)
        val restored = paused.copy(used = 0, bonusUsed = 0, earned = paused.bonusRemaining)
        check(p.edit().putLong(key, reset.issued).write(profile, restored).commit()) {
            "Réinitialisation du compteur impossible."
        }
        return true
    }

    // A tablet can still have local profiles predating family assignment.
    // Keep them dormant (including usage), never merge accounts by name.
    val familyManaged get() = p.contains("localProfiles")

    // The parent already knows the full directory. A compact acknowledgement
    // fits in the mailbox even when the allowed-app list is very large.
    fun profileReport(sharedTime: Boolean): Map<String, Any> = if (familyManaged) {
        mapOf("revision" to profiles.revision, "familyManaged" to true,
            "packages" to emptyList<String>(), "children" to emptyList<Any>())
    } else profiles.report() + ("canResetTime" to (!sharedTime || profiles.children.isNotEmpty()))

    fun directoryChanged(directory: ChildProfiles?): Boolean =
        if (directory == null || directory.children.isEmpty()) familyManaged
        else !familyManaged || directory.revision != profiles.revision

    fun installDirectory(directory: ChildProfiles?) {
        if (!directoryChanged(directory)) return
        val active = directory != null && directory.children.isNotEmpty()
        val next = if (active) checkNotNull(directory)
            else ChildProfiles.decode(checkNotNull(p.getString("localProfiles", null)))
        replace(next, true, active)
    }

    fun replace(next: ChildProfiles, accepted: Boolean, family: Boolean = false) {
        val edit = p.edit().putString("childProfiles", next.encode())
        if (accepted) {
            check(child == null)
            val preserve = family && !familyManaged
            if (preserve) edit.putString("localProfiles", profiles.encode())
            if (!family) edit.remove("localProfiles")
            for (removed in profiles.children.filter { old -> !preserve && next.children.none { it.id == old.id } }) {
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
        check(p.edit().remove(profile.prefix + "since").remove(profile.prefix + "group.since").remove("pinFailures")
            .remove("pinTime").remove("pinBoot").commit())
        child = profile
    }

    // Keep progress and rewards on this device. The relay owns only the base
    // quota and defines the day, independently of a profile's local anniversary.
    private fun groupBonus(
        balance: SharedBalance, now: Long, elapsed: Long, boot: Int, active: Boolean,
    ): TimeBudget {
        val key = child?.prefix.orEmpty() + "group.id"
        val prior = read(child, group = true)
        val sameDay = p.getString(key, null) == balance.id && prior.renewAt > now &&
            (balance.renewal == 0L || prior.renewAt == balance.renewal)
        if (!sameDay) {
            val fresh = TimeBudget(
                rules = prior.rules, access = access, profileId = child?.id,
                renewAt = balance.renewal, seed = random.nextLong(), boot = boot,
            )
            if (balance.renewal > now) {
                p.edit().putString(key, balance.id).write(child, fresh, group = true).apply()
            }
            return fresh
        }
        val next = prior.tickBonus(elapsed, boot, active)
        if (next != prior && (next.runningSince < 0 || prior.runningSince < 0 ||
                next.boot != prior.boot || next.bonusUsed - prior.bonusUsed >= 20_000)) {
            p.edit().write(child, next, group = true).apply()
        }
        return next
    }

    fun sample(
        now: Long, elapsed: Long, boot: Int, active: Boolean, close: Boolean = false, shared: SharedBalance? = null,
    ): TimeBudget {
        if (close) generation++
        if (!needsProfile) {
            val counting = active && !close && shared?.punishment == null
            val bonus = shared?.let { groupBonus(it, now, elapsed, boot, counting) }
            // A scheduled family profile has just one counter, on the relay.
            // Only independent tablet profiles also enforce a local cap.
            val localCap = child?.planned == false
            val countLocal = shared == null || (localCap && shared.credit > 0 && bonus?.bonusRemaining == 0L)
            val prior = read(child)
            val budget = prior.tick(now, elapsed, boot, counting && countLocal, ZoneId.systemDefault(), random::nextLong)
            if (budget != prior && (budget.renewAt != prior.renewAt || budget.boot != prior.boot ||
                    budget.runningSince < 0 || prior.runningSince < 0 || budget.used - prior.used >= 20_000)) {
                p.edit().write(child, budget).apply()
            }
            if (!close || child == null) {
                if (bonus == null) return budget
                val localUsed = if (localCap) budget.used - budget.bonusUsed else 0L
                return bonus.copy(
                    shared = shared, used = localUsed + bonus.bonusUsed,
                    renewAt = if (localCap && bonus.bonusRemaining == 0L &&
                        budget.baseRemaining < shared.remaining) budget.renewAt else bonus.renewAt,
                )
            }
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
        val edit = p.edit()
        if (b.shared == null) edit.write(child, b)
        else edit.write(child, b.copy(renewAt = b.shared.renewal, used = 0, runningSince = -1), group = true)
        check(edit
            .putInt(positionKey(b), if (position == Int.MAX_VALUE) 0 else position + 1)
            .putLong(seedKey, drawSeed(b)).commit()) { "Enregistrement du temps impossible." }
    }
}
