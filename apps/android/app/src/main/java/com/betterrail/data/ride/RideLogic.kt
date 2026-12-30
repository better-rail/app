package com.betterrail.data.ride

import kotlinx.coroutines.async

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.arrivalDelay
import com.betterrail.data.routes.departureDelay
import com.betterrail.data.routes.stationDelay
import com.betterrail.data.time.IsraelTime
import java.time.LocalDateTime
import kotlin.math.ceil

// Ports of ride-helpers.ts, use-ride-progress/utils.ts, get-stop-stations-status.ts and arrival-alarm-helpers.ts.
// Route times are Israel wall-clock times; every comparison happens on the real clock, in epoch ms.

const val MINUTE_MS = 60_000L

/** An Israel wall-clock time as epoch ms. */
fun LocalDateTime.epochMs(): Long = atZone(IsraelTime.zone).toInstant().toEpochMilli()

fun epochToIsrael(ms: Long): LocalDateTime = LocalDateTime.ofInstant(java.time.Instant.ofEpochMilli(ms), IsraelTime.zone)

enum class RideStatus { WaitForTrain, InTransit, InExchange, Arrived, Stale, Loading }

/** The state of a stop's line segment or circle on the route timeline. */
enum class LineState { Idle, InProgress, Passed, Hidden }

data class StopLineState(val top: LineState, val bottom: LineState)

private fun Train.departureMs(delay: Int = this.delay) = departureTime.epochMs() + delay * MINUTE_MS
private fun Train.arrivalMs(delay: Int = this.delay) = arrivalTime.epochMs() + delay * MINUTE_MS

/** date-fns `differenceInMinutes(target, now, { roundingMethod: "ceil" })` */
fun minutesUntil(target: Long, now: Long): Int = ceil((target - now) / 60_000.0).toInt().let { if (it == 0) 0 else it }

/** Whether two routes are the same trip: departure time, first train and final destination. */
fun isSameRoute(a: RouteItem?, b: RouteItem): Boolean =
    a != null && a.departureTime == b.departureTime && a.trains.first().trainNumber == b.trains.first().trainNumber &&
        a.trains.last().destinationStationId == b.trains.last().destinationStationId

/**
 * Whether a route rides the same physical trains as the ride, even boarding or leaving them elsewhere. Train numbers
 * repeat daily, so the first trains' times must also overlap.
 */
fun isOnRideTrains(ride: RouteItem?, route: RouteItem): Boolean {
    if (ride == null || ride.trainNumbers != route.trainNumbers) return false
    val (a, b) = ride.trains.first() to route.trains.first()
    return !a.departureTime.isAfter(b.arrivalTime) && !b.departureTime.isAfter(a.arrivalTime)
}

/**
 * The delay a ride state heading to [nextStationId] counts its times with, as the server pushes it (station-delay.ts):
 * the boarding station's while waiting for a train, the incoming train's arrival forecast while still riding to a change
 * station, otherwise the alighting station's.
 */
fun rideStateDelay(route: RouteItem, nextStationId: Int, now: Long): Int {
    val index = route.trains.indexOfFirst { train -> train.stopStations.any { it.stationId == nextStationId } || train.originStationId == nextStationId }
    if (index == -1) return route.trains.find { it.destinationStationId == nextStationId }?.let(::arrivalDelay) ?: 0
    val train = route.trains[index]
    if (train.originStationId != nextStationId) return arrivalDelay(train)
    val incoming = route.trains.getOrNull(index - 1)
    if (incoming != null && incoming.arrivalMs(arrivalDelay(incoming)) > now) return arrivalDelay(incoming)
    return departureDelay(train)
}

/**
 * The delay a route's card shows at [now], counted as a ride on it would: the boarding station's forecast until the
 * train leaves it, then the forecast for where the rider gets off. The train's own delay stops growing once it is held
 * up between stations.
 */
fun currentDelay(route: RouteItem, now: Long): Int =
    if (route.trains.isEmpty()) route.delay else rideStateDelay(route, findClosestStationInRoute(route, now), now)

/** The station the ride is heading to next. */
fun findClosestStationInRoute(route: RouteItem, now: Long): Int {
    for (train in route.trains) {
        // Each station by its own forecast, like the server's pushes
        if (train.departureMs(departureDelay(train)) + MINUTE_MS > now) return train.originStationId
        for (station in train.stopStations) {
            if (station.departureTime.epochMs() + (stationDelay(train, station.stationId) + 1) * MINUTE_MS > now) return station.stationId
        }
        if (train.arrivalMs(arrivalDelay(train)) > now) return train.destinationStationId
    }
    return route.trains.last().destinationStationId
}

/** The train that stops at the station, or starts or ends there. */
fun getTrainFromStationId(route: RouteItem, stationId: Int): Train? =
    route.trains.find { train -> train.stopStations.any { it.stationId == stationId } }
        ?: route.trains.find { it.originStationId == stationId }
        ?: route.trains.find { it.destinationStationId == stationId }

fun getPreviousTrainFromStationId(route: RouteItem, stationId: Int): Train? {
    val train = getTrainFromStationId(route, stationId) ?: return null
    val index = route.trains.indexOfFirst { it.trainNumber == train.trainNumber }
    return if (index < 1) null else route.trains[index - 1]
}

/** The route with these trains, in order. */
fun getSelectedRide(routes: List<RouteItem>, trainNumbers: List<Int>): RouteItem? = routes.find { it.trainNumbers == trainNumbers }

fun getRideStatus(route: RouteItem, train: Train?, nextStationId: Int, delay: Int = train?.delay ?: 0, now: Long): RideStatus {
    if (train == null) return RideStatus.Loading

    if (train.originStationId == nextStationId) {
        if (route.trains[0].originStationId == train.originStationId) return RideStatus.WaitForTrain
        val previous = getPreviousTrainFromStationId(route, nextStationId)
        if (previous != null) {
            // Each train by its own forecast at the change station, whatever delay the countdown uses
            val timeToExchange = (previous.arrivalMs(arrivalDelay(previous)) - now) / 1000
            if (timeToExchange <= 0) return getRideStatus(route, previous, nextStationId, arrivalDelay(previous), now)
        }
    }

    if (train.destinationStationId == nextStationId) {
        val nextTrain = getTrainFromStationId(route, nextStationId)
        val timeToArrival = (train.arrivalMs(delay) - now) / 1000
        return when {
            nextTrain != null && nextTrain.departureMs(departureDelay(nextTrain)) >= now -> RideStatus.InExchange
            // Only the final leg arrives: once the onward train departs, the rider is on it
            timeToArrival >= 0 || train.trainNumber != route.trains.last().trainNumber -> RideStatus.InTransit
            else -> RideStatus.Arrived
        }
    }
    return RideStatus.InTransit
}

/** How long after its arrival (with the delay it last had) a ride counts as over, in case the delay grew since */
private const val RIDE_OVER_AFTER_MS = 60 * 60 * 1000L

fun isRideOver(route: RouteItem, now: Long): Boolean = now >= expectedArrivalMs(route) + RIDE_OVER_AFTER_MS

/**
 * [com.betterrail.data.routes.expectedArrival] as an instant. The delay is added in elapsed time, so it holds on the
 * night the clocks change.
 */
fun expectedArrivalMs(route: RouteItem): Long =
    route.trains.lastOrNull()?.let { it.arrivalMs(arrivalDelay(it)) } ?: route.arrivalTime.epochMs()

/** When the current ride state ends, in ms; null when the station isn't part of the route. */
fun getStatusEndDate(route: RouteItem, status: RideStatus, delay: Int, nextStationId: Int, now: Long): Long? {
    val train = getTrainFromStationId(route, nextStationId) ?: return null
    val departure = train.departureMs(delay)
    return when {
        status == RideStatus.WaitForTrain || status == RideStatus.InExchange -> departure
        status == RideStatus.InTransit && train.originStationId == nextStationId && departure > now ->
            (getPreviousTrainFromStationId(route, nextStationId) ?: train).arrivalMs(delay)
        else -> train.arrivalMs(delay)
    }
}

/** (index of the next stop on its train, the train's stop count); (0, 0) when the station isn't on the route. */
fun rideProgress(route: RouteItem, nextStationId: Int): Pair<Int, Int> {
    val train = getTrainFromStationId(route, nextStationId) ?: return 0 to 0
    val total = train.stopStations.size + 1
    val current = train.stopStations.indexOfFirst { it.stationId == nextStationId }
    if (current >= 0) return current to total
    for (candidate in route.trains) {
        if (nextStationId == candidate.destinationStationId) {
            val count = candidate.stopStations.size + 1
            return count - 1 to count
        }
    }
    return 0 to 0
}

/** The ride's live state as route details derives it every minute (use-ride-progress.ts). */
data class RideProgress(val status: RideStatus, val nextStationId: Int, val delay: Int, val minutesLeft: Int?, val stations: Map<Int, StopLineState>)

fun rideProgressAt(route: RouteItem, now: Long): RideProgress {
    val nextStationId = findClosestStationInRoute(route, now)
    val delay = rideStateDelay(route, nextStationId, now)
    val status = getRideStatus(route, getTrainFromStationId(route, nextStationId), nextStationId, delay, now)
    val end = getStatusEndDate(route, status, delay, nextStationId, now)
    return RideProgress(status, nextStationId, delay, end?.let { minutesUntil(it, now) }, getStopStationStatus(route, nextStationId, status))
}

/** The line states of every stop station by id, while a ride is on this route. */
fun getStopStationStatus(route: RouteItem, nextStationId: Int, status: RideStatus): Map<Int, StopLineState> {
    val states = LinkedHashMap<Int, StopLineState>()
    route.trains.flatMap { it.stopStations }.forEach { states[it.stationId] = StopLineState(LineState.Idle, LineState.Idle) }
    val passed = StopLineState(LineState.Passed, LineState.Passed)

    // The next station isn't on the route, e.g. while a refetched route replaces the previous one
    val train = getTrainFromStationId(route, nextStationId) ?: return states
    val trainIndex = route.trains.indexOf(train)
    for (i in 0 until trainIndex) route.trains[i].stopStations.forEach { states[it.stationId] = passed }

    if (train.originStationId != nextStationId) {
        val nextIndex = train.stopStations.indexOfFirst { it.stationId == nextStationId }
        if (nextIndex >= 0) states[nextStationId] = StopLineState(LineState.InProgress, LineState.Idle)
        var lastVisited = nextIndex - 1
        if (lastVisited >= 0) states[train.stopStations[lastVisited].stationId] = StopLineState(LineState.Passed, LineState.InProgress)
        // Heading to the destination, which isn't a stop station: every stop is behind
        if (nextIndex < 0) lastVisited = train.stopStations.size
        for (i in 0 until lastVisited) states[train.stopStations[i].stationId] = passed
    }

    val destination = train.destinationStationId
    if (destination == nextStationId && status != RideStatus.Arrived && train.stopStations.isNotEmpty()) {
        states[train.stopStations.last().stationId] = StopLineState(LineState.Passed, LineState.InProgress)
    }
    if (destination == nextStationId) {
        states[nextStationId] = if (status == RideStatus.Arrived) passed else StopLineState(LineState.Passed, LineState.InProgress)
    }
    return states
}

// -- Arrival alarm ----------------------------------------------------------

/** When a stop's alarm should ring: `leadMinutes` before its train's delayed arrival, in ms. */
fun arrivalAlarmFireDate(route: RouteItem, train: Int, leadMinutes: Int): Long {
    val t = route.trains[train]
    // A train ride shorter than the lead time rings as it departs, not at the stop before
    return maxOf(t.arrivalMs(arrivalDelay(t)) - leadMinutes * MINUTE_MS, t.departureMs(departureDelay(t)))
}

/** The first train that hasn't reached its stop yet, delays included, or -1 once the ride arrived. */
fun nextStopTrain(route: RouteItem, now: Long): Int = route.trains.indexOfFirst { it.arrivalMs(arrivalDelay(it)) > now }

/** The stops to ring before, by train: the rider's choice while it has a stop ahead, otherwise the next stop. */
fun arrivalAlarmStops(route: RouteItem, chosen: List<Int>?, now: Long): List<Int> {
    val next = nextStopTrain(route, now)
    if (next == -1) return emptyList()
    val ahead = chosen?.filter { it >= next && it < route.trains.size }.orEmpty()
    return ahead.ifEmpty { listOf(next) }
}

/** The stops after checking or unchecking one, or null when that would leave none. */
fun toggleArrivalAlarmStop(stops: List<Int>, train: Int): List<Int>? {
    val toggled = if (train in stops) stops - train else (stops + train).sorted()
    return toggled.ifEmpty { null }
}

/** The stop that rings next, or the last one once they all rang. */
fun nextArrivalAlarmStop(stops: List<AlarmStop>, now: Long): AlarmStop = stops.firstOrNull { it.fireDate > now } ?: stops.last()

/**
 * Runs [request] in [scope], so a caller that gives up (a Stop while the ride starts) can't lose its result: an answer
 * that arrives after the caller was cancelled goes to [onAbandoned] (which ends the ride the server made).
 */
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
suspend fun <T> requestOutlivingCaller(scope: kotlinx.coroutines.CoroutineScope, request: suspend () -> T, onAbandoned: (T) -> Unit): T {
    val call = scope.async { request() }
    try {
        return call.await()
    } catch (e: kotlinx.coroutines.CancellationException) {
        call.invokeOnCompletion { error -> if (error == null) onAbandoned(call.getCompleted()) }
        throw e
    }
}
