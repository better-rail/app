package com.betterrail.data.ride

import org.junit.Assert.assertEquals
import org.junit.Test

// Vectors from station-delay.test.ts: a change at station 2 of buildRoute, with forecasts that differ by station.
class StationForecastRideTest {
    // Train 100 leaves 6 late and reaches the change on time +1; train 200 leaves the change 10 late
    private val route = buildRoute(0)
        .withTrain(0) { it.copy(stationDelays = mapOf(1 to 6, 2 to 1)) }
        .withTrain(1) { it.copy(stationDelays = mapOf(2 to 10)) }

    @Test fun countsWaitingByTheBoardingForecastAndRidingByTheArrivalForecast() {
        assertEquals(6, rideStateDelay(route, 1, NOW))
        assertEquals(1, rideStateDelay(route, 10, NOW))
    }

    @Test fun countsTheWayToAChangeStationByTheIncomingTrainsArrival() {
        assertEquals(1, rideStateDelay(route, 2, NOW + 25 * MINUTE))
        assertEquals(10, rideStateDelay(route, 2, NOW + 32 * MINUTE))
    }

    @Test fun waitsAtAChangeStationUntilTheNextTrainsForecastDeparture() {
        // Arrived at the change (+1), the next train leaves 10 late
        val at = NOW + 32 * MINUTE
        assertEquals(2, findClosestStationInRoute(route, at))
        val delay = rideStateDelay(route, 2, at)
        assertEquals(RideStatus.InExchange, getRideStatus(route, getTrainFromStationId(route, 2), 2, delay, at))
    }

        @Test fun neverRingsTheAlarmBeforeTheForecastDeparture() {
        // 8 minute leg, leaving 4 late and arriving on time: a 10 minute lead rings as it leaves
        val leg = route(listOf(train(1, 1, 4, NOW, NOW + 8 * MINUTE, emptyList()).copy(stationDelays = mapOf(1 to 4, 4 to 0))))
        assertEquals(NOW + 4 * MINUTE, arrivalAlarmFireDate(leg, 0, 10))
    }
}
