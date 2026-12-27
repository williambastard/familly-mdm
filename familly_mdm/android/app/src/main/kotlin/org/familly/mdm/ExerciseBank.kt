package org.familly.mdm

import java.text.Normalizer
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream

/** The archive stays compressed. Only the sheets of the current grade are kept in memory. */
internal class ExerciseBank(private val packed: ByteArray) {
    companion object {
        const val ROWS = 2600
        const val MAX_BYTES = 6 * 1024 * 1024
        private const val MAX_SHEET = 1536 * 1024
        private const val MAX_EXPANDED = 32 * 1024 * 1024
        private val integerAnswer = Regex("-?[0-9]{1,8}")
        private val order = listOf("CM2", "6e", "CE2", "CM1", "5e", "4e")
        private val spaces = Regex("[\\p{Z}\\s]+")
        private fun canonical(text: String) =
            Normalizer.normalize(text, Normalizer.Form.NFKC).lowercase().replace(spaces, " ")
    }

    init {
        require(packed.size in 1..MAX_BYTES)
    }

    private class Sheet(private val subject: Subject, private val data: ByteArray) {
        private val offsets = IntArray(subject.rows + 1)

        init {
            var count = 0
            for (i in data.indices) {
                if (data[i] == 10.toByte()) {
                    require(count < subject.rows)
                    offsets[++count] = i + 1
                }
            }
            require(count == subject.rows && offsets[count] == data.size)
        }

        private fun row(index: Int) = data.decodeToString(
            offsets[index], offsets[index + 1] - 1, throwOnInvalidSequence = true,
        ).split('\t')

        fun validate(seen: MutableSet<String>) {
            val limits = when (subject) {
                Subject.EQUATIONS, Subject.FRENCH -> listOf(260, 90, 220, 220)
                Subject.READING -> listOf(260, 90, 90, 90, 90, 220, 220, 800)
                Subject.MATHS -> listOf(260, 90, 90, 90, 90, 220, 220)
                else -> listOf(260, 90, 90, 90, 90)
            }
            for (i in 0 until subject.rows) {
                val fields = row(i)
                require(fields.size == limits.size)
                for ((j, text) in fields.withIndex()) requireExerciseText(text, limits[j])
                require(seen.add(canonical(fields[0]))) { "Énoncé répété dans ce niveau." }
                if (!subject.written) {
                    require(fields.subList(1, 5).map(::canonical).toSet().size == 4) { "Choix identiques." }
                }
                if (subject == Subject.EQUATIONS) require(fields[1].matches(integerAnswer))
                if (subject == Subject.READING) ReadingProgress(fields.last())
            }
        }

        fun problem(index: Int): Problem {
            val fields = row(index)
            val help = if (subject.written) 2 else 5
            return Problem(
                fields[0], fields[1], fields.subList(2, help),
                if (fields.size > help) ExerciseHelp(fields[help], fields[help + 1]) else null,
                fields.getOrNull(7),
            )
        }
    }

    private var currentGrade: String? = null
    private val currentSheets = mutableMapOf<String, Sheet>()

    // Nothing is extracted to disk. Refuse missing, extra, oversized or out-of-order entries.
    private fun ZipInputStream.entry(name: String, limit: Int): ByteArray {
        val item = requireNotNull(nextEntry)
        require(item.name == name && item.method == ZipEntry.DEFLATED && item.size in 1..limit.toLong())
        val data = ByteArray(item.size.toInt())
        var pos = 0
        while (pos < data.size) {
            val count = read(data, pos, data.size - pos)
            require(count > 0)
            pos += count
        }
        require(read() == -1)
        return data
    }

    // A downloaded archive is checked in full before activation. APK assets are checked in CI.
    fun catalog(validate: Boolean): ByteArray = ZipInputStream(packed.inputStream()).use { zip ->
        val catalog = zip.entry("catalog.json", ExerciseCatalog.MAX_BYTES)
        if (validate) {
            var total = catalog.size
            for (grade in order) {
                val seen = HashSet<String>()
                for (subject in Subject.entries) {
                    check(!Thread.currentThread().isInterrupted)
                    val data = zip.entry("$grade/${subject.key}.tsv", MAX_SHEET)
                    total += data.size
                    require(total <= MAX_EXPANDED)
                    Sheet(subject, data).validate(seen)
                }
            }
            require(zip.nextEntry == null)
        }
        catalog
    }

    @Synchronized
    fun problem(grade: String, subject: Subject, index: Int): Problem {
        if (currentGrade != grade) {
            ZipInputStream(packed.inputStream()).use { zip ->
                // This copy has already passed the size and integrity checks.
                repeat(1 + order.indexOf(grade) * Subject.entries.size) {
                    requireNotNull(zip.nextEntry)
                    zip.closeEntry()
                }
                currentGrade = null
                currentSheets.clear()
                for (item in Subject.entries) {
                    currentSheets[item.key] = Sheet(item, zip.entry("$grade/${item.key}.tsv", MAX_SHEET))
                }
                currentGrade = grade
            }
        }
        return currentSheets.getValue(subject.key).problem(index)
    }
}
