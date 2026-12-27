package org.familly.mdm

import org.json.JSONObject

/** The relay owns progress across devices. The local deadlines only drive the display. */
internal data class Punishment(
    val id: String,
    val minutes: Int,
    val started: Long,
    val deadline: Long,
    val answered: Int,
    val correct: Int,
    val total: Int,
) {
    init {
        require(id.matches(Regex("[0-9a-f]{32}")))
        require(minutes in 1..1440 && deadline >= started)
        require(total >= minutes && (total - minutes) % 10 == 0)
        require(answered in 0..total && correct in 0..answered)
    }

    val waiting get() = answered == total
    private fun key(level: Int) = "punishment/$id/$level/$answered"

    fun turn(level: Int, catalog: ExerciseCatalog, previous: ExerciseTurn?): ExerciseTurn {
        check(!waiting)
        val key = key(level)
        if (previous?.key == key) return previous
        // Same draw on all screens. A missing microphone must never prevent an answer.
        val seed = id.take(16).toULong(16).toLong()
        return ExerciseTurn(key, catalog.version, catalog.generate(level, seed, answered, includeReading = false))
    }

    fun answer(level: Int, turn: ExerciseTurn, turnId: String, choice: Int?, text: String?): JSONObject {
        require(!waiting && turn.key == key(level) && turn.id == turnId) { "Question expirée." }
        return JSONObject().put("session", id).put("index", answered).put("correct", turn.grade(choice, text))
    }

    fun snapshot(now: Long) = mapOf(
        "id" to id, "minutes" to minutes, "answered" to answered, "correct" to correct, "total" to total,
        "sampledAt" to now,
        "remaining" to (deadline - now).coerceAtLeast(0),
        "elapsed" to (now - started).coerceAtLeast(0),
    )

    companion object {
        fun read(data: JSONObject, offset: Long = 0L) = Punishment(
            data.get("id") as String, data.get("minutes") as Int,
            data.integer("started") + offset, data.integer("deadline") + offset,
            data.get("answered") as Int, data.get("correct") as Int, data.get("total") as Int,
        )
    }
}
