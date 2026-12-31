package com.betterrail.data.status

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the map shows of an announced change (iOS ServiceUpdateMapTests). */
class ServiceUpdateMapTest {
    private fun update(lineIds: List<String>, cuts: List<Triple<String, String, String>> = emptyList(), closed: List<String> = emptyList()) =
        ServiceUpdate(
            id = "u", lineIds = lineIds, validity = DisruptionValidity("2027-01-08T00:00:00"),
            closures = cuts.map { (line, from, to) -> LineClosure(line, DisruptionSection(from, to)) }, closedStationIds = closed,
        )

    // The works around Binyamina: each line cut at stations of its own
    private val works = update(
        listOf("1", "2", "3", "999"),
        cuts = listOf(Triple("1", "3100", "2300"), Triple("2", "2800", "3100"), Triple("3", "2300", "3500")),
        closed = listOf("2800", "2820"),
    )
    private val line1 = TestRailLines.line("1")
    private val line2 = TestRailLines.line("2")

    private fun ends(segments: List<List<String>>) = segments.map { it.first() to it.last() }

    @Test
    fun `trains run up to the stations they turn back at`() {
        assertEquals(listOf("1", "2", "3"), works.lines(TestRailLines.catalog).map { it.id })

        assertEquals(listOf("1600" to "2300", "3100" to line1.stationIds.last()), ends(works.runningSegments(line1)))
        assertEquals(listOf("2300", "2800", "2820", "3100").filter { it in line1.stationIds }, works.markedStations(line1))

        // Cut at its own end: nothing runs there
        assertEquals(listOf("3100"), works.runningSegments(line2).map { it.first() })
        assertEquals(listOf("2800", "2820", "3100"), works.markedStations(line2))
    }

    @Test
    fun `the map goes to the track that is closed to every line`() {
        val lines = works.lines(TestRailLines.catalog)
        val line3 = TestRailLines.line("3")
        // Line 3 doesn't call at Hadera West (3100), so it is cut as far as Herzliya: the others run on that part
        assertEquals(listOf("2300" to "3500"), ends(works.closedStretches(line3)))
        assertEquals(listOf("2300" to "2800"), ends(works.focusStretches(line3, lines)))
        assertEquals(listOf("2300" to "3100"), ends(works.focusStretches(line1, lines)))
        assertEquals(listOf("2800" to "3100"), ends(works.focusStretches(line2, lines)))
        // Line 2 starts at Binyamina (2800) and still runs from there to Hadera West
        val south = update(listOf("1", "2"), listOf(Triple("1", "2800", "3500"), Triple("2", "3100", "3500")))
        assertEquals(listOf("3100" to "3500"), ends(south.focusStretches(line1, listOf(line1, line2))))
        assertEquals(listOf("3100" to "3500"), ends(south.focusStretches(line2, listOf(line1, line2))))
        // With no other line there, or one that runs all along, it is all of the line's own closure
        val own = update(listOf("1", "3"), listOf(Triple("3", "2300", "3500")))
        assertEquals(listOf("2300" to "3500"), ends(own.focusStretches(line3, listOf(line3))))
        assertEquals(listOf("2300" to "3500"), ends(own.focusStretches(line3, listOf(line1, line3))))
    }

    @Test
    fun `a station closed on a running line is marked on it`() {
        val update = update(listOf("2"), closed = listOf("2820", "9999"))
        assertEquals(listOf(line2.stationIds), update.runningSegments(line2))
        assertEquals(listOf("2820"), update.markedStations(line2))
    }

    @Test
    fun `a change that closes nothing marks the line's ends`() {
        val update = update(listOf("2"))
        assertFalse(update.hasClosures)
        assertEquals(listOf("2800", line2.stationIds.last()), update.markedStations(line2))
    }

    @Test
    fun `the map goes to the one station a change with no lines is about`() {
        fun lone(lineIds: List<String>, stations: List<String>) =
            update(lineIds).copy(stationIds = stations).loneStationId(TestRailLines.catalog)
        assertEquals("680", lone(emptyList(), listOf("680")))
        assertEquals(null, lone(emptyList(), listOf("680", "2800")))
        assertEquals(null, lone(listOf("2"), listOf("2800")))
    }

    @Test
    fun `a whole line closed, and stretches that meet`() {
        val last = line2.stationIds.last()
        assertTrue(update(listOf("2"), listOf(Triple("2", "2800", last))).runningSegments(line2).isEmpty())
        val two = update(listOf("2"), listOf(Triple("2", "3300", "3500"), Triple("2", "3100", "3300")))
        assertEquals(listOf("2800" to "3100", "3500" to last), ends(two.runningSegments(line2)))
        // A stretch between stations the line doesn't have takes nothing out
        assertEquals(listOf(line2.stationIds), update(listOf("2"), listOf(Triple("2", "1", "3300"))).runningSegments(line2))
    }
}
