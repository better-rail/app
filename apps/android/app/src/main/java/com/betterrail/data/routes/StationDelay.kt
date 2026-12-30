package com.betterrail.data.routes

import com.betterrail.data.api.ApiEtaDiffTime
import java.time.LocalDateTime
import kotlin.math.roundToInt

/** The rail API's `etaDiffTimes` by station id, rounded to whole minutes. */
fun stationDelays(etaDiffTimes: List<ApiEtaDiffTime>?): Map<Int, Int> =
    etaDiffTimes.orEmpty().mapNotNull { entry -> entry.difMin?.takeIf { it.isFinite() }?.let { entry.stationId to it.roundToInt() } }.toMap()

/**
 * The train's expected delay (minutes) at [stationId]: the station's own live forecast, or the train's delay when the
 * rail API has none for it (station-delay.ts). Never negative: trains don't leave early, so an early forecast would
 * only rush the rider.
 */
fun stationDelay(train: Train, stationId: Int): Int = maxOf(0, train.stationDelays[stationId] ?: train.delay)

/** Whether the train has already left [stationId] by its live position. Standing there or unknown counts as false. */
fun hasPassedStation(train: Train, stationId: Int): Boolean {
    val position = train.position ?: return false
    val current = position.currentLastStation?.takeIf { it != 0 } ?: return false
    val currentIndex = train.routeStations.indexOfFirst { it.stationId == current }
    val stationIndex = train.routeStations.indexOfFirst { it.stationId == stationId }
    if (currentIndex == -1 || stationIndex == -1) return false
    // nextStation is 0 while the train stands at currentLastStation, and null when the API can't tell
    if (stationIndex == currentIndex) return position.nextStation != null && position.nextStation != 0
    return stationIndex < currentIndex
}

/** The delay to show at [stationId]: none once the train left it, since the API has no actual times. */
fun displayedStationDelay(train: Train, stationId: Int): Int = if (hasPassedStation(train, stationId)) 0 else stationDelay(train, stationId)

/** The delay at the station the rider boards the train. */
fun departureDelay(train: Train): Int = stationDelay(train, train.originStationId)

/** The delay at the station the rider gets off the train. */
fun arrivalDelay(train: Train): Int = stationDelay(train, train.destinationStationId)

/**
 * When the rider gets off the route's last train, by the live forecast for that station. The train's own delay is the
 * one it had at the last station it left, so a train held up on the way arrives later than that delay says. Counted
 * from the train's own arrival time: a refresh replaces the trains and keeps the route's times.
 */
fun expectedArrival(route: RouteItem): LocalDateTime {
    val last = route.trains.lastOrNull() ?: return route.arrivalTime.plusMinutes(route.delay.toLong())
    return last.arrivalTime.plusMinutes(arrivalDelay(last).toLong())
}
