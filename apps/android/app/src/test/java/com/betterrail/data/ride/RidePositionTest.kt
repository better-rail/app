package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.StopStation
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

// RidePositionTests.swift: where the ride is between two calls, which the map fills the route up to
class RidePositionTest {
    private fun at(minutes: Double) = NOW + (minutes * MINUTE).toLong()

    /** 1 → 10 → 11 → 2 in half an hour, ten minutes at 2, then 2 → 3 in twenty */
    private fun route(delay: Int = 0, forecasts: Map<Int, Int> = emptyMap()): RouteItem = route(
        listOf(
            train(101, 1, 2, at(0.0), at(30.0), listOf(10 to at(10.0), 11 to at(20.0)), delay = delay).copy(stationDelays = forecasts),
            train(202, 2, 3, at(40.0), at(60.0), emptyList()),
        ),
    )

    @Test
    fun thereIsNoneBeforeTheFirstTrainLeaves() {
        assertNull(ridePositionAt(route(), at(-1.0)))
    }

    @Test
    fun itMovesEvenlyBetweenTwoCalls() {
        val route = route()
        assertEquals(RidePosition(0, 0, 0.0), ridePositionAt(route, at(0.0)))
        assertEquals(RidePosition(0, 0, 0.5), ridePositionAt(route, at(5.0)))
        assertEquals(RidePosition(0, 1, 0.75), ridePositionAt(route, at(17.5)))
        assertEquals(RidePosition(0, 2, 0.9), ridePositionAt(route, at(29.0)))
    }

    @Test
    fun itWaitsAtTheChangeStationAndGoesOnWithTheNextTrain() {
        val route = route()
        assertEquals(RidePosition(0, 2, 1.0), ridePositionAt(route, at(30.0)))
        assertEquals(RidePosition(0, 2, 1.0), ridePositionAt(route, at(39.0)))
        assertEquals(RidePosition(1, 0, 0.25), ridePositionAt(route, at(45.0)))
        // Arrived, and long after
        assertEquals(RidePosition(1, 0, 1.0), ridePositionAt(route, at(60.0)))
        assertEquals(RidePosition(1, 0, 1.0), ridePositionAt(route, at(600.0)))
    }

    @Test
    fun theStationsBehindItAreTheOnesItReached() {
        val route = route()
        fun reached(minutes: Double) = ridePositionAt(route, at(minutes))?.let { stationIdsReachedBy(route, it) }.orEmpty()
        assertEquals(emptyList<Int>(), reached(-1.0))
        assertEquals(listOf(1), reached(5.0))
        assertEquals(listOf(1, 10), reached(15.0))
        // At the change station, and on from it: it ends one train and starts the next
        assertEquals(listOf(1, 10, 11, 2), reached(35.0))
        assertEquals(listOf(1, 10, 11, 2, 2), reached(45.0))
        assertEquals(listOf(1, 10, 11, 2, 2, 3), reached(60.0))
    }

    @Test
    fun aLateTrainIsFurtherBack() {
        // Four minutes late all the way: it left at +4 and reaches the first stop at +14
        assertNull(ridePositionAt(route(delay = 4), at(3.0)))
        assertEquals(RidePosition(0, 0, 0.5), ridePositionAt(route(delay = 4), at(9.0)))
        // Each station by its own forecast: on time at the start, ten minutes late into the first stop
        val forecast = route(forecasts = mapOf(10 to 10, 11 to 10, 2 to 10))
        assertEquals(RidePosition(0, 0, 0.25), ridePositionAt(forecast, at(5.0)))
        // It leaves that stop ten minutes late too
        assertEquals(RidePosition(0, 1, 0.5), ridePositionAt(forecast, at(25.0)))
    }

    @Test
    fun itStandsAtAStopUntilTheTrainLeavesIt() {
        val stop = StopStation(10, epochToIsrael(at(10.0)), epochToIsrael(at(12.0)), 0, platformChanged = false, cancelled = false)
        val route = route(listOf(train(101, 1, 2, at(0.0), at(30.0), emptyList()).copy(stopStations = listOf(stop))))
        assertEquals(RidePosition(0, 0, 1.0), ridePositionAt(route, at(11.0)))
        assertEquals(RidePosition(0, 1, 0.5), ridePositionAt(route, at(21.0)))
    }

    @Test
    fun aStopTheTrainSkipsIsNotACall() {
        val full = train(101, 1, 2, at(0.0), at(30.0), listOf(10 to at(10.0), 11 to at(20.0)))
        val train = full.copy(stopStations = full.stopStations.mapIndexed { index, stop -> if (index == 0) stop.copy(cancelled = true) else stop })
        assertEquals(listOf(1, 11, 2), train.callStationIds)
        assertEquals(RidePosition(0, 0, 0.5), ridePositionAt(route(listOf(train)), at(10.0)))
    }
}
