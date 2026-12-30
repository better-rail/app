package com.betterrail.data.status

import org.junit.Assert.assertEquals
import org.junit.Test

/** What a station's card shows of what was announced (iOS StationUpdatesTests). */
class StationUpdatesTest {
    private fun update(id: String, stations: List<String> = emptyList(), notices: List<String> = emptyList()) =
        ServiceUpdate(id = id, stationIds = stations, noticeIds = notices, validity = DisruptionValidity("2026-12-22T00:00:00"))

    private fun notice(id: String) = StationNotice(id = id, header = id)

    private val entrance = update("entrance", stations = listOf("680"), notices = listOf("n1"))
    private val elsewhere = update("elsewhere", stations = listOf("2800"), notices = listOf("n3"))

    @Test
    fun `a change stands in for the notice it was read from`() {
        val navon = stationUpdates("680", listOf(entrance, elsewhere), listOf(notice("n1"), notice("vouchers")))
        assertEquals(listOf("entrance"), navon.updates.map { it.id })
        assertEquals(listOf("vouchers"), navon.notices.map { it.id })
        // Israel Railways put the notice on the airport's page too
        val airport = stationUpdates("8600", listOf(entrance, elsewhere), listOf(notice("n1")))
        assertEquals(listOf("entrance"), airport.updates.map { it.id })
        assertEquals(emptyList<StationNotice>(), airport.notices)
    }

    @Test
    fun `of a notice read as several changes a station has its own`() {
        val updates = listOf(
            update("navon", stations = listOf("680"), notices = listOf("n1")),
            update("binyamina", stations = listOf("2800"), notices = listOf("n1")),
            update("everywhere", notices = listOf("n1")),
        )
        val navon = stationUpdates("680", updates, listOf(notice("n1")))
        assertEquals(listOf("navon", "everywhere"), navon.updates.map { it.id })
        assertEquals(emptyList<StationNotice>(), navon.notices)
    }

    @Test
    fun `an older server leaves the notices`() {
        assertEquals(listOf("n1"), stationUpdates("680", listOf(update("entrance")), listOf(notice("n1"))).notices.map { it.id })
        assertEquals(emptyList<ServiceUpdate>(), stationUpdates("680", null).updates)
    }
}
