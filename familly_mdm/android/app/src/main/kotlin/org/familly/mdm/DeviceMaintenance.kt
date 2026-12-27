package org.familly.mdm

// Stable mailbox slots, shared with ParentInbox.swift. A check can never
// become an installation if protection changes while the phone is offline.
internal enum class DeviceMaintenance(val wire: String, val slot: String) {
    CATALOG("catalog", "ae000000000000000000000000000001"),
    CHECK("check", "ae000000000000000000000000000002"),
    UPDATE("update", "ae000000000000000000000000000003"),
    HISTORY("history", "ae000000000000000000000000000004");

    companion object {
        fun parse(wire: String) = entries.single { it.wire == wire }
    }
}

internal data class MaintenanceRequest(val action: DeviceMaintenance, val issued: Long) {
    fun fresh(now: Long, last: Long) =
        issued > last && issued in (now - 15 * 60_000L)..(now + 5 * 60_000L)
}
