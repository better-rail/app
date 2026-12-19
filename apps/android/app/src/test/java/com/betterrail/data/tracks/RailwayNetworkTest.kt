package com.betterrail.data.tracks

import com.betterrail.data.ride.RidePosition
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.Station
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

// RailwayNetworkTests.swift, and the journey the map draws from it
class RailwayNetworkTest {
    private val network = RailwayNetwork(File("src/main/assets/railway-network.json").readText())
    private val stations = Json { ignoreUnknownKeys = true }
        .decodeFromString<List<Station>>(File("src/main/assets/stations.json").readText())
        .associateBy { it.id.toInt() }

    private fun length(line: List<TrackCoordinate>) = line.zipWithNext { a, b -> RouteMapJourney.meters(a, b) }.sum()

    @Test
    fun pathFollowsTheCoastAroundTheHeadland() {
        // Haifa - Bat Galim → Haifa - Hof HaKarmel: a straight line would cut across Carmel's tip
        val path = network.path(2200, 2300)!!
        assertTrue(path.size > 100)
        assertEquals(network.trackCoordinate(2200), path.first())
        assertEquals(network.trackCoordinate(2300), path.last())
        assertTrue(path.any { it.latitude > 32.825 && it.longitude < 34.968 })
        assertTrue(path.any { it.latitude in 32.805..32.815 && it.longitude < 34.958 })
        assertEquals(path.reversed(), network.path(2300, 2200))
    }

    @Test
    fun stationOffTheNetworkHasNoPath() {
        assertNull(network.trackCoordinate(999_999))
        assertNull(network.path(2200, 999_999))
    }

    @Test
    fun easternRailwayStationsAreOnTheirTrack() {
        // Hadera - East → Rosh Ha'Ayin - North, down the Eastern Railway rather than around by the coast
        val path = network.path(3900, 8800)!!
        assertTrue(path.all { it.longitude > 34.92 })
    }

    @Test
    fun stationIsReachedOnWhicheverPlatformTrackTheRouteTakes() {
        // HaShalom → HaHagana: the track nearest HaHagana's pin is the one for Holon, which a train from the north
        // could only reach by running on to Lod's and back. About 2.3 km apart, as the crow flies.
        assertTrue(length(network.path(4600, 4900)!!) < 2_800)
    }

    @Test
    fun lineJoinsSegmentsOnceAndBridgesOnlyTheMissingPair() {
        val first = network.path(2300, 2200)!!
        val second = network.path(2200, 2100)!!
        val given = TrackCoordinate(0.0, 0.0)
        val offNetwork = TrackCoordinate(32.45, 35.02)
        val line = network.line(listOf(2300 to given, 2200 to given, 2100 to given, 999_999 to offNetwork))
        assertEquals(first + second.drop(1) + offNetwork, line)
    }

    @Test
    fun everyStationHasCoordinates() {
        assertTrue(stations.values.all { it.lat != null && it.lon != null })
    }

    // Tel Aviv - Savidor Center → Binyamina, changing there for Haifa - Hof HaKarmel
    private val journey = RouteMapJourney(
        RouteMapJourney.Key(listOf(listOf(3700, 3500, 2800), listOf(2800, 2300)), AppLanguage.English),
        stations::get,
        network,
    )

    @Test
    fun journeyNamesTheStopsTheRiderBoardsChangesAndGetsOffAt() {
        assertEquals(listOf(3700, 3500, 2800, 2300), journey.stops.map { it.id })
        assertEquals(listOf(true, false, true, true), journey.stops.map { it.isMajor })
        assertEquals("Herzliya", journey.stops[1].name)
        // On the track, not at the station's pin
        assertEquals(network.trackCoordinate(3700), journey.stops[0].coordinate)
        assertEquals(listOf(2, 1), journey.stretches.map { it.size })
    }

    @Test
    fun journeyIsAllAheadWithoutARide() {
        val split = journey.split(null)
        assertTrue(split.behind.isEmpty())
        assertEquals(3, split.ahead.size)
    }

    @Test
    fun journeySplitsWhereTheRideIs() {
        val whole = length(journey.stretches[0][1])
        val split = journey.split(RidePosition(trainIndex = 0, stretch = 1, fraction = 0.25))
        // The first stretch, and a quarter of the second
        assertEquals(2, split.behind.size)
        assertEquals(journey.stretches[0][0], split.behind[0])
        assertEquals(whole * 0.25, length(split.behind[1]), 1.0)
        // The rest of it, and the second train's
        assertEquals(2, split.ahead.size)
        assertEquals(whole * 0.75, length(split.ahead[0]), 1.0)
        // The two halves meet
        assertEquals(split.behind[1].last(), split.ahead[0].first())
        assertEquals(journey.stretches[1][0], split.ahead[1])
    }

    @Test
    fun journeyIsBehindOnceTheRideArrived() {
        val split = journey.split(RidePosition(trainIndex = 1, stretch = 0, fraction = 1.0))
        assertTrue(split.ahead.isEmpty())
        assertEquals(3, split.behind.size)
    }

    @Test
    fun aStationOffTheNetworkIsJoinedByAStraightLine() {
        val unknown = Station("999999", "", "Nowhere", "", "", lat = 32.45, lon = 35.02)
        val lookup = { id: Int -> if (id == 999_999) unknown else stations[id] }
        val bridged = RouteMapJourney(RouteMapJourney.Key(listOf(listOf(2300, 999_999)), AppLanguage.English), lookup, network)
        assertEquals(listOf(network.trackCoordinate(2300), TrackCoordinate(32.45, 35.02)), bridged.stretches[0][0])
        assertNotNull(bridged.stops.find { it.id == 999_999 })
    }
}
