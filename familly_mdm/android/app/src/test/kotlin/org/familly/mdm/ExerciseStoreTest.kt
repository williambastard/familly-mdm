package org.familly.mdm

import java.io.File
import java.security.MessageDigest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ExerciseStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val cache by lazy { folder.root.resolve("exercises.bin") }
    private val source = File("src/main/assets/exercises.json").readText()
    private val base = "https://mdm.example"
    private val requests = mutableListOf<UpdateResponse>()

    private fun edition(version: Long) = JSONObject(source).put("version", version).toString()
    private val bundled = edition(1).toByteArray()
    private fun manifest(body: String, version: Long) = JSONObject()
        .put("schema", 1).put("version", version).put("sizeBytes", body.toByteArray().size)
        .put("sha256", MessageDigest.getInstance("SHA-256").digest(body.toByteArray()).updateHex())

    private fun server(
        version: Long = 2,
        body: String = edition(version),
        metadata: String = manifest(body, version).toString(),
        status: Int = 200,
        bodyStatus: Int = 200,
        length: Long = -1,
    ) = UpdateServer(base) { url ->
        when (url.toString()) {
            "$base/exercises/v1/manifest.json" -> UpdateResponse(url, metadata, status, -1)
            "$base/exercises/v1/catalog.json" -> UpdateResponse(url, body, bodyStatus, length)
            else -> throw AssertionError("URL inattendue $url")
        }.also { requests.add(it) }
    }

    @Test fun noBodyForSameVersionAndNeverDowngradeOrReuseAnEdition() {
        val store = ExerciseStore(cache, bundled)
        assertFalse(store.active.downloaded)
        assertFalse(store.update(server(1)))
        assertFalse(cache.exists())
        assertTrue(store.update(server(3)))
        assertFalse(store.update(server(3)))
        assertThrows(IllegalArgumentException::class.java) { store.update(server(2)) }
        assertThrows(IllegalArgumentException::class.java) { store.update(server(3, edition(3) + " ")) }
        assertEquals(1, requests.count { it.url.path.endsWith("catalog.json") })
        assertTrue(requests.all { it.closed && !it.instanceFollowRedirects && !it.useCaches })
        assertEquals(3L, store.active.catalog.version)
    }

    @Test fun latestGoodEditionSurvivesRestartAndIsComparedWithTheUpdatedApk() {
        assertTrue(ExerciseStore(cache, bundled).update(server()))
        val restored = ExerciseStore(cache, bundled)
        assertTrue(restored.active.downloaded)
        assertEquals(2L, restored.active.catalog.version)
        assertFalse(restored.update(server()))
        val newerApk = ExerciseStore(cache, edition(3).toByteArray())
        assertFalse(newerApk.active.downloaded)
        assertEquals(3L, newerApk.active.catalog.version)
        val damaged = cache.readBytes()
        damaged[0] = damaged[0].inc()
        cache.writeBytes(damaged)
        val fallback = ExerciseStore(cache, bundled)
        assertFalse(fallback.active.downloaded)
        assertTrue(fallback.update(server()))
        cache.writeBytes(byteArrayOf(1))
        assertEquals(1L, ExerciseStore(cache, bundled).active.catalog.version)
    }

    @Test fun theGeneratorUsesTheUpdatedLessonEvenAfterAnOfflineRestart() {
        val store = ExerciseStore(cache, bundled)
        val revised = JSONObject(edition(2))
        revised.getJSONObject("subjects").getJSONObject("maths").put("CE2",
            JSONObject("""{"templates":[{"type":"add","a":[10,10],"b":[20,20]}]}"""))
        assertTrue(store.update(server(body = revised.toString())))
        for (edition in listOf(store.active, ExerciseStore(cache, bundled).active)) {
            val exercise = List(6) { edition.catalog.generate(0, 7L, it) }.single { it.subject == "Mathématiques" }
            assertEquals("20 + 10 = ?", exercise.question)
            assertEquals("30", exercise.choices[exercise.correct])
        }
    }

    @Test fun rejectBadMetadataBeforeReadingTheCatalog() {
        val store = ExerciseStore(cache, bundled)
        for ((key, value) in listOf(
            "schema" to 2, "schema" to "1", "version" to "2", "version" to 2.5,
            "sizeBytes" to -1, "sizeBytes" to 1_048_577, "sizeBytes" to "30", "sha256" to "bad",
            "downloadUrl" to "https://other.example/",
        )) {
            val json = manifest(edition(2), 2).put(key, value)
            assertThrows(Exception::class.java) { store.update(server(metadata = json.toString())) }
        }
        val valid = manifest(edition(2), 2).toString()
        for (invalid in listOf(
            "{}", "[]", valid + "{}", " ".repeat(16385), "[".repeat(8000) + "]".repeat(8000),
            valid.replaceFirst("{", """{"schema":1,"""), manifest(edition(1), 1).put("sizeBytes", 1).toString(),
        )) {
            assertThrows(Exception::class.java) { store.update(server(metadata = invalid)) }
        }
        assertTrue(requests.all { it.url.path.endsWith("manifest.json") })
        assertFalse(cache.exists())
    }

    @Test fun invalidDataOrNetworkFailureLeavesMemoryAndDiskUnchanged() {
        val store = ExerciseStore(cache, bundled)
        store.update(server())
        val valid = store.active
        val stored = cache.readBytes()
        val meta = manifest(edition(3), 3).toString()
        val missing = JSONObject(edition(3)).apply { getJSONObject("subjects").remove("history") }
        for (bad in listOf(
            server(3, status = 503), server(3, status = 302), server(3, bodyStatus = 302),
            server(3, length = Long.MAX_VALUE), server(3, length = 30),
            server(3, edition(3) + " ", meta), server(3, "{}", meta), server(3, edition(4), meta),
            server(3, edition(4)), server(3, missing.toString()), server(3, "not json"),
        )) {
            assertThrows(Exception::class.java) { store.update(bad) }
            assertSame(valid, store.active)
            assertArrayEquals(stored, cache.readBytes())
        }
        assertTrue(requests.all { it.closed })
    }

    @Test fun aWriteFailureDoesNotActivateAnUnpersistedEdition() {
        cache.mkdir()
        cache.resolve("occupied").writeText("test")
        val store = ExerciseStore(cache, bundled)
        assertThrows(Exception::class.java) { store.update(server()) }
        assertEquals(1L, store.active.catalog.version)
        assertEquals(listOf(cache), folder.root.listFiles()!!.toList())
    }

    @Test fun catalogChangeKeepsTheQuestionOnScreenAndTheFiveAnswerBonus() {
        val store = ExerciseStore(cache, bundled)
        val rules = TimeRules(minutes = 1, bonusMinutes = 7, questionsPerSeries = 5)
        val initial = TimeBudget(rules, renewAt = 1234567, used = 60_000, successes = 3)
        val displayed = checkNotNull(initial.turn(store.active.catalog))
        assertTrue(store.update(server(2)))
        assertSame(displayed, initial.turn(store.active.catalog, displayed))
        val replacement = checkNotNull(initial.turn(store.active.catalog))
        assertNotEquals(displayed.id, replacement.id)
        assertThrows(IllegalArgumentException::class.java) {
            initial.answer(displayed.id, displayed.exercise.correct, replacement)
        }
        val fourth = initial.answer(displayed.id, displayed.exercise.correct, displayed)
        val next = checkNotNull(fourth.turn(store.active.catalog, displayed))
        assertEquals(2L, next.version)
        assertEquals(4, fourth.successes)
        assertEquals(420_000L, fourth.answer(next.id, next.exercise.correct, next).earned)
    }
}
