package org.familly.mdm

import java.io.File
import java.security.MessageDigest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ExerciseBankTest {
    @get:Rule val folder = TemporaryFolder()
    private val packed = File("src/main/assets/exercises.zip").readBytes()

    @Test fun everyLevelDeliversOverFifteenThousandDistinctPromptsAcrossAllSixSubjects() {
        val catalog = ExerciseCatalog.parseArchive(packed)
        assertArrayEquals(File("src/main/assets/exercises.json").readBytes(), ExerciseBank(packed).catalog(false))
        assertEquals(15600, catalog.bankSizePerGrade)
        for (level in listOf(2, 3, 0, 1, 4, 5)) {
            val questions = HashSet<String>()
            val subjects = mutableMapOf<String, Int>()
            for (index in 0 until catalog.bankSizePerGrade) {
                val q = catalog.generate(level, 7324L, index)
                assertTrue(q.correct in 0..3)
                assertEquals(4, q.choices.size)
                assertEquals(4, q.choices.toSet().size)
                questions.add(q.question)
                subjects[q.subject] = (subjects[q.subject] ?: 0) + 1
            }
            assertEquals(6, subjects.size)
            assertTrue(subjects.values.all { it == 2600 })
            assertTrue("Niveau $level — ${questions.size} questions", questions.size > 15000)
        }
    }

    @Test fun anInterruptedSequenceCanContinueAfterTheDailyBudgetHasReset() {
        val catalog = ExerciseCatalog.parseArchive(packed, validate = false)
        val rules = TimeRules(level = 2, minutes = 1, bonusMinutes = 5)
        val morning = TimeBudget(rules, renewAt = 123456, used = 60_000, seed = 49L, index = 158)
        val before = checkNotNull(morning.turn(catalog, drawSeed = 17L, position = 158))
        // The grade cursor is persisted independently of today's successes and random seed.
        val tomorrow = morning.copy(renewAt = 654321, index = 0, seed = 44L)
        val after = checkNotNull(tomorrow.turn(catalog, before, drawSeed = 17L, position = 159))
        assertEquals(catalog.generate(2, 17L, 159), after.exercise)
        assertNotEquals(before.exercise.question, after.exercise.question)
        assertNotEquals(before.id, after.id)
        assertEquals(after.exercise, ExerciseCatalog.parseArchive(packed, false).generate(2, 17L, 159))
    }

    @Test fun onlyCompleteVerifiedArchivesCanReplaceTheBundledBank() {
        val cache = folder.root.resolve("exercises-v2.bin")
        val store = ExerciseStore(cache, packed, expanded = true)
        val original = store.active
        val requests = mutableListOf<String>()
        fun server(bytes: ByteArray, version: Long) = UpdateServer("https://mdm.example") { url ->
            requests.add(url.path)
            val manifest = JSONObject().put("schema", 2).put("version", version)
                .put("sizeBytes", bytes.size)
                .put("sha256", MessageDigest.getInstance("SHA-256").digest(bytes).updateHex())
            when (url.path) {
                "/exercises/v2/manifest.json" -> UpdateResponse(url, manifest.toString(), 200, -1)
                "/exercises/v2/catalog.zip" -> UpdateResponse(url, bytes, 200, bytes.size.toLong())
                else -> throw AssertionError("Chemin inconnu")
            }
        }
        val version = original.catalog.version
        assertFalse(store.update(server(packed, version)))
        assertEquals(1, requests.size)
        val truncated = packed.copyOf(packed.size / 50)
        assertThrows(Exception::class.java) { store.update(server(truncated, version + 1)) }
        assertEquals("/exercises/v2/catalog.zip", requests.last())
        assertThrows(Exception::class.java) { store.update(server(packed, version + 1)) }
        assertFalse(cache.exists())
        assertSame(original, store.active)
    }
}
