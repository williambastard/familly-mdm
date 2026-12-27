package org.familly.mdm

import java.text.Normalizer

/** Only a word count survives a recognition callback. No recording or transcript is kept. */
internal class ReadingProgress(story: String) {
    private val words = story.split(" ").map { normalize(it) }
    @Volatile var count = 0
        private set
    val complete get() = count == words.size

    init {
        require(words.size >= 2 && words.all { it.isNotEmpty() })
    }

    // Partial results replace the current utterance. Always replay them from the
    // same starting point so a repeated callback cannot count a word twice.
    fun hear(start: Int, candidates: List<String>) {
        require(start in 0..count)
        for (text in candidates.take(3)) {
            var next = start
            val heard = text.take(2400).split(separators).map(::normalize).filter { it.isNotEmpty() }
            var i = 0
            while (next < words.size && i < heard.size) {
                val expected = words[next]
                var match = heard[i++]
                // L’arbre, l'arbre and “l arbre” may be returned for the same word.
                while (match != expected && expected.startsWith(match) && i < heard.size) {
                    match += heard[i++]
                }
                if (match == expected) next++
            }
            count = maxOf(count, next)
        }
    }

    private companion object {
        val separators = Regex("[\\p{Z}\\s]+")
        val punctuation = Regex("[^a-z0-9]")
        fun normalize(text: String): String = Normalizer.normalize(text.lowercase(), Normalizer.Form.NFD)
            .replace("œ", "oe").replace(punctuation, "")
    }
}
