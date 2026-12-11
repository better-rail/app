package com.betterrail.data.ride

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// is-ride-over.test.ts, arrival-alarm-helpers.test.ts and ride-progress.test.ts
class RideLogicTest {
    private val unknownStation = 999

    @Test
    fun aRideIsOverAnHourAfterItsDelayedArrival() {
        val route = buildRoute(-60 * MINUTE)
        val arrival = route.arrivalTime.epochMs()
        assertTrue(isRideOver(route, arrival + 24 * 60 * MINUTE))
        // It may run later than it last said
        assertFalse(isRideOver(route, arrival + 30 * MINUTE))
        assertTrue(isRideOver(route, arrival + 90 * MINUTE))
        assertFalse(isRideOver(route.withTrain(1) { it.copy(delay = 45) }, arrival + 90 * MINUTE))
    }

    @Test
    fun ringsTheLeadTimeBeforeEachStopsDelayedArrival() {
        val route = buildRoute(10 * MINUTE).withTrain(1) { it.copy(delay = 3) }
        assertEquals(route.trains[0].arrivalTime.epochMs() - 5 * MINUTE, arrivalAlarmFireDate(route, 0, 5))
        assertEquals(route.trains[1].arrivalTime.epochMs() - 2 * MINUTE, arrivalAlarmFireDate(route, 1, 5))
    }

    @Test
    fun ringsAsTheTrainDepartsWhenTheRideIsShorterThanTheLeadTime() {
        val route = buildRoute(10 * MINUTE)
        assertEquals(route.trains[1].departureTime.epochMs(), arrivalAlarmFireDate(route, 1, 30))
    }

    @Test
    fun defaultsToTheNextStopTheRiderGetsOff() {
        assertEquals(listOf(0), arrivalAlarmStops(buildRoute(-10 * MINUTE), null, NOW))
        assertEquals(listOf(1), arrivalAlarmStops(buildRoute(-35 * MINUTE), null, NOW))
        assertEquals(emptyList<Int>(), arrivalAlarmStops(buildRoute(-120 * MINUTE), null, NOW))
        assertEquals(-1, nextStopTrain(buildRoute(-120 * MINUTE), NOW))
    }

    @Test
    fun keepsTheRidersChoiceWhileItHasAStopAhead() {
        assertEquals(listOf(0, 1), arrivalAlarmStops(buildRoute(-10 * MINUTE), listOf(0, 1), NOW))
        assertEquals(listOf(1), arrivalAlarmStops(buildRoute(-35 * MINUTE), listOf(0, 1), NOW))
        // Only the passed transfer was chosen
        assertEquals(listOf(1), arrivalAlarmStops(buildRoute(-35 * MINUTE), listOf(0), NOW))
    }

    @Test
    fun followsTheDelayWhenTellingAPassedStop() {
        assertEquals(0, nextStopTrain(buildRoute(-35 * MINUTE).withTrain(0) { it.copy(delay = 10) }, NOW))
    }

    @Test
    fun checksAndUnchecksStopsButNeverTheLastOne() {
        assertEquals(listOf(0, 1), toggleArrivalAlarmStop(listOf(1), 0))
        assertEquals(listOf(0), toggleArrivalAlarmStop(listOf(0, 1), 1))
        assertNull(toggleArrivalAlarmStop(listOf(0), 0))
    }

    @Test
    fun showsTheStopThatRingsNext() {
        val stops = listOf(AlarmStop(0, NOW - MINUTE), AlarmStop(1, NOW + 20 * MINUTE))
        assertEquals(stops[1], nextArrivalAlarmStop(stops, NOW))
        assertEquals(stops[1], nextArrivalAlarmStop(stops, NOW + 30 * MINUTE))
    }

    @Test
    fun marksEveryStationIdleWhenTheNextStationIsntOnTheRoute() {
        val stations = getStopStationStatus(buildRoute(10 * MINUTE), unknownStation, RideStatus.Loading)
        val idle = StopLineState(LineState.Idle, LineState.Idle)
        assertEquals(mapOf(10 to idle, 11 to idle, 20 to idle), stations)
    }

    @Test
    fun marksThePassedStationsWhileEnRoute() {
        val stations = getStopStationStatus(buildRoute(-15 * MINUTE), 11, RideStatus.InTransit)
        // Station 10 was visited, and the leg to 11 is under way
        assertEquals(StopLineState(LineState.Passed, LineState.InProgress), stations[10])
        assertEquals(StopLineState(LineState.InProgress, LineState.Idle), stations[11])
    }

    @Test
    fun hasNoEndDateWhenTheNextStationIsntOnTheRoute() {
        assertNull(getStatusEndDate(buildRoute(10 * MINUTE), RideStatus.Loading, 0, unknownStation, NOW))
        assertEquals(0 to 0, rideProgress(buildRoute(10 * MINUTE), unknownStation))
    }

    @Test
    fun waitingEndsOnTheDelayedDeparture() {
        val route = buildRoute(10 * MINUTE)
        assertEquals(route.trains[0].departureTime.epochMs(), getStatusEndDate(route, RideStatus.WaitForTrain, 0, 1, NOW))
        assertEquals(route.trains[0].departureTime.epochMs() + 5 * MINUTE, getStatusEndDate(route, RideStatus.WaitForTrain, 5, 1, NOW))
    }

    @Test
    fun followsTheRideFromThePlatformToTheTransferAndTheDestination() {
        assertEquals(RideStatus.WaitForTrain, rideProgressAt(buildRoute(10 * MINUTE), NOW).status)
        assertEquals(RideStatus.InTransit, rideProgressAt(buildRoute(-15 * MINUTE), NOW).status)
        assertEquals(RideStatus.InExchange, rideProgressAt(buildRoute(-35 * MINUTE), NOW).status)
        // The second leg left at minute 40; station 2 stays next for a minute of grace
        assertEquals(RideStatus.InTransit, rideProgressAt(buildRoute(-40 * MINUTE - 30_000), NOW).status)
        assertEquals(RideStatus.Arrived, rideProgressAt(buildRoute(-61 * MINUTE), NOW).status)
    }

    // ride-helpers.ts isOnRideTrains: the route list highlights the ride's trains, boarded anywhere, on that day only
    @Test
    fun aRouteIsOnTheRideTrainsWhenItsTrainsAndTimesOverlap() {
        val ride = buildRoute(-10 * MINUTE)
        assertTrue(isOnRideTrains(ride, ride))
        assertTrue(isOnRideTrains(ride, ride.withTrain(0) { it.copy(departureTime = it.departureTime.plusMinutes(10)) }))
        assertFalse(isOnRideTrains(ride, buildRoute(-10 * MINUTE + 24 * 60 * MINUTE)))
        assertFalse(isOnRideTrains(ride, ride.withTrain(0) { it.copy(trainNumber = 999) }))
        assertFalse(isOnRideTrains(null, ride))
    }
}
