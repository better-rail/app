package com.betterrail.data.routes

import com.betterrail.data.api.ApiEtaDiffTime
import org.junit.Assert.assertEquals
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

    @Test fun keepsTheDelayWithoutALivePosition() = assertEquals(4, displayedStationDelay(train(), 1))

    @Test fun roundsTheApiForecasts() =
        assertEquals(mapOf(3 to 2, 4 to 0), stationDelays(listOf(ApiEtaDiffTime(3, 1.6), ApiEtaDiffTime(4, 0.0), ApiEtaDiffTime(5, null))))
}
