package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.StopStation
import com.betterrail.data.routes.Train

const val MINUTE = 60_000L

/** A fixed "now", so a test never straddles a minute boundary. */
const val NOW = 1_796_000_000_000L

fun train(number: Int, origin: Int, destination: Int, departure: Long, arrival: Long, stops: List<Pair<Int, Long>>, delay: Int = 0, platform: Int = 0) = Train(
    trainNumber = number,
    originStationId = origin,
    destinationStationId = destination,
    departureTime = epochToIsrael(departure),
    arrivalTime = epochToIsrael(arrival),
    originPlatform = platform,
    destinationPlatform = 0,
    stopStations = stops.map { (id, time) -> StopStation(id, epochToIsrael(time), epochToIsrael(time), 0, false, false) },
    routeStations = emptyList(),
    lastStopStationId = destination,
    isLastStopChanged = false,
    isCancelled = false,
    originCancelled = false,
    destinationCancelled = false,
    originPlatformChanged = false,
    destinationPlatformChanged = false,
    delay = delay,
    position = null,
    carType = null,
)

/**
 * The RN fixture (test/fixtures/ride-route.ts): a two-leg route with an exchange at station 2,
 * train 100: 1 -> (10, 11) -> 2 and train 200: 2 -> (20) -> 3. A negative offset is a route in progress.
 */
fun buildRoute(departureOffset: Long, now: Long = NOW): RouteItem {
    val departure = now + departureOffset
    val first = train(100, 1, 2, departure, departure + 30 * MINUTE, listOf(10 to departure + 10 * MINUTE, 11 to departure + 20 * MINUTE))
    val second = train(200, 2, 3, departure + 40 * MINUTE, departure + 60 * MINUTE, listOf(20 to departure + 50 * MINUTE))
    return route(listOf(first, second))
}

fun route(trains: List<Train>) = RouteItem(trains.first().departureTime, trains.last().arrivalTime, trains, delay = 0, isCancelled = false)

fun RouteItem.withTrain(index: Int, transform: (Train) -> Train) = copy(trains = trains.mapIndexed { i, t -> if (i == index) transform(t) else t })
