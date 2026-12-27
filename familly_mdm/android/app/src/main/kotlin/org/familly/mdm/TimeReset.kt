package org.familly.mdm

/** Slot zero is the device without profiles. A revision fixes the order of the profiles. */
internal data class TimeReset(val revision: String, val slot: Int, val issued: Long) {
    init {
        require(revision.matches(Regex("[0-9a-f]{32}")) && slot in 0..ChildProfiles.LIMIT && issued > 0)
    }

    fun targets(count: Int) = if (count == 0) slot == 0 else slot in 1..count

    val messageId get() = "ab" + slot.toString(16).padStart(30, '0')
}
