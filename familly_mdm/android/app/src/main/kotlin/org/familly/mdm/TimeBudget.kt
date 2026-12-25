package org.familly.mdm

import java.time.Instant
import java.time.ZoneId
import java.util.concurrent.TimeUnit.MINUTES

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
) {
    private val baseRemaining get() = (MINUTES.toMillis(rules.minutes.toLong()) - (used - bonusUsed)).coerceAtLeast(0)
    val remaining get() = baseRemaining + earned - bonusUsed
    val locked get() = remaining == 0L
    val canEarn get() = locked && rules.bonusMinutes > 0 && (rules.repeatBonus || earned == 0L)
    val exerciseId get() = "$renewAt/$index"
    val exercise get() = if (canEarn) Exercises.generate(rules.level, seed, index) else null

    fun tick(
        now: Long, elapsed: Long, bootCount: Int, active: Boolean, zone: ZoneId, newSeed: () -> Long,
    ): TimeBudget {
        val wasRunning = runningSince >= 0 && boot == bootCount && elapsed >= runningSince
        val delta = if (wasRunning) elapsed - runningSince else 0
        if (renewAt == 0L || now >= renewAt) {
            // Si l'écran est resté actif au passage de l'échéance, compter aussi
            // les secondes entre cette échéance et la réception du signal.
            val carry = if (renewAt > 0) minOf(delta, now - renewAt) else 0L
            if (!active && carry == 0L) return TimeBudget(rules)
            val start = Instant.ofEpochMilli(now - carry).atZone(zone)
            val fresh = TimeBudget(
                rules = rules, renewAt = start.plusDays(1).toInstant().toEpochMilli(),
                seed = newSeed(), boot = bootCount,
            )
            return fresh.meter(carry, active, elapsed)
        }
        return copy(boot = bootCount).meter(delta, active, elapsed)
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
            index = if (reset) index + 1 else index,
            runningSince = -1,
        )
    }

    fun answer(id: String, choice: Int): TimeBudget {
        val challenge = checkNotNull(exercise) { "Aucun exercice disponible." }
        require(id == exerciseId && choice in challenge.choices.indices) { "Exercice expiré." }
        val count = successes + if (choice == challenge.correct) 1 else 0
        return if (count < 5) copy(index = index + 1, successes = count)
        else copy(index = index + 1, successes = 0, earned = earned + MINUTES.toMillis(rules.bonusMinutes.toLong()))
    }
}
