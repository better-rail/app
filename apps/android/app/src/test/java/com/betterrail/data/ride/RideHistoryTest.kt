package com.betterrail.data.ride

import androidx.datastore.core.DataStore
import com.betterrail.data.prefs.storeJson
import com.betterrail.data.ride.RideRecord.End
import com.betterrail.data.ride.RideRecord.Source
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.TrainPosition
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

/** `RideHistoryTests.swift` */
class RideRecordTest {
    /** The two-leg fixture, with the last train's arrival forecast; null for a route without live data */
    private fun route(arrivalDelay: Int?): RouteItem =
        buildRoute(10 * MINUTE).withTrain(1) { it.copy(stationDelays = arrivalDelay?.let { delay -> mapOf(3 to delay) }.orEmpty()) }

    private fun history(vararg rides: RideRecord) = rides.fold(RideHistoryData(), RideHistoryData::record)

    @Test
    fun aRideKeepsItsTrainsStationsAndSchedule() {
        val route = route(4)
        val ride = RideRecord.of("ride-1", route, delaysAt = NOW, source = Source.Manual, startedAt = NOW)
        assertEquals(listOf(100, 200), ride.legs.map { it.trainNumber })
        assertEquals(listOf(1 to 2, 2 to 3), ride.legs.map { it.originStationId to it.destinationStationId })
        assertEquals(listOf(listOf(10, 11), listOf(20)), ride.legs.map { it.stopStationIds })
        assertEquals(NOW + 10 * MINUTE, ride.legs[0].departureTime)
        assertEquals(route.arrivalTime.epochMs(), ride.legs[1].arrivalTime)
        assertEquals(4, ride.legs[1].arrivalDelay)
        assertNull(ride.end)
    }

    // Without live data the app shows a train as on time; the history must not count it as punctual
    @Test
    fun anUnknownDelayIsNotZero() {
        val ride = RideRecord.of("ride-1", route(null), delaysAt = NOW)
        assertTrue(ride.legs.all { it.arrivalDelay == null && it.departureDelay == null && it.arrivalDelayAt == null })

        val onTime = route(null).withTrain(1) { it.copy(position = TrainPosition(0, null, null)) }
        assertEquals(0, RideRecord.of("ride-1", onTime, delaysAt = NOW).legs[1].arrivalDelay)
        // A position without a delay says nothing about it
        val noDelay = route(null).withTrain(1) { it.copy(position = TrainPosition(null, 2, 3)) }
        assertNull(RideRecord.of("ride-1", noDelay, delaysAt = NOW).legs[1].arrivalDelay)
        // Also once the live ride's route was stored and read again
        assertNull(RideRecord.of("ride-1", StoredRoute.decode(StoredRoute.encode(noDelay))!!, delaysAt = NOW).legs[1].arrivalDelay)
    }

    @Test
    fun theNewestKnownDelayWinsInAnyOrder() {
        val early = RideRecord.of("ride-1", route(1), delaysAt = NOW, source = Source.Manual)
        val late = RideRecord.of("ride-1", route(7), delaysAt = NOW + 60 * MINUTE, end = End.Arrived)
        // The day's trains no longer list the ride's delay
        val blank = RideRecord.of("ride-1", route(null), delaysAt = NOW + 300 * MINUTE)
        for (order in listOf(arrayOf(early, late, blank), arrayOf(blank, late, early), arrayOf(late, early, blank))) {
            val ride = history(*order).rides.single()
            assertEquals(7, ride.legs[1].arrivalDelay)
            assertEquals(NOW + 60 * MINUTE, ride.legs[1].arrivalDelayAt)
            assertEquals(Source.Manual to End.Arrived, ride.source to ride.end)
        }
    }

    @Test
    fun anEndedRideIsNeverReopenedOrEndedTwice() {
        val route = route(null)
        val ride = history(
            RideRecord.of("ride-1", route, null, end = End.Stopped, stoppedAt = NOW + 20 * MINUTE),
            RideRecord.of("ride-1", route, null, source = Source.Automatic, startedAt = NOW),
            RideRecord.of("ride-1", route, null, end = End.Stopped, stoppedAt = NOW + 90 * MINUTE),
            RideRecord.of("ride-1", route, null, end = End.Arrived),
        ).rides.single()
        assertEquals(End.Stopped, ride.end)
        assertEquals(NOW + 20 * MINUTE, ride.stoppedAt)
        assertEquals(NOW, ride.startedAt)
    }

    // Stopped by a killed receiver, without the time; the copy it kept may still have it
    @Test
    fun aStopTimeFoundLaterIsKept() {
        val ride = history(
            RideRecord.of("ride-1", route(null), null, end = End.Stopped),
            RideRecord.of("ride-1", route(null), null, end = End.Stopped, stoppedAt = NOW),
        ).rides.single()
        assertEquals(NOW, ride.stoppedAt)
    }

    // The server says 0 when it has no live data, so its word is kept next to the forecasts and never replaces one; a
    // forecast read after the arrival doesn't replace it either
    @Test
    fun theServersArrivalDelayIsKeptApartFromForecasts() {
        val arrived = RideRecord.of("ride-1", route(6), delaysAt = NOW).arrived(0)
        assertEquals(End.Arrived, arrived.end)
        assertEquals(6 to 0, arrived.legs[1].arrivalDelay to arrived.reportedArrivalDelay)
        val refetched = history(arrived, RideRecord.of("ride-1", route(2), delaysAt = NOW + 80 * MINUTE)).rides.single()
        assertEquals(2 to 0, refetched.legs[1].arrivalDelay to refetched.reportedArrivalDelay)
        // A rider who stopped it afterwards still stopped it
        assertEquals(End.Stopped, RideRecord.of("ride-1", route(2), NOW, end = End.Stopped).arrived(9).end)
    }

    // Once the train left the boarding station, only its forecast for the next ones may remain
    @Test
    fun theDepartureDelayOutlivesItsForecast() {
        val boarding = RideRecord.of("ride-1", route(null).withTrain(1) { it.copy(stationDelays = mapOf(2 to 5)) }, delaysAt = NOW)
        val riding = RideRecord.of("ride-1", route(null), delaysAt = NOW + 20 * MINUTE)
        assertEquals(5, boarding.legs[1].departureDelay)
        assertFalse(boarding.isCoveredBy(riding))
        assertTrue(riding.isCoveredBy(boarding))
        for (order in listOf(arrayOf(boarding, riding), arrayOf(riding, boarding))) {
            assertEquals(5, history(*order).rides.single().legs[1].departureDelay)
        }
    }

    // The train's current delay is only taken for a station it hasn't been through
    @Test
    fun theTrainsLaterDelayIsntTheBoardingOne() {
        val riding = route(12).withTrain(1) { it.copy(delay = 12, position = TrainPosition(12, null, null)) }
        // The API lists forecasts for the stations ahead only
        assertNull(RideRecord.of("ride-1", riding, delaysAt = NOW).legs[1].departureDelay)
        // No station forecasts at all: known until the train left
        val trainOnly = riding.withTrain(1) { it.copy(stationDelays = emptyMap()) }
        val departure = trainOnly.trains[1].departureTime.epochMs()
        assertEquals(12, RideRecord.of("ride-1", trainOnly, delaysAt = departure + 5 * MINUTE).legs[1].departureDelay)
        assertNull(RideRecord.of("ride-1", trainOnly, delaysAt = departure + 20 * MINUTE).legs[1].departureDelay)
    }

    @Test
    fun aCancellationNoLongerListedIsntCovered() {
        val seen = RideRecord.of("ride-1", route(3).withTrain(0) { it.copy(isCancelled = true) }, delaysAt = NOW)
        assertFalse(seen.isCoveredBy(RideRecord.of("ride-1", route(3), delaysAt = NOW + MINUTE)))
        // Only the forecast changed: nothing to write
        assertTrue(RideRecord.of("ride-1", route(3), delaysAt = NOW).isCoveredBy(RideRecord.of("ride-1", route(9), delaysAt = NOW + MINUTE)))
    }

    @Test
    fun theHistoryRoundTrips() {
        val data = history(RideRecord.of("ride-1", route(null), NOW, Source.Automatic, NOW, End.Stopped, NOW), RideRecord.of("ride-2", route(3), NOW))
        val json = storeJson.encodeToString(RideHistoryData.serializer(), data)
        assertEquals(data, storeJson.decodeFromString(RideHistoryData.serializer(), json))
    }
}

class RideHistoryTest {
    private class FakeStore : DataStore<RideHistoryData> {
        private val lock = Mutex()
        var fails = false
        var gate: CompletableDeferred<Unit>? = null
        override val data = MutableStateFlow(RideHistoryData())
        override suspend fun updateData(transform: suspend (RideHistoryData) -> RideHistoryData) = lock.withLock {
            gate?.await()
            if (fails) throw IOException("disk full")
            transform(data.value).also { data.value = it }
        }
    }

    private val store = FakeStore()
    private var generation = 0
    private var resetting = false
    private val ids get() = store.data.value.rides.map { it.id }

    private fun TestScope.history() = RideHistory(store, this, { generation.takeUnless { resetting } }, { it == generation && !resetting })
    private fun ride(id: String) = RideRecord.of(id, buildRoute(10 * MINUTE), delaysAt = NOW)

    @Test
    fun aFailedWriteIsSavedWithTheNextRide() = runTest {
        val history = history()
        var saved = 0
        store.fails = true
        history.record(ride("ride-1")) { saved++ }
        advanceUntilIdle()
        assertEquals(0, saved)

        store.fails = false
        history.record(ride("ride-2"))
        advanceUntilIdle()
        assertEquals(listOf("ride-1", "ride-2"), ids)
        assertEquals(1, saved)
    }

    // A ride read from the preferences before "Delete all data" and handed over after it
    @Test
    fun aRideReadBeforeAResetIsDropped() = runTest {
        val history = history()
        val taken = history.authorize()
        generation++
        var saved = false
        history.record(ride("ride-1"), taken = taken) { saved = true }
        advanceUntilIdle()
        assertTrue(ids.isEmpty())
        assertTrue(saved)
    }

    // The reset ends the live ride itself; that write failing or waiting mustn't bring the ride back afterwards
    @Test
    fun aRideTheResetEndsIsNeverSaved() = runTest {
        val history = history()
        generation++
        resetting = true
        store.fails = true
        history.record(ride("ride-1"))
        advanceUntilIdle()
        resetting = false
        store.fails = false
        history.record(ride("ride-2"))
        advanceUntilIdle()
        assertEquals(listOf("ride-2"), ids)
    }

    // "Delete all data" while a ride waits for the disk: it mustn't land after the store was cleared
    @Test
    fun aResetDropsWhatWasRecordedBeforeIt() = runTest {
        val history = history()
        val gate = CompletableDeferred<Unit>().also { store.gate = it }
        history.record(ride("ride-1"))
        advanceUntilIdle()
        generation++
        gate.complete(Unit)
        advanceUntilIdle()
        assertTrue(ids.isEmpty())

        history.record(ride("ride-2"))
        advanceUntilIdle()
        assertEquals(listOf("ride-2"), ids)
    }
}
