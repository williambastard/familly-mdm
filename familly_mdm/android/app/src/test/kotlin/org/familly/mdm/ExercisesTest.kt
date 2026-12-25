package org.familly.mdm

import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

private val bundledCatalog by lazy { File("src/main/assets/exercises.json").readBytes() }
internal val testCatalog by lazy { ExerciseCatalog.parse(bundledCatalog) }

class ExercisesTest {
    private val subjects = setOf(
        "Mathématiques", "Géographie", "SVT", "Sciences physiques", "Histoire", "Anglais",
    )
    private val vocabulary = mapOf(
        "window" to "fenêtre", "door" to "porte", "garden" to "jardin", "roof" to "toit", "wall" to "mur",
    )

    // Pin only the lessons used by content-specific assertions. Published lessons may evolve freely.
    private fun updated(change: (JSONObject) -> Unit): ExerciseCatalog {
        val source = JSONObject(bundledCatalog.decodeToString())
        val lessons = source.getJSONObject("subjects")
        val cards = JSONArray()
        for ((prompt, answer) in vocabulary) {
            cards.put(JSONObject().put("question", prompt).put("answer", answer))
        }
        lessons.getJSONObject("english").put("CE2", JSONObject().put("cards", cards))
        lessons.getJSONObject("physics").put("CE2", JSONObject().put("cards", cards))

        fun numeric(vararg types: String): JSONObject {
            val models = JSONArray()
            for (type in types) {
                models.put(JSONObject().put("type", type).put("a", JSONArray("[2,9]")).put("b", JSONArray("[11,50]")))
            }
            return JSONObject().put("templates", models)
        }
        lessons.getJSONObject("maths")
            .put("CE2", numeric("add", "subtract")).put("CM1", numeric("multiply", "divide"))
            .put("CM2", numeric("fraction")).put("6e", numeric("percent"))
            .put("5e", numeric("priority")).put("4e", numeric("equation"))
        lessons.getJSONObject("physics")
            .put("CM2", numeric("conversion")).put("6e", numeric("mass"))
            .put("5e", numeric("speed")).put("4e", numeric("voltage"))
        change(source)
        return ExerciseCatalog.parse(source.toString().encodeToByteArray())
    }

    private fun reject(change: (JSONObject) -> Unit) {
        assertThrows(IllegalArgumentException::class.java) { updated(change) }
    }

    private fun JSONObject.grade(subject: String, level: String = "CE2") =
        getJSONObject("subjects").getJSONObject(subject).getJSONObject(level)

    @Test fun aDownloadedEditionSuppliesBothCardsAndNumericParameters() {
        val catalog = updated { root ->
            root.put("version", Long.MAX_VALUE)
            val maths = root.grade("maths")
            val cards = JSONArray()
            for (i in 1..4) cards.put(JSONObject().put("question", "Question $i").put("answer", "Réponse $i"))
            maths.put("cards", cards)
            maths.put("templates", JSONArray("""[{"type":"add","a":[10,10],"b":[20,20]}]"""))
            root.grade("physics").put("cards", cards)
        }
        assertTrue(testCatalog.version > 0)
        assertEquals(Long.MAX_VALUE, catalog.version)
        val session = List(30) { catalog.generate(0, 0L, it) }
        val sums = session.filter { it.subject == "Mathématiques" }.associate { it.question to it.choices[it.correct] }
        assertEquals(5, sums.size)
        assertEquals("30", sums["20 + 10 = ?"])
        for (i in 1..4) assertEquals("Réponse $i", sums["Question $i"])
        assertTrue(session.filter { it.subject == "Sciences physiques" }.all { it.question.startsWith("Question ") })
    }

    @Test fun rejectsIncompleteOrUnknownContentAndWrongTypes() {
        reject { it.put("schema", 2) }
        reject { it.put("schema", "1") }
        reject { it.put("version", 0) }
        reject { it.put("version", 1.5) }
        reject { it.put("version", "1") }
        reject { it.put("other", "value") }
        reject { it.getJSONObject("subjects").remove("english") }
        reject { it.getJSONObject("subjects").put("unknown", JSONObject()) }
        reject { it.getJSONObject("subjects").getJSONObject("svt").remove("4e") }
        reject { it.grade("geography").remove("cards") }
        reject { it.grade("history").put("cards", JSONObject.NULL) }
        reject { it.grade("english").put("other", "value") }
    }

    @Test fun rejectsAmbiguousAndUnsafeCards() {
        fun rejectCards(change: (JSONArray) -> Unit) = reject { change(it.grade("english").getJSONArray("cards")) }
        rejectCards { it.remove(0); it.remove(0) }
        rejectCards { it.getJSONObject(0).put("question", "DOOR") }
        rejectCards { it.getJSONObject(0).put("answer", "ＰＯＲＴＥ") }
        rejectCards { it.getJSONObject(0).put("answer", 7) }
        rejectCards { it.getJSONObject(0).put("extra", "text") }
        for (invalid in listOf("", " ", " padded", "a\u0000b", "a\u202Eb", "a\nb", "a".repeat(121))) {
            rejectCards { it.getJSONObject(0).put("answer", invalid) }
            rejectCards { it.getJSONObject(0).put("question", invalid) }
        }
        reject { it.grade("svt").getJSONArray("cards").getJSONObject(0).put("question", "a".repeat(301)) }
    }

    @Test fun rejectsUnknownCalculationsInvalidBoundsAndTemplatesForOtherSubjects() {
        fun rejectTemplate(change: (JSONObject) -> Unit) =
            reject { change(it.grade("maths").getJSONArray("templates").getJSONObject(0)) }
        rejectTemplate { it.put("type", "a + b") }
        rejectTemplate { it.put("type", "speed") }
        rejectTemplate { it.put("script", "code") }
        for (range in listOf("[1,2]", "[2,1001]", "[7,2]", "[2.5,9]", "[2]", """["2",9]""")) {
            rejectTemplate { it.put("a", JSONArray(range)) }
        }
        reject { it.grade("maths").put("templates", JSONArray()) }
        reject { root ->
            val templates = root.grade("maths").getJSONArray("templates")
            templates.put(templates.getJSONObject(0))
        }
        reject { it.grade("svt").put("templates", it.grade("maths").getJSONArray("templates")) }
    }

    @Test fun rejectsOversizedMalformedOrConcatenatedDocuments() {
        val malformed = bundledCatalog.copyOf()
        malformed[0] = 0xff.toByte()
        val source = bundledCatalog.decodeToString()
        for (invalid in listOf(
            byteArrayOf(), malformed, bundledCatalog + bundledCatalog,
            bundledCatalog.copyOf(ExerciseCatalog.MAX_BYTES + 1),
            "[".repeat(10_000).encodeToByteArray(),
            source.replaceFirst("{", """{"schema":1,""").encodeToByteArray(),
            source.replaceFirst("{", """{"version":01,""").encodeToByteArray(),
            (source.trimEnd().dropLast(1) + ",}").encodeToByteArray(),
            bundledCatalog + " trailing data".encodeToByteArray(),
        )) {
            assertThrows(IllegalArgumentException::class.java) { ExerciseCatalog.parse(invalid) }
        }
    }

    @Test fun everyGradeHasSixSubjectsAndFourDistinctShuffledChoices() {
        for (level in 0..5) {
            val positions = mutableSetOf<Int>()
            for (seed in listOf(Long.MIN_VALUE, -1L, 0L, 1L, Long.MAX_VALUE)) {
                val session = List(36) { testCatalog.generate(level, seed, it) }
                for (window in session.windowed(6)) {
                    assertEquals(subjects, window.map { it.subject }.toSet())
                }
                session.forEachIndexed { index, exercise ->
                    assertEquals(exercise, testCatalog.generate(level, seed, index))
                    assertTrue(exercise.question.isNotBlank())
                    assertEquals(4, exercise.choices.size)
                    assertEquals(4, exercise.choices.toSet().size)
                    assertTrue(exercise.choices.none { it.isBlank() })
                    assertTrue(exercise.correct in exercise.choices.indices)
                    positions.add(exercise.correct)
                }
            }
            assertEquals(setOf(0, 1, 2, 3), positions)
        }
    }

    @Test fun drawsEachCardOnceBeforeRepeatingAndKeepsTheCorrectTranslation() {
        val catalog = updated {}
        val session = List(30) { catalog.generate(0, 54L, it) }
        val seen = session.filter { it.subject == "Anglais" }.map {
            val word = it.question.substringAfter("« ").substringBefore(" »")
            val answer = it.choices[it.correct]
            val (english, french) = if (word in vocabulary) word to answer else answer to word
            assertEquals(vocabulary[english], french)
            english
        }
        assertEquals(vocabulary.keys, seen.toSet())
    }

    @Test fun generatedNumericExercisesHaveExactSolutions() {
        val catalog = updated {}
        for (level in 0..5) for (seed in 1L..100L) {
            val session = List(6) { catalog.generate(level, seed, it) }
            val maths = session.single { it.subject == "Mathématiques" }
            val operands = maths.numbers()
            val (a, b) = operands
            val answer = maths.choices[maths.correct].toInt()
            when (level) {
                0 -> assertEquals(if ('+' in maths.question) a + b else a - b, answer)
                1 -> assertEquals(if ('×' in maths.question) a * b else a / b, answer)
                2 -> assertEquals(a * operands[2], answer * b)
                3 -> assertEquals(a * b, answer * 100)
                4 -> assertEquals(-a + b * operands[2], answer)
                5 -> assertEquals(operands[2], a * answer + b)
            }

            if (level < 2) continue
            val physics = session.single { it.subject == "Sciences physiques" }
            val values = physics.numbers()
            val solution = physics.choices[physics.correct]
            when (level) {
                2 -> {
                    val expected = when {
                        " m ?" in physics.question -> "${values[0] * 100} cm"
                        " L ?" in physics.question -> "${values[0] * 1000} mL"
                        else -> "${values[0] * 1000} g"
                    }
                    assertEquals(expected, solution)
                }
                3 -> assertEquals("${values[1] - values[0]} g", solution)
                4 -> assertEquals("${values[0] / values[1]} km/h", solution)
                5 -> assertEquals("${values[0] * values[1]} V", solution)
            }
        }
    }

    private fun Exercise.numbers() = Regex("[0-9]+").findAll(question).map { it.value.toInt() }.toList()

    @Test fun rejectsInvalidGradesAndIndices() {
        for (level in listOf(-1, 6)) {
            assertThrows(IllegalArgumentException::class.java) { testCatalog.generate(level, 1L, 0) }
        }
        assertThrows(IllegalArgumentException::class.java) { testCatalog.generate(0, 1L, -1) }
    }
}
