package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.arrivalDelay
import com.betterrail.data.routes.departureDelay
import com.betterrail.data.routes.stationDelay

/**
 * Where a ride's train is along the route at a moment: on one of the route's trains, between two of its calls. An
 * estimate from the timetable and each station's delay forecast, at an even speed between two calls; the rail API says
 * which station a train last reached, never where it is between two. (iOS: RidePosition.swift)
 */
data class RidePosition(
    /** The train's index in the route's `trains` */
    val trainIndex: Int,
    /** The stretch of that train the ride is on: the index of the call it left among [callStationIds], 0 being the station the rider boarded at */
    val stretch: Int,
    /** How far along the stretch: 0 leaving its first call, 1 at its second, where it stays while the train stands there or the rider waits for the next train */
    val fraction: Double,
)

/** The stations the train calls at on the route, in order: where the rider boards, the stops it doesn't skip, and where the rider gets off */
val Train.callStationIds: List<Int>
    get() = listOf(originStationId) + stopStations.filterNot { it.cancelled }.map { it.stationId } + destinationStationId

/**
 * When the train reaches and leaves each of [callStationIds], by each station's own delay forecast, in epoch ms. It
 * "reaches" the boarding station when it leaves it, and "leaves" the last one when it gets there.
 */
private fun Train.callTimes(): List<Pair<Long, Long>> {
    val origin = departureTime.epochMs() + departureDelay(this) * MINUTE_MS
    val destination = arrivalTime.epochMs() + arrivalDelay(this) * MINUTE_MS
    val stops = stopStations.filterNot { it.cancelled }.map { stop ->
        val delay = stationDelay(this, stop.stationId) * MINUTE_MS
        (stop.arrivalTime.epochMs() + delay) to (stop.departureTime.epochMs() + delay)
    }
    return listOf(origin to origin) + stops + (destination to destination)
}

/** Where the ride is at [now]; null before its first train leaves, and for a route without trains */
fun ridePositionAt(route: RouteItem, now: Long): RidePosition? {
    var position: RidePosition? = null
    route.trains.forEachIndexed { trainIndex, train ->
        val times = train.callTimes()
        // Not on this train yet: still where the last one left the rider, if there was one
        if (now < times[0].second) return position
        for (stretch in 0 until times.size - 1) {
            val start = times[stretch].second
            val end = times[stretch + 1].first
            if (now < end) {
                val length = (end - start).toDouble()
                val fraction = if (length > 0) (now - start) / length else 1.0
                return RidePosition(trainIndex, stretch, fraction.coerceIn(0.0, 1.0))
            }
            position = RidePosition(trainIndex, stretch, 1.0)
            // Standing at the stretch's end
            if (now < times[stretch + 1].second) return position
        }
    }
    return position
}

/** The stations the ride has reached by [position], in order: the one it boarded at, and every call since */
fun stationIdsReachedBy(route: RouteItem, position: RidePosition): List<Int> =
    route.trains.flatMapIndexed { index, train ->
        val calls = train.callStationIds
        when {
            index < position.trainIndex -> calls
            index > position.trainIndex -> emptyList()
            // The call the stretch started at, and the one it ends at once the train is there
            else -> calls.take(position.stretch + if (position.fraction >= 1) 2 else 1)
        }
    }
