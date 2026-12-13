package com.betterrail.data.status

// The lines a rider travels, from the route they are planning and the ones they keep as favourites (RN
// screens/service-status/user-lines.ts): the status list brings those lines up first, and the home screen warns of a
// disruption in their way.

data class UserRoute(val originId: String, val destinationId: String)

/** The routes the rider travels: the one planned now, then the favourites, each pair once whichever way round. */
fun userRoutes(planOriginId: String?, planDestinationId: String?, favorites: List<Pair<String, String>>): List<UserRoute> {
    val routes = ArrayList<UserRoute>()
    val seen = HashSet<String>()
    fun add(originId: String?, destinationId: String?) {
        if (originId.isNullOrEmpty() || destinationId.isNullOrEmpty() || originId == destinationId) return
        if (seen.add(listOf(originId, destinationId).sorted().joinToString("-"))) routes += UserRoute(originId, destinationId)
    }
    add(planOriginId, planDestinationId)
    for ((origin, destination) in favorites) add(origin, destination)
    return routes
}

/** The lines calling at both ends of the route: the ones a train from the one to the other runs on. */
fun RailLines.linesServing(route: UserRoute): List<RailLine> =
    lines.filter { route.originId in it.stationIds && route.destinationId in it.stationIds }

/** The rider's lines, in the order of their routes, each once. */
fun RailLines.userLineIds(routes: List<UserRoute>): List<String> {
    val ids = LinkedHashSet<String>()
    for (route in routes) for (line in linesServing(route)) ids += line.id
    return ids.toList()
}

/** The stations of [line] from one end of the route to the other, inclusive, in the line's order. */
fun routeStretch(line: RailLine, route: UserRoute): List<String> {
    val a = line.stationIds.indexOf(route.originId)
    val b = line.stationIds.indexOf(route.destinationId)
    if (a < 0 || b < 0) return emptyList()
    return line.stationIds.subList(minOf(a, b), maxOf(a, b) + 1)
}

/**
 * Whether the disruption is in the rider's way on the route: it names a stretch that overlaps the rider's, or it
 * concerns the whole line and is worse than a few minutes' delay (a few late trains somewhere along the line are not
 * worth a warning on the home screen).
 */
fun concernsRoute(line: RailLine, disruption: Disruption, route: UserRoute): Boolean {
    if (!disruption.level.isDisrupted) return false
    val section = disruption.section ?: return disruption.level != ServiceStatusLevel.MinorDelays
    val stretch = routeStretch(line, route)
    return section.stationIds.any { it in stretch }
}

data class UserDisruption(val status: LineStatus, val disruption: Disruption, val route: UserRoute)

/** The disruptions in the rider's way, worst first, each once. */
fun RailLines.userDisruptions(snapshotLines: List<LineStatus>?, routes: List<UserRoute>): List<UserDisruption> {
    if (snapshotLines == null) return emptyList()
    val found = ArrayList<UserDisruption>()
    val seen = HashSet<String>()
    for (route in routes) {
        for (line in linesServing(route)) {
            val status = snapshotLines.firstOrNull { it.lineId == line.id } ?: continue
            for (disruption in status.disruptions) {
                val key = "${line.id}:${disruption.id}"
                if (key in seen || !concernsRoute(line, disruption, route)) continue
                seen += key
                found += UserDisruption(status, disruption, route)
            }
        }
    }
    return found.sortedByDescending { it.disruption.level.ordinal }
}

/**
 * The network's level as a traffic light: green while all is well, orange for minor delays, red for anything worse;
 * null when nothing runs or nothing is known, so the icon keeps its usual colour.
 */
fun trafficLight(level: ServiceStatusLevel?): ServiceStatusLevel? = when (level) {
    ServiceStatusLevel.GoodService, ServiceStatusLevel.MinorDelays -> level
    ServiceStatusLevel.SevereDelays, ServiceStatusLevel.PartSuspended, ServiceStatusLevel.Suspended -> ServiceStatusLevel.SevereDelays
    ServiceStatusLevel.NoService, ServiceStatusLevel.Unknown, null -> null
}

// --- Station alerts' lines (RN station-alerts-lines.ts) --------------------------------------------------------

/** The lines that call at the station on any of the day's timetables, in catalogue order. */
fun RailLines.alertLinesFor(stationId: String): List<RailLine> {
    val ids = DAY_TYPES.flatMap { day -> linesCallingAt(stationId, day).map { it.id } }.toSet()
    return lines.filter { it.id in ids }
}

/**
 * A choice among [all] after one of them was tapped: from every one (null) to just that one; then it joins or leaves
 * the set. A set that empties, or grows to every one, means every one again. Used for the lines and for the days.
 */
fun <T> toggleChoice(chosen: List<T>?, id: T, all: List<T>): List<T>? {
    val next = when {
        chosen == null -> listOf(id)
        id in chosen -> chosen - id
        else -> chosen + id
    }
    if (next.isEmpty() || all.all { it in next }) return null
    return all.filter { it in next }
}
