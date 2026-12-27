package org.familly.mdm

import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

// JSONObject.getLong also accepts decimal values and numeric strings.
internal fun JSONObject.integer(key: String): Long = when (val value = get(key)) {
    is Long -> value
    is Int -> value.toLong()
    else -> throw IllegalArgumentException("Entier attendu pour $key.")
}

internal fun parseUpdateObject(bytes: ByteArray): JSONObject {
    val text = bytes.decodeToString(throwOnInvalidSequence = true)
    val fields = checkStructure(text)
    val reader = JSONTokener(text)
    val root = reader.nextValue()
    require(root is JSONObject && reader.nextClean() == '\u0000')
    // Android's JSONObject silently overwrites duplicate keys.
    require(countFields(root) == fields)
    return root
}

// Android's recursive JSON parser accepts extensions. Bound nesting before it allocates
// nested containers, and admit only strings and unsigned decimal integers.
private fun checkStructure(text: String): Int {
    var depth = 0
    var fields = 0
    var quoted = false
    var escape = false
    var previous = ' '
    for ((index, c) in text.withIndex()) {
        if (quoted) {
            require(c >= ' ')
            if (escape) {
                require(c in "\"\\/bfnrtu")
                escape = false
            } else if (c == '\\') escape = true
            else if (c == '"') quoted = false
            continue
        }
        when (c) {
            '{', '[' -> require(++depth <= 7)
            '}', ']' -> require(--depth >= 0 && previous != ',')
            '"' -> quoted = true
            ':' -> fields++
            // A zero balance is valid. Leading zeroes would be parsed as octal on Android.
            '0' -> require(previous in '0'..'9' || text.getOrNull(index + 1)?.isDigit() != true)
            in '1'..'9', ',' -> Unit
            ' ', '\n', '\r', '\t' -> continue
            else -> throw IllegalArgumentException("Caractère JSON inattendu.")
        }
        previous = c
    }
    require(!quoted && depth == 0)
    return fields
}

private fun countFields(value: Any): Int = when (value) {
    is JSONObject -> value.length() + value.keys().asSequence().sumOf { countFields(value.get(it)) }
    is JSONArray -> (0 until value.length()).sumOf { countFields(value.get(it)) }
    else -> 0
}
