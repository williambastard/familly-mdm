package org.familly.mdm

import java.time.Instant
import java.time.ZoneId
import java.util.concurrent.TimeUnit.MINUTES

/** An update must not change the choices or the correction of a question already on screen. */
internal data class ExerciseTurn(val key: String, val version: Long, val exercise: Exercise) {
    val id get() = "$key/$version"
    val reading = exercise.story?.let(::ReadingProgress)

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
    val repeatBonus: Boolean = false,
) {
    init {
        require(minutes in 1..1440) { "Choisissez une durée de 1 à 1 440 minutes." }
        require(level in 0..5) { "Choisissez un niveau du CE2 à la 4ᵉ." }
        require(bonusMinutes in 0..1440) { "Durée du bonus incorrecte." }
    }
}

/** Wall time sets the next local anniversary. Only monotonic time is billed. */
internal data class TimeBudget(
    val rules: TimeRules = TimeRules(),
    val renewAt: Long = 0,
    val used: Long = 0,
    val earned: Long = 0,
    val bonusUsed: Long = 0,
    val runningSince: Long = -1,
    val boot: Int = -1,
    val seed: Long = 0,
    val index: Int = 0,
    val successes: Int = 0,
    val mistakes: Int = 0,
    val lastSolution: String? = null,
    val access: DeviceAccess = DeviceAccess(),
) {
    // The draw index also advances on skipped readings and across repeated bonuses.
    // Only submitted answers count towards the length of this questionnaire.
    val questionNumber get() = successes + mistakes + 1
    val questionCount get() = REQUIRED_SUCCESSES + mistakes

    private companion object {
        const val REQUIRED_SUCCESSES = 5
    }

    private val baseRemaining get() = (MINUTES.toMillis(rules.minutes.toLong()) - (used - bonusUsed)).coerceAtLeast(0)
    val remaining get() = baseRemaining + earned - bonusUsed
    val locked get() = access.blocked || remaining == 0L
    val canEarn get() = !access.blocked && remaining == 0L && rules.bonusMinutes > 0 &&
        (rules.repeatBonus || earned == 0L)
    private val exerciseKey get() = "$renewAt/${rules.level}/$index"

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
        val counting = active && !access.blocked
        val wasRunning = !access.blocked && runningSince >= 0 && boot == bootCount && elapsed >= runningSince
        val delta = if (wasRunning) elapsed - runningSince else 0
        if (renewAt == 0L || now >= renewAt) {
            // Si l'écran est resté actif au passage de l'échéance, compter aussi
            // les secondes entre cette échéance et la réception du signal.
            val carry = if (renewAt > 0) minOf(delta, now - renewAt) else 0L
            if (!counting && carry == 0L) return TimeBudget(rules, access = access)
            val start = Instant.ofEpochMilli(now - carry).atZone(zone)
            val fresh = TimeBudget(
                rules = rules, renewAt = start.plusDays(1).toInstant().toEpochMilli(),
                seed = newSeed(), boot = bootCount, access = access,
            )
            return fresh.meter(carry, counting, elapsed)
        }
        return copy(boot = bootCount).meter(delta, counting, elapsed)
    }

    private fun meter(delta: Long, active: Boolean, elapsed: Long) = copy(
        used = used + minOf(delta, remaining),
        bonusUsed = bonusUsed + (minOf(delta, remaining) - baseRemaining).coerceAtLeast(0),
        runningSince = if (active && delta < remaining) elapsed else -1,
    )

    // Modifier une durée n'efface ni la consommation, ni l'heure de départ.
    fun configure(next: TimeRules): TimeBudget {
        val reset = next.level != rules.level || next.bonusMinutes == 0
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
        val exercise = turn.exercise
        val correct = when {
            skipReading -> {
                require(turn.reading != null && choice == null && text == null)
                return copy(index = index + 1, lastSolution = null)
            }
            text != null -> {
                require(choice == null)
                exercise.checkWritten(text)
            }
            else -> {
                require(choice != null && choice in exercise.choices.indices) { "Réponse invalide." }
                require(turn.reading?.complete != false) { "Termine la lecture à voix haute." }
                choice == exercise.correct
            }
        }
        if (!correct) return copy(index = index + 1, mistakes = mistakes + 1, lastSolution = exercise.solution)
        if (successes + 1 < REQUIRED_SUCCESSES) {
            return copy(index = index + 1, successes = successes + 1, lastSolution = null)
        }
        return copy(
            index = index + 1, successes = 0, mistakes = 0, lastSolution = null,
            earned = earned + MINUTES.toMillis(rules.bonusMinutes.toLong()),
        )
    }
}
