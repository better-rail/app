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

/**
 * The lines calling at both ends of the route: the ones a train from the one to the other runs on. A [dayType] leaves
 * out the lines that run through either end without calling on that timetable: the Nahariya – Modi'in trains call at
 * Hadera West only at night. Null goes by every timetable.
 */
fun RailLines.linesServing(route: UserRoute, dayType: DayType? = null): List<RailLine> {
    val ends = setOf(route.originId, route.destinationId)
    val skipping = dayType?.let { pattern(it).skipped }.orEmpty().filter { it.stationId in ends }.map { it.lineId }.toSet()
    return lines.filter { it.stationIds.containsAll(ends) && it.id !in skipping }
}

/**
 * The lines that take a rider from the one station to the other: the ones calling at both, or else every line of the
 * ways there with the fewest changes. By the day's timetable, or by the first with a way where that has none.
 */
fun RailLines.linesConnecting(route: UserRoute, dayType: DayType): List<RailLine> {
    for (type in listOf(dayType) + DAY_TYPES) {
        val pattern = pattern(type)
        val skipped = pattern.skipped.groupBy({ it.lineId }, { it.stationId })
        val running = lines.filter { it.id in pattern.lines }.map { it to it.stationIds.toSet() - skipped[it.id].orEmpty().toSet() }
        val found = fewestChanges(route, running)
        if (found.isNotEmpty()) return found
    }
    return emptyList()
}

/** Each of [lines] with the stations it calls at. */
private fun fewestChanges(route: UserRoute, lines: List<Pair<RailLine, Set<String>>>): List<RailLine> {
    /** How many changes each line is from a station; no entry for a line that can't be reached from it */
    fun changesFrom(stationId: String): Map<Int, Int> {
        val changes = HashMap<Int, Int>()
        val reached = hashSetOf(stationId)
        for (count in lines.indices) {
            val next = lines.indices.filter { it !in changes && lines[it].second.any(reached::contains) }
            if (next.isEmpty()) break
            for (index in next) {
                changes[index] = count
                reached += lines[index].second
            }
        }
        return changes
    }
    val there = changesFrom(route.originId)
    val back = changesFrom(route.destinationId)
    val totals = lines.indices.map { index -> there[index]?.let { out -> back[index]?.let { out + it } } }
    val fewest = totals.filterNotNull().minOrNull() ?: return emptyList()
    return lines.indices.filter { totals[it] == fewest }.map { lines[it].first }
}

/** The rider's lines, in the order of their routes, each once. */
fun RailLines.userLineIds(routes: List<UserRoute>, dayType: DayType? = null): List<String> {
    val ids = LinkedHashSet<String>()
    for (route in routes) for (line in linesServing(route, dayType)) ids += line.id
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
 * worth a warning on the home screen). Unlike RN, and as on iOS, a whole-line disruption that lists its live trains
 * counts only when one of them still has both ends of the route ahead of it, in the rider's direction: one the rider
 * could still be waiting for.
 */
fun concernsRoute(line: RailLine, disruption: Disruption, route: UserRoute): Boolean {
    if (!disruption.level.isDisrupted) return false
    val stretch = routeStretch(line, route)
    // A badly late train is listed once, with whatever else is wrong with it, so its delay counts here too
    val isLate = disruption.trains.any {
        it.status != AffectedTrainStatus.Cancelled && it.delayMinutes >= SEVERE_DELAY_MINUTES && hasAhead(line, route, it) ?: true
    }
    if (isLate) return true
    // One train, so it counts for the riders it would have taken across the part it no longer runs
    if (disruption.partlyCancelled) {
        return disruption.trains.any { train ->
            train.skippedStationIds.orEmpty().any { it in stretch } && hasAhead(line, route, train) ?: true
        }
    }
    disruption.section?.let { section -> return section.stationIds.any { it in stretch } }
    if (disruption.level == ServiceStatusLevel.MinorDelays) return false
    if (disruption.trains.isEmpty()) return true
    // A train off this line's stations can't be placed, so it counts
    return disruption.trains.any { hasAhead(line, route, it) ?: true }
}

/**
 * Whether the train has still to run from the route's origin to its destination, from its next stop (its whole run
 * when it never left) to where it was meant to end; null when either of those isn't on the line.
 */
private fun hasAhead(line: RailLine, route: UserRoute, train: AffectedTrain): Boolean? {
    val stations = line.stationIds
    val from = if (train.status == AffectedTrainStatus.Cancelled) train.originStationId else train.nextStationId ?: train.originStationId
    val a = stations.indexOf(from).takeIf { it >= 0 } ?: return null
    val b = stations.indexOf(train.destinationStationId).takeIf { it >= 0 } ?: return null
    val o = stations.indexOf(route.originId)
    val d = stations.indexOf(route.destinationId)
    if (o < 0 || d < 0) return false
    return if (a <= b) a <= o && o < d && d <= b else a >= o && o > d && d >= b
}

/** Something that stops the trains on a stretch: no service there, or trains turned back short of it. */
val DisruptionKind.stopsService: Boolean get() = this == DisruptionKind.Suspension || this == DisruptionKind.Curtailment

data class UserDisruption(val status: LineStatus, val disruption: Disruption, val route: UserRoute)

/** The disruptions in the rider's way, worst first, each once. */
fun RailLines.userDisruptions(
    snapshotLines: List<LineStatus>?,
    routes: List<UserRoute>,
    dayType: DayType? = null,
): List<UserDisruption> {
    if (snapshotLines == null) return emptyList()
    val found = ArrayList<UserDisruption>()
    val seen = HashSet<String>()
    for (route in routes) {
        for (line in linesServing(route, dayType)) {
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
 * The planner icon's traffic light (iOS `UserLines.alertLevel`): the worst disruption in the rider's way, null while
 * there is none, however the rest of the network runs.
 */
fun RailLines.alertLevel(
    snapshotLines: List<LineStatus>?,
    routes: List<UserRoute>,
    dayType: DayType? = null,
): ServiceStatusLevel? =
    trafficLight(userDisruptions(snapshotLines, routes, dayType).firstOrNull()?.disruption?.level)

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
 * The lines a station's alerts start out limited to: the ones that take the rider along their [routes] from or to it,
 * on any of the timetables. Null, for every line, at a station on none of their routes, or where those are all that call.
 */
fun RailLines.suggestedAlertLineIds(stationId: String, routes: List<UserRoute>): List<String>? {
    val calling = alertLinesFor(stationId).map { it.id }
    val theirs = routes.filter { it.originId == stationId || it.destinationId == stationId }.flatMap { route ->
        val direct = DAY_TYPES.flatMap { day -> linesServing(route, day).filter { it.id in pattern(day).lines } }
        direct.ifEmpty { linesConnecting(route, DayType.Weekday) }.map { it.id }
    }
    return calling.filter { it in theirs }.takeIf { it.isNotEmpty() && it != calling }
}

/**
 * The lines whose only trains calling at the station are the night's: by day and at the weekend they run through it,
 * as Nahariya – Modi'in does at Hadera West. The alerts' list of lines says so on them.
 */
fun RailLines.linesOnlyAtNight(stationId: String): Set<String> {
    val byDay = listOf(DayType.Weekday, DayType.Weekend).flatMap { day -> linesCallingAt(stationId, day).map { it.id } }
    return linesCallingAt(stationId, DayType.Night).map { it.id }.toSet() - byDay.toSet()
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

/**
 * The three schedules station alerts offer, one at a time (iOS StationAlertsCard `DaySchedule`): always, Sunday to
 * Thursday with the night trains after them, or Friday and Saturday.
 */
enum class AlertDaySchedule(val dayTypes: List<DayType>?) {
    Always(null),
    Weekday(listOf(DayType.Weekday, DayType.Night)),
    Weekend(listOf(DayType.Weekend)),
    ;

    companion object {
        /** The schedule the saved days are, or the nearest one: the night trains alone count as Sunday to Thursday */
        fun of(dayTypes: List<DayType>?): AlertDaySchedule {
            if (dayTypes.isNullOrEmpty()) return Always
            val weekday = dayTypes.any { it == DayType.Weekday || it == DayType.Night }
            val weekend = DayType.Weekend in dayTypes
            return when {
                weekday && !weekend -> Weekday
                weekend && !weekday -> Weekend
                else -> Always
            }
        }
    }
}
