package com.betterrail.data.routes

import com.betterrail.data.ride.train
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The iOS app's are `TrainRunTests` */
class TrainRunTest {
    private fun train(origin: Int, destination: Int, vararg run: Int) =
        train(1, origin, destination, departure = 0, arrival = 0, stops = emptyList())
            .copy(routeStations = run.map { RouteStation(it, "10:00", platform = 1, platformChanged = false, cancelled = false) })

    @Test
    fun splitsTheRunAroundTheJourney() {
        val outside = stationsOutsideJourney(train(3, 5, 1, 2, 3, 4, 5, 6))
        assertEquals(listOf(1, 2), outside.before.map { it.stationId })
        assertEquals(listOf(6), outside.after.map { it.stationId })
    }

    @Test
    fun aRunWithoutTheJourneyHasNothingOutside() {
        for (train in listOf(train(3, 5), train(3, 5, 1, 2, 3), train(3, 5, 5, 4, 3))) {
            assertEquals(StationsOutsideJourney(emptyList(), emptyList()), stationsOutsideJourney(train))
        }
    }

    @Test
    fun onlyTheOuterEndsCount() {
        assertTrue(runParts(listOf(train(1, 3, 1, 2, 3))).isEmpty())
        val first = train(2, 3, 1, 2, 3, 4)
        assertEquals(setOf(RunPart.Earlier), runParts(listOf(first, train(3, 5, 2, 3, 4, 5))))
        assertEquals(setOf(RunPart.Earlier, RunPart.Later), runParts(listOf(first)))
    }
}
