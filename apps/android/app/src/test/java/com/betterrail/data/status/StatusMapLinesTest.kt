package com.betterrail.data.status

import com.betterrail.data.tracks.RailwayNetwork
import com.betterrail.data.tracks.TrackCoordinate
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class StatusMapLinesTest {
    private fun lanes(count: Int, vararg shared: Pair<Int, Int>) =
        lanes(count) { a, b -> (a to b) in shared || (b to a) in shared }

    @Test
    fun linesOnOneTrackSitSideBySideAroundIt() {
        assertEquals(listOf(-1.0, 0.0, 1.0), lanes(3, 0 to 1, 1 to 2, 0 to 2))
    }

    @Test
    fun aLineApartIsOnItsOwnTrack() {
        assertEquals(listOf(-0.5, 0.0, 0.5), lanes(3, 0 to 2))
        assertEquals(listOf(0.0), lanes(1))
    }

    @Test
    fun linesThatNeverMeetTakeTheSameLaneBesideTheOneTheyBothMeet() {
        assertEquals(listOf(-0.5, 0.5, 0.5), lanes(3, 0 to 1, 0 to 2))
    }

    @Test
    fun aLineHasAPlaceForEachOfItsStations() {
        val network = RailwayNetwork(File("src/main/assets/railway-network.json").readText())
        val line = TestRailLines.line("6")
        val drawn = statusMapLines(listOf(line), emptyMap(), null, network, TestRailLines.catalog).single()
        assertEquals(line.stationIds, drawn.stations.map { it.stationId })
        assertEquals(listOf(line.stationIds.first(), line.stationIds.last()), drawn.ends.map { it.stationId })
    }

    private fun line(id: String, longitude: Double) = StatusMapLine(
        id, "#000000", 0.0, listOf(TrackCoordinate(33.0, longitude), TrackCoordinate(31.0, longitude)), emptyList(), emptyList(),
    )

    @Test
    fun aTapMeansTheNearestLineAndTheOnesItCannotBeToldFrom() {
        // A thousandth of a degree of longitude is about 94 m here
        val lines = listOf(line("far", 34.9), line("b", 34.802), line("a", 34.801))
        assertEquals(listOf("a", "b"), linesAt(TrackCoordinate(32.0, 34.8), lines, reach = 1_000.0, lanes = 200.0))
        assertEquals(listOf("a"), linesAt(TrackCoordinate(32.0, 34.8), lines, reach = 1_000.0, lanes = 50.0))
        assertEquals(emptyList<String>(), linesAt(TrackCoordinate(32.0, 34.7), lines, reach = 1_000.0, lanes = 200.0))
    }

    @Test
    fun anotherTapOnASharedTrackGoesOnToTheNextLine() {
        val order = listOf("mine", "a", "b")
        assertEquals("b", lineToOpen(listOf("b", "a", "mine"), open = null, order))
        assertEquals("mine", lineToOpen(listOf("b", "a", "mine"), open = "b", order))
        assertEquals("a", lineToOpen(listOf("b", "a", "mine"), open = "mine", order))
        assertNull(lineToOpen(listOf("a"), open = "a", order))
        assertNull(lineToOpen(emptyList(), open = "a", order))
    }
}
