package org.familly.mdm

import java.text.Normalizer
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream

/** The archive stays compressed. Only the six sheets of the current grade are kept in memory. */
internal class ExerciseBank(private val packed: ByteArray) {
    companion object {
        const val ROWS = 2600
        const val MAX_BYTES = 6 * 1024 * 1024
        private const val MAX_SHEET = 1536 * 1024
        private const val MAX_EXPANDED = 24 * 1024 * 1024
        private val order = listOf("CM2", "6e", "CE2", "CM1", "5e", "4e")
        private val spaces = Regex("[\\p{Z}\\s]+")
        private fun canonical(text: String) =
            Normalizer.normalize(text, Normalizer.Form.NFKC).lowercase().replace(spaces, " ")
    }

    init {
        require(packed.size in 1..MAX_BYTES)
    }

    private class Sheet(private val data: ByteArray) {
        private val offsets = IntArray(ROWS + 1)

        init {
            var count = 0
            for (i in data.indices) {
                if (data[i] == 10.toByte()) {
                    require(count < ROWS)
                    offsets[++count] = i + 1
                }
            }
            require(count == ROWS && offsets[count] == data.size)
        }

        private fun row(index: Int) = data.decodeToString(
            offsets[index], offsets[index + 1] - 1, throwOnInvalidSequence = true,
        ).split('\t')

        fun validate(seen: MutableSet<String>) {
            for (i in 0 until ROWS) {
                val fields = row(i)
                require(fields.size == 5)
                for ((j, text) in fields.withIndex()) requireExerciseText(text, if (j == 0) 260 else 90)
                require(seen.add(canonical(fields[0]))) { "Énoncé répété dans ce niveau." }
                require(fields.drop(1).map(::canonical).toSet().size == 4) { "Choix identiques." }
            }
        }

        fun problem(index: Int): Problem {
            val fields = row(index)
            return Problem(fields[0], fields[1], fields.subList(2, 5))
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
                    Sheet(data).validate(seen)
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
                    currentSheets[item.key] = Sheet(zip.entry("$grade/${item.key}.tsv", MAX_SHEET))
                }
                currentGrade = grade
            }
        }
        return currentSheets.getValue(subject.key).problem(index)
    }
}
