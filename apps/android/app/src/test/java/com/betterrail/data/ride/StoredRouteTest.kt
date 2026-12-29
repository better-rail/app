package com.betterrail.data.ride

import com.betterrail.data.routes.TrainComposition
import com.betterrail.data.routes.Wagon
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDateTime

class StoredRouteTest {
    @Test
    fun aRouteSurvivesTheRoundTrip() {
        val route = buildRoute(10 * MINUTE).copy(viaStationId = "3700")
        assertEquals(route, StoredRoute.decode(StoredRoute.encode(route)))
    }

    @Test
    fun theTrainsCarsSurviveTheRoundTrip() {
        val cars = TrainComposition(listOf(Wagon(801, 1, accessible = false, bicycle = false, driving = true), Wagon(844, 2, accessible = true, bicycle = false)), cars = 2, seats = 102, locomotive = "KT09")
        val route = buildRoute(10 * MINUTE).let { route -> route.copy(trains = route.trains.map { it.copy(carType = "SIM", composition = cars) }) }
        assertEquals(route, StoredRoute.decode(StoredRoute.encode(route)))
    }

    // A ride the RN app started keeps working after the upgrade: its route is in the RN RouteItem shape
    @Test
    fun readsTheRouteTheRnAppStored() {
        val rn = """
        {"delay":2,"isExchange":false,"duration":"30","departureTime":1796000000000,"departureTimeString":"2026-12-03T10:15:00",
         "arrivalTime":1796001800000,"arrivalTimeString":"2026-12-03T10:45:00","isMuchLonger":false,"isMuchShorter":false,"isCancelled":false,
         "trains":[{"originStationId":3700,"originStationName":"Tel Aviv","destinationStationId":2300,"destinationStationName":"Haifa",
           "arrivalTime":1796001800000,"arrivalTimeString":"2026-12-03T10:45:00","departureTime":1796000000000,"departureTimeString":"2026-12-03T10:15:00",
           "originPlatform":3,"destinationPlatform":1,"trainNumber":131,"lastStop":"Nahariya","isLastStopChanged":false,"isCancelled":false,
           "originCancelled":false,"destinationCancelled":false,"originPlatformChanged":false,"destinationPlatformChanged":false,"delay":2,
           "trainPosition":{"calcDiffMinutes":2,"currentLastStation":3700,"nextStation":0},
           "stopStations":[{"arrivalTime":1796000900000,"arrivalTimeString":"2026-12-03T10:30:00","departureTime":1796001000000,
             "departureTimeString":"2026-12-03T10:31:40","stationId":3500,"stationName":"Herzliya","platform":2,"crowded":0}],
           "routeStations":[{"stationId":3700,"arrivalTime":"10:15","platform":3,"crowded":0},{"stationId":1600,"arrivalTime":"11:30","platform":1,"crowded":0}],
           "visaWagonData":null}]}
        """
        val route = StoredRoute.decode(rn)!!
        assertEquals(LocalDateTime.of(2026, 12, 3, 10, 15), route.departureTime)
        assertEquals(listOf(131), route.trainNumbers)
        val train = route.trains.single()
        assertEquals(2, train.delay)
        assertEquals(LocalDateTime.of(2026, 12, 3, 10, 31, 40), train.stopStations.single().departureTime)
        assertEquals(1600, train.lastStopStationId)
        assertNull(route.viaStationId)
    }

    @Test
    fun anUnreadableRouteIsNoRoute() {
        assertNull(StoredRoute.decode("{\"trains\": []}"))
        assertNull(StoredRoute.decode("not json"))
        assertNull(StoredRoute.decode(null))
    }
}
