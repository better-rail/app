package com.betterrail.data.routes

import com.betterrail.data.api.ApiEtaDiffTime
import com.betterrail.data.ride.currentDelay
import com.betterrail.data.ride.epochMs
import com.betterrail.data.ride.expectedArrivalMs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime

// Vectors from station-delay.test.ts: runs 1 -> 2 -> 3 -> 4, 4 minutes late, with forecasts for stations 3 and 4 only.
class StationDelayTest {
    private val forecasts = mapOf(3 to 2, 4 to 0)

    private fun train(position: TrainPosition? = null, delays: Map<Int, Int> = forecasts) = Train(
        trainNumber = 1, originStationId = 1, destinationStationId = 4,
        departureTime = LocalDateTime.of(2026, 12, 9, 20, 0), arrivalTime = LocalDateTime.of(2026, 12, 9, 20, 30),
        originPlatform = 1, destinationPlatform = 1, stopStations = emptyList(),
        routeStations = listOf(1, 2, 3, 4).map { RouteStation(it, "", 0, platformChanged = false, cancelled = false) },
        lastStopStationId = 4, isLastStopChanged = false, isCancelled = false, originCancelled = false, destinationCancelled = false,
        originPlatformChanged = false, destinationPlatformChanged = false, delay = 4, position = position, carType = null,
        stationDelays = delays,
    )

    @Test fun usesTheStationsOwnForecast() {
        assertEquals(2, stationDelay(train(), 3))
        assertEquals(0, stationDelay(train(), 4))
    }

    @Test fun fallsBackToTheTrainsDelay() = assertEquals(4, stationDelay(train(), 2))

    @Test fun neverForecastsAnEarlyTrain() = assertEquals(0, stationDelay(train(delays = mapOf(3 to -2)), 3))

    @Test fun showsNoDelayAtStationsTheTrainLeft() {
        val position = TrainPosition(4, currentLastStation = 3, nextStation = 4)
        assertEquals(0, displayedStationDelay(train(position), 2))
        assertEquals(0, displayedStationDelay(train(position), 3))
    }

    @Test fun keepsTheDelayAtTheStationTheTrainStandsAt() =
        assertEquals(2, displayedStationDelay(train(TrainPosition(4, currentLastStation = 3, nextStation = 0)), 3))

    // Train 722 on 2026-12-30: 16 minutes late leaving its last station, held up since, and forecast 25 late at the end
    private fun heldUp(delays: Map<Int, Int> = mapOf(4 to 25)): RouteItem {
        val train = train(delays = delays).copy(delay = 16)
        return RouteItem(train.departureTime, train.arrivalTime, listOf(train), delay = 16, isCancelled = false)
    }

    @Test fun arrivesByTheForecastAtTheRidersStop() {
        assertEquals(LocalDateTime.of(2026, 12, 9, 20, 55), expectedArrival(heldUp()))
        assertFalse(isRouteInThePast(heldUp(), LocalDateTime.of(2026, 12, 9, 20, 50)))
        assertTrue(isRouteInThePast(heldUp(), LocalDateTime.of(2026, 12, 9, 20, 56)))
    }

    @Test fun arrivesByTheTrainsDelayWithoutAForecast() =
        assertEquals(LocalDateTime.of(2026, 12, 9, 20, 46), expectedArrival(heldUp(delays = emptyMap())))

    // A refresh replaces the trains and keeps the route's own times
    @Test fun arrivesByTheRefreshedTrainsTime() {
        val refreshed = heldUp().let { it.copy(trains = it.trains.map { train -> train.copy(arrivalTime = train.arrivalTime.plusMinutes(10)) }) }
        assertEquals(LocalDateTime.of(2026, 12, 9, 21, 5), expectedArrival(refreshed))
    }

    // Israel's clocks go back at 02:00 on 2026-10-25: 70 minutes after 00:55 is the second 01:05, not 02:05
    @Test fun countsTheDelayInElapsedTimeAcrossAClockChange() {
        val arrival = LocalDateTime.of(2026, 10, 25, 0, 55)
        val train = train(delays = mapOf(4 to 70)).copy(departureTime = arrival.minusMinutes(30), arrivalTime = arrival)
        val route = RouteItem(train.departureTime, train.arrivalTime, listOf(train), delay = 0, isCancelled = false)
        assertEquals(arrival.epochMs() + 70 * 60_000L, expectedArrivalMs(route))
    }

    @Test fun showsTheBoardingDelayUntilTheTrainLeavesAndThenTheArrivalForecast() {
        val waiting = LocalDateTime.of(2026, 12, 9, 19, 50).epochMs()
        val riding = LocalDateTime.of(2026, 12, 9, 20, 20).epochMs()
        assertEquals(16, currentDelay(heldUp(), waiting))
        assertEquals(5, currentDelay(heldUp(delays = mapOf(1 to 5, 4 to 25)), waiting))
        assertEquals(25, currentDelay(heldUp(), riding))
        // Still the arrival forecast once the ride is over
        assertEquals(25, currentDelay(heldUp(), LocalDateTime.of(2026, 12, 9, 21, 30).epochMs()))
    }

    @Test fun roundsTheApiForecasts() =
        assertEquals(mapOf(3 to 2, 4 to 0), stationDelays(listOf(ApiEtaDiffTime(3, 1.6), ApiEtaDiffTime(4, 0.0), ApiEtaDiffTime(5, null))))
}
