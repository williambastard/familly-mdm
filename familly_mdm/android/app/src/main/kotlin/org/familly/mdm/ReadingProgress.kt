package org.familly.mdm

import java.text.Normalizer
import org.json.JSONArray

/** Only a word count survives a recognition callback. No recording or transcript is kept. */
internal class ReadingProgress(story: String) {
    private val tokens = Normalizer.normalize(story, Normalizer.Form.NFC)
        .lowercase().replace('’', '\'').split(" ").map { it.replace(nonSpeech, "") }
    private val words = tokens.map(::normalize)
    @Volatile var count = 0
        private set
    val complete get() = count == words.size

    init {
        require(words.size >= 2 && words.all { it.isNotEmpty() })
    }

    // Keep accents, elisions and compounds for the French acoustic dictionary.
    // The small model lacks "dessinons". Its two spoken parts are in the vocabulary.
    // [unk] lets the recognizer reject unrelated speech.
    fun grammar(): String = JSONArray().put(tokens.drop(count).joinToString(" ") {
        if (it == "dessinons") "dessine on" else it
    }).put("[unk]").toString()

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
                while (match != expected && i < heard.size && expected.startsWith(match + heard[i])) {
                    match += heard[i++]
                }
                if (expected == "dessinons" && match == "dessine" && heard.getOrNull(i) == "on") {
                    match = expected
                    i++
                }
                if (match == expected) next++
            }
            count = maxOf(count, next)
        }
    }

    private companion object {
        val separators = Regex("[\\p{Z}\\s]+")
        val nonSpeech = Regex("[^\\p{L}\\p{M}0-9'-]")
        val punctuation = Regex("[^a-z0-9]")
        fun normalize(text: String): String = Normalizer.normalize(text.lowercase(), Normalizer.Form.NFD)
            .replace("œ", "oe").replace(punctuation, "")
    }
}
