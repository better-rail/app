package com.betterrail.data.routes

data class StationsOutsideJourney(val before: List<RouteStation>, val after: List<RouteStation>)

/** The stations before the rider's, and after them; none for a run that doesn't hold both (iOS: `TrainRun.swift`). */
fun stationsOutsideJourney(train: Train): StationsOutsideJourney {
    val origin = train.routeStations.indexOfFirst { it.stationId == train.originStationId }
    val destination = train.routeStations.indexOfFirst { it.stationId == train.destinationStationId }
    if (origin < 0 || destination <= origin) return StationsOutsideJourney(emptyList(), emptyList())
    return StationsOutsideJourney(train.routeStations.take(origin), train.routeStations.drop(destination + 1))
}
