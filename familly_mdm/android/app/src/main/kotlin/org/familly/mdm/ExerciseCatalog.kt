package org.familly.mdm

import java.nio.charset.CharacterCodingException
import java.text.Normalizer
import kotlin.random.Random
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal enum class Subject(val key: String, val title: String) {
    MATHS("maths", "Mathématiques"), GEOGRAPHY("geography", "Géographie"), LIFE("svt", "SVT"),
    PHYSICS("physics", "Sciences physiques"), HISTORY("history", "Histoire"), ENGLISH("english", "Anglais"),
    FRENCH("french", "Français"), EQUATIONS("equations", "Mathématiques · Équations"),
    READING("reading", "Français · Lecture");

    val written get() = this == FRENCH || this == EQUATIONS
    val rows get() = if (this == READING) 5 else ExerciseBank.ROWS

    companion object {
        val legacy = entries.filterNot { it.written || it == READING }
    }
}

private data class Card(val question: String, val answer: String)

internal fun requireExerciseText(value: String, max: Int) {
    require(value.codePointCount(0, value.length) in 1..max && value.trim() == value)
    require(value.codePoints().noneMatch { code ->
        when (Character.getType(code).toByte()) {
            Character.CONTROL, Character.FORMAT, Character.SURROGATE,
            Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> true
            else -> false
        }
    })
}

private class Deck(val cards: List<Card>, val templates: List<CalculationTemplate>) {
    private class Order(val seed: Long, val indices: IntArray)
    @Volatile private var lastOrder: Order? = null

    fun draw(subject: Subject, seed: Long, round: Int, random: Random, bank: ExerciseBank?, grade: String): Problem {
        // A single shuffle per subject and seed, independent of the order of the source rows.
        val original = cards.size + templates.size
        val size = original + if (bank == null) 0 else subject.rows
        val order = lastOrder?.takeIf { it.seed == seed } ?: Order(
            seed, IntArray(size) { it }.apply { shuffle(Random(seed xor subject.ordinal.toLong())) },
        ).also { lastOrder = it }
        val index = order.indices[round % size]
        if (index >= original) return checkNotNull(bank).problem(grade, subject, index - original)
        if (index >= cards.size) return templates[index - cards.size].generate(random)

        val (prompt, answer) = cards[index]
        if (subject == Subject.ENGLISH && random.nextBoolean()) {
            return Problem("Comment dit-on « $answer » en anglais ?", prompt, cards.map { it.question })
        }
        val question = if (subject == Subject.ENGLISH) "Que signifie « $prompt » ?" else prompt
        return Problem(question, answer, cards.map { it.answer })
    }
}

/** A complete, immutable set of lessons. Parsing finishes before a new version can be selected. */
internal class ExerciseCatalog private constructor(
    val version: Long,
    private val decks: Map<Subject, List<Deck>>,
    private val bank: ExerciseBank? = null,
) {
    val bankSizePerGrade get() = if (bank == null) 0 else Subject.entries.sumOf { it.rows }
    private val regular = decks.keys.filterNot { it == Subject.READING }

    fun generate(level: Int, seed: Long, index: Int, includeReading: Boolean = true): Exercise {
        require(level in grades.indices && index >= 0) { "Niveau ou numéro d’exercice invalide." }
        // Insert a story in the first five turns, then once every two rotations.
        // Each deck advances independently, including after a daily reset.
        val cycle = regular.size * 2 + 1
        val slot = index % cycle
        val stories = bank != null && includeReading
        val story = stories && slot == 3
        val position = if (!stories) index else index - index / cycle - (if (slot > 3) 1 else 0)
        val subject = if (story) Subject.READING else regular.shuffled(Random(seed))[position % regular.size]
        val round = if (story) index / cycle else position / regular.size
        val random = Random(seed + index + 1)
        val problem = decks.getValue(subject)[level].draw(subject, seed, round, random, bank, grades[level])
        return problem.shuffled(subject, random)
    }

    companion object {
        const val MAX_BYTES = 1024 * 1024
        private val grades = listOf("CE2", "CM1", "CM2", "6e", "5e", "4e")

        fun parseArchive(bytes: ByteArray, validate: Boolean = true): ExerciseCatalog {
            val bank = ExerciseBank(bytes)
            val original = parse(bank.catalog(validate))
            val decks = Subject.entries.associateWith { subject ->
                original.decks[subject] ?: grades.map { Deck(emptyList(), emptyList()) }
            }
            return ExerciseCatalog(original.version, decks, bank)
        }

        fun parse(bytes: ByteArray): ExerciseCatalog {
            require(bytes.size in 1..MAX_BYTES) { "Taille du catalogue invalide." }
            try {
                val root = parseUpdateObject(bytes)
                require(root.fields() == setOf("schema", "version", "subjects") && root.get("schema") == 1)
                val version = root.integer("version")
                require(version > 0)
                val subjects = root.getJSONObject("subjects")
                require(subjects.fields() == Subject.legacy.map { it.key }.toSet())
                val decks = Subject.legacy.associateWith { subject ->
                    val levels = subjects.getJSONObject(subject.key)
                    require(levels.fields() == grades.toSet())
                    grades.map { grade -> levels.getJSONObject(grade).deck(subject) }
                }
                return ExerciseCatalog(version, decks)
            } catch (e: JSONException) {
                throw IllegalArgumentException("Catalogue d’exercices illisible.", e)
            } catch (e: CharacterCodingException) {
                throw IllegalArgumentException("Le catalogue doit être en UTF-8.", e)
            }
        }

        private fun JSONObject.fields() = keys().asSequence().toSet()

        private fun JSONObject.deck(subject: Subject): Deck {
            require(length() > 0 && fields().all { it == "cards" || it == "templates" })
            val cards = items("cards", 4..256).map {
                require(it.fields() == setOf("question", "answer"))
                val max = if (subject == Subject.ENGLISH) 120 else 300
                Card(it.text("question", max), it.text("answer", 120))
            }
            // Each other card supplies a potential wrong answer, including in reverse for English.
            fun unique(value: String) = Normalizer.normalize(value, Normalizer.Form.NFKC).lowercase()
            require(cards.distinctBy { unique(it.question) }.size == cards.size)
            require(cards.distinctBy { unique(it.answer) }.size == cards.size)

            val templates = items("templates", 1..16).map { item ->
                require(item.fields() == setOf("type", "a", "b"))
                val type = Calculation.entries.singleOrNull {
                    it.subject == subject.key && it.key == item.get("type")
                }
                CalculationTemplate(requireNotNull(type), item.range("a"), item.range("b"))
            }
            require(templates.distinct().size == templates.size)
            return Deck(cards, templates)
        }

        private fun JSONObject.items(name: String, bounds: IntRange): List<JSONObject> {
            if (!has(name)) return emptyList()
            val array = getJSONArray(name)
            require(array.length() in bounds)
            return List(array.length()) { array.getJSONObject(it) }
        }

        private fun JSONObject.range(name: String): IntRange {
            val array = getJSONArray(name)
            require(array.length() == 2)
            val min = array.get(0)
            val max = array.get(1)
            require(min is Int && max is Int && min in 2..1000 && max in min..1000)
            return min..max
        }

        private fun JSONObject.text(name: String, max: Int): String {
            val value = get(name)
            require(value is String)
            requireExerciseText(value, max)
            return value
        }
    }
}
