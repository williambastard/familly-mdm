package org.familly.mdm

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class DeviceMaintenanceTest {
    @Test fun actionsAreBoundToOneDeviceAndDoNotReplay() {
        val phone = FamilyLink.generate()
        val tablet = FamilyLink.generate()
        val issued = 1_798_000_000_000L
        val actions = DeviceMaintenance.entries
        assertEquals(4, actions.map { it.slot }.distinct().size)
        assertEquals("ae000000000000000000000000000001", DeviceMaintenance.CATALOG.slot)
        for (action in actions) {
            val message = phone.maintenance(action, issued)
            val request = phone.readMaintenance(message)
            assertEquals(action, request.action)
            assertTrue(request.fresh(issued + 1000, 0))
            assertFalse(request.fresh(issued, issued))
            assertFalse(request.fresh(issued + 16 * 60_000, 0))
            assertFalse(request.fresh(issued - 6 * 60_000, 0))
            assertThrows(Exception::class.java) { tablet.readMaintenance(message) }
            assertThrows(Exception::class.java) { phone.readTimeReset(message) }
        }
        assertThrows(Exception::class.java) { DeviceMaintenance.parse("unknown") }
    }

    @Test fun olderReportsAndNestedCatalogStatusAreSupported() {
        val phone = FamilyLink.generate()
        val base = mapOf("protected" to true, "time" to TimeRules().settings())
        assertFalse(phone.readDeviceState(phone.deviceState(base)).containsKey("maintenance"))
        val details = mapOf("version" to "1.2.3", "catalog" to mapOf("version" to 4))
        val token = phone.deviceState(base + ("maintenance" to details))
        val report = JSONObject(phone.readDeviceState(token)).getJSONObject("maintenance")
        assertEquals(4, report.getJSONObject("catalog").getInt("version"))
    }
}
