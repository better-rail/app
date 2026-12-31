package com.betterrail.data.status

import com.betterrail.data.tracks.RailwayNetwork
import com.betterrail.data.tracks.TrackCoordinate
import com.betterrail.ui.status.StatusMapPictureCache
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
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

    // The change is about other days: what runs today doesn't show on its picture
    @Test
    fun anAnnouncedChangeIsDrawnAsTheLineRunsWhileItLasts() {
        val network = RailwayNetwork(File("src/main/assets/railway-network.json").readText())
        val rail = TestRailLines.catalog
        val update = ServiceUpdate(
            id = "works", lineIds = listOf("1", "2"), validity = DisruptionValidity("2027-01-08T00:00:00"),
            closures = listOf(LineClosure("1", DisruptionSection("2300", "3100"))), closedStationIds = listOf("2800"),
        )
        val picture = StatusMapPictureCache { network }.forUpdate(rail, listOf("1", "2"), update)!!
        assertEquals("works", picture.updateId)
        assertEquals(setOf("1", "2"), picture.lines.map { it.lineId }.toSet())
        assertEquals(rail.lines.size - 2, picture.network.size)

        val cut = picture.lines.single { it.lineId == "1" }
        assertEquals(2, cut.running.size)
        // Trains turn back at the stretch's ends, which stay open
        assertEquals(mapOf("2300" to true, "2800" to false, "3100" to true), cut.ends.associate { it.stationId to it.isRunning })
        // It runs all along, but doesn't call at the closed station
        val whole = picture.lines.single { it.lineId == "2" }
        assertEquals(listOf(whole.whole), whole.running)
        assertEquals(mapOf("2800" to false), whole.ends.associate { it.stationId to it.isRunning })

        // The map goes to what is closed to both: line 2 still runs from Binyamina (2800) to Hadera West
        val stretch = TestRailLines.line("1").stationIds.let { it.subList(it.indexOf("2300"), it.indexOf("2800") + 1) }
        assertEquals(stretch.map { network.trackCoordinate(it.toInt()) }, picture.closed)
        assertEquals(picture.closed, picture.at(null).closed)
        assertEquals("works", picture.at(null).updateId)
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

    @Test
    fun pictureCacheReusesRoutedPictureAndFallsBackAcrossSnapshots() {
        val network = RailwayNetwork(File("src/main/assets/railway-network.json").readText())
        var loads = 0
        val cache = StatusMapPictureCache { loads++; network }
        val rail = TestRailLines.catalog
        val lineIds = listOf("6")
        assertNull(cache.peek(rail, null, lineIds))

        val first = cache.getOrCompute(rail, null, lineIds)!!
        assertEquals(1, loads)
        assertSame(first, cache.peek(rail, null, lineIds))
        assertSame(first, cache.getOrCompute(rail, null, lineIds))
        assertEquals(1, loads)

        // A newer snapshot falls back synchronously on peek while getOrCompute refreshes it
        val snapshot = ServiceStatusSnapshot(schemaVersion = 1, generatedAt = "2026-12-29T18:00:00Z")
        assertSame(first, cache.peek(rail, snapshot, lineIds))
        val updated = cache.getOrCompute(rail, snapshot, lineIds)!!
        assertNotSame(first, updated)
        assertSame(updated, cache.peek(rail, snapshot, lineIds))
    }
}
