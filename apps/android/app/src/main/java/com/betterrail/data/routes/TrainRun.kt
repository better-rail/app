package com.betterrail.data.routes

/** The parts of its trains' runs that route details keep folded, since the rider isn't on board for them (iOS: `TrainRun.swift`). */
enum class RunPart {
    /** The first train's stations before the rider boards it */
    Earlier,
    /** The last train's stations after the rider leaves it */
    Later,
}

data class StationsOutsideJourney(val before: List<RouteStation>, val after: List<RouteStation>)

/** The stations before the rider's, and after them; none for a run that doesn't hold both. */
fun stationsOutsideJourney(train: Train): StationsOutsideJourney {
    val origin = train.routeStations.indexOfFirst { it.stationId == train.originStationId }
    val destination = train.routeStations.indexOfFirst { it.stationId == train.destinationStationId }
    if (origin < 0 || destination <= origin) return StationsOutsideJourney(emptyList(), emptyList())
    return StationsOutsideJourney(train.routeStations.take(origin), train.routeStations.drop(destination + 1))
}

/** The parts that hold any stations. What the trains run past the change stations isn't offered. */
fun runParts(trains: List<Train>): Set<RunPart> = buildSet {
    if (trains.isEmpty()) return@buildSet
    if (stationsOutsideJourney(trains.first()).before.isNotEmpty()) add(RunPart.Earlier)
    if (stationsOutsideJourney(trains.last()).after.isNotEmpty()) add(RunPart.Later)
}
