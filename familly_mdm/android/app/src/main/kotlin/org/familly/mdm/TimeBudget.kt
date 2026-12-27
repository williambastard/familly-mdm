package org.familly.mdm

import java.time.Instant
import java.time.ZoneId
import java.util.concurrent.TimeUnit.MINUTES

/** An update must not change the choices or the correction of a question already on screen. */
internal data class ExerciseTurn(val key: String, val version: Long, val exercise: Exercise) {
    val id get() = "$key/$version"
    val reading = exercise.story?.let(::ReadingProgress)

    fun grade(choice: Int?, text: String?): Boolean {
        if (text != null) {
            require(choice == null)
            return exercise.checkWritten(text)
        }
        require(choice != null && choice in exercise.choices.indices) { "Réponse invalide." }
        require(reading?.complete != false) { "Termine la lecture à voix haute." }
        return choice == exercise.correct
    }

    fun snapshot() = buildMap<String, Any> {
        put("id", id)
        put("subject", exercise.subject)
        put("question", exercise.question)
        put("choices", exercise.choices)
        put("tip", exercise.help.tip)
        put("memory", exercise.help.memory)
        if (exercise.writtenAnswer != null) put("input", if (exercise.numeric) "number" else "text")
        if (reading != null) {
            put("story", checkNotNull(exercise.story))
            put("read", reading.count)
        }
    }
}

internal data class TimeRules(
    val minutes: Int = 30,
    val numbers: List<String> = emptyList(),
    val level: Int = 0,
    val bonusMinutes: Int = 0,
    val questionsPerSeries: Int = DEFAULT_QUESTIONS,
    val seriesPerDay: Int? = 1, // null preserves unlimited repetition.
) {
    init {
        require(minutes in 1..1440) { "Choisissez une durée de 1 à 1 440 minutes." }
        require(level in 0..5) { "Choisissez un niveau du CE2 à la 4ᵉ." }
        require(bonusMinutes in 0..1440) { "Durée du bonus incorrecte." }
        require(questionsPerSeries in 1..999) { "Choisissez de 1 à 999 questions par série." }
        require(seriesPerDay == null || seriesPerDay in 1..999) { "Choisissez de 1 à 999 séries par jour." }
    }

    fun settings(includeNumbers: Boolean = true) = buildMap<String, Any> {
        put("minutes", minutes)
        if (includeNumbers) put("numbers", numbers)
        put("level", level)
        put("bonus", bonusMinutes)
        put("questionsPerSeries", questionsPerSeries)
        // An older child only understands one bonus or unlimited bonuses.
        put("repeat", seriesPerDay == null)
        if (seriesPerDay != null) put("seriesPerDay", seriesPerDay)
    }

    companion object {
        const val DEFAULT_QUESTIONS = 20

        fun fromSettings(values: Map<*, *>): TimeRules {
            fun number(key: String) = requireNotNull(values[key] as? Int) { "Réglage invalide ($key)." }
            val repeat = requireNotNull(values["repeat"] as? Boolean)
            val numbers = requireNotNull(values["numbers"] as? List<*>)
            return TimeRules(
                minutes = number("minutes"),
                numbers = numbers.map { requireNotNull(it as? String) { "Numéro invalide." } },
                level = number("level"),
                bonusMinutes = number("bonus"),
                questionsPerSeries = if ("questionsPerSeries" in values) number("questionsPerSeries") else DEFAULT_QUESTIONS,
                seriesPerDay = when {
                    "seriesPerDay" in values -> number("seriesPerDay")
                    repeat -> null
                    else -> 1
                },
            )
        }
    }
}

/** Wall time sets the next local anniversary. Only monotonic time is billed. */
internal data class TimeBudget(
    val rules: TimeRules = TimeRules(),
    val renewAt: Long = 0,
    val used: Long = 0,
    val earned: Long = 0,
    val bonusUsed: Long = 0,
    val completedSeries: Int = 0,
    val runningSince: Long = -1,
    val boot: Int = -1,
    val seed: Long = 0,
    val index: Int = 0,
    val successes: Int = 0,
    val mistakes: Int = 0,
    val lastSolution: String? = null,
    val access: DeviceAccess = DeviceAccess(),
    val needsProfile: Boolean = false,
    val profileId: String? = null,
    val shared: SharedBalance? = null,
) {
    // The draw index also advances on skipped readings and across repeated bonuses.
    // Only submitted answers count towards the length of this questionnaire.
    val questionNumber get() = successes + mistakes + 1
    val questionCount get() = rules.questionsPerSeries + mistakes

    companion object {
        // Old ledgers stored only the total time earned. Estimate once on upgrade.
        fun legacySeries(earned: Long, bonusMinutes: Int): Int = when {
            earned <= 0 -> 0
            bonusMinutes <= 0 -> 1
            else -> 1 + ((earned - 1) / MINUTES.toMillis(bonusMinutes.toLong())).toInt()
        }
    }

    val baseRemaining get() = (MINUTES.toMillis(rules.minutes.toLong()) - (used - bonusUsed)).coerceAtLeast(0)
    val bonusRemaining get() = earned - bonusUsed
    // A reservation caps the base allowance only. Finish local minutes before
    // requesting another lease, even if a different device returns some time.
    private fun capped(value: Long) = if (profileId == null) value else minOf(value, baseRemaining)
    val remaining get() = when {
        shared == null -> baseRemaining + bonusRemaining
        bonusRemaining > 0 -> bonusRemaining
        else -> capped(shared.credit)
    }
    val displayRemaining get() = (shared?.let { capped(it.estimatedRemaining) } ?: baseRemaining) + bonusRemaining
    val punishment get() = shared?.punishment
    val needsLease get() = !needsProfile && !access.blocked && punishment == null &&
        (shared == null || bonusRemaining == 0L && (profileId == null || baseRemaining > 0))
    val locked get() = needsProfile || access.blocked || punishment != null || remaining == 0L
    val counting get() = runningSince >= 0 && !locked
    // Zero credit may just mean that the relay hasn't issued the next lease.
    val canEarn get() = punishment == null && (shared == null || shared.renewal > 0) && !needsProfile && !access.blocked &&
        displayRemaining == 0L && rules.bonusMinutes > 0 &&
        (rules.seriesPerDay == null || completedSeries < rules.seriesPerDay)
    private val exerciseKey get() = "${profileId.orEmpty()}/${shared?.id.orEmpty()}/${shared?.renewal ?: renewAt}/${rules.level}/$index"

    fun current(turn: ExerciseTurn) = canEarn && turn.key == exerciseKey

    fun turn(
        catalog: ExerciseCatalog, previous: ExerciseTurn? = null, drawSeed: Long = seed, position: Int = index,
    ): ExerciseTurn? {
        if (!canEarn) return null
        if (previous?.key == exerciseKey) return previous
        return ExerciseTurn(exerciseKey, catalog.version, catalog.generate(rules.level, drawSeed, position))
    }

    fun tick(
        now: Long, elapsed: Long, bootCount: Int, active: Boolean, zone: ZoneId, newSeed: () -> Long,
    ): TimeBudget {
        if (needsProfile) return this
        val counting = active && !access.blocked
        val wasRunning = !access.blocked && runningSince >= 0 && boot == bootCount && elapsed >= runningSince
        val delta = if (wasRunning) elapsed - runningSince else 0
        if (renewAt == 0L || now >= renewAt) {
            // Si l'écran est resté actif au passage de l'échéance, compter aussi
            // les secondes entre cette échéance et la réception du signal.
            val carry = if (renewAt > 0) minOf(delta, now - renewAt) else 0L
            if (!counting && carry == 0L) return TimeBudget(rules, access = access, profileId = profileId)
            val start = Instant.ofEpochMilli(now - carry).atZone(zone)
            val fresh = TimeBudget(
                rules = rules, renewAt = start.plusDays(1).toInstant().toEpochMilli(),
                seed = newSeed(), boot = bootCount, access = access, profileId = profileId,
            )
            return fresh.meter(carry, counting, elapsed)
        }
        return copy(boot = bootCount).meter(delta, counting, elapsed)
    }

    fun tickBonus(elapsed: Long, bootCount: Int, active: Boolean): TimeBudget {
        val delta = if (runningSince >= 0 && boot == bootCount && !access.blocked)
            (elapsed - runningSince).coerceIn(0, bonusRemaining) else 0L
        return copy(
            bonusUsed = bonusUsed + delta, boot = bootCount,
            runningSince = if (active && !access.blocked && delta < bonusRemaining) elapsed else -1,
        )
    }

    private fun meter(delta: Long, active: Boolean, elapsed: Long) = copy(
        used = used + minOf(delta, remaining),
        bonusUsed = bonusUsed + (minOf(delta, remaining) - baseRemaining).coerceAtLeast(0),
        runningSince = if (active && delta < remaining) elapsed else -1,
    )

    // Modifier une durée n'efface ni la consommation, ni l'heure de départ.
    fun configure(next: TimeRules): TimeBudget {
        val reset = next.level != rules.level || next.bonusMinutes == 0 ||
            next.questionsPerSeries != rules.questionsPerSeries
        return copy(
            rules = next,
            successes = if (reset) 0 else successes,
            mistakes = if (reset) 0 else mistakes,
            lastSolution = if (reset) null else lastSolution,
            index = if (reset) index + 1 else index,
            runningSince = -1,
        )
    }

    fun answer(
        id: String, choice: Int?, turn: ExerciseTurn?, text: String? = null, skipReading: Boolean = false,
    ): TimeBudget {
        check(canEarn && turn != null) { "Aucun exercice disponible." }
        require(current(turn) && id == turn.id) { "Exercice expiré." }
        if (skipReading) {
            require(turn.reading != null && choice == null && text == null)
            return copy(index = index + 1, lastSolution = null)
        }
        if (!turn.grade(choice, text)) {
            return copy(index = index + 1, mistakes = mistakes + 1, lastSolution = turn.exercise.solution)
        }
        if (successes + 1 < rules.questionsPerSeries) {
            return copy(index = index + 1, successes = successes + 1, lastSolution = null)
        }
        return copy(
            index = index + 1, successes = 0, mistakes = 0, lastSolution = null,
            completedSeries = completedSeries + 1,
            earned = earned + MINUTES.toMillis(rules.bonusMinutes.toLong()),
        )
    }
}
