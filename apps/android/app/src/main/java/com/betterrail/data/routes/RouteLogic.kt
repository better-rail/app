package com.betterrail.data.routes

import com.betterrail.data.time.IsraelTime
import java.time.LocalDate
import java.time.LocalDateTime
import kotlin.math.abs

// ---------------------------------------------------------------------------
// Duration flags (route-duration-flags.ts)
// ---------------------------------------------------------------------------

private const val MINUTE_MS = 60_000L

private fun isOneHourDifference(a: LocalDateTime, b: LocalDateTime) = abs(IsraelTime.between(a, b).toMillis()) <= 59 * MINUTE_MS

/** Flags are relative to the routes compared against, so compute them over every route on display. */
fun withDurationFlags(routes: List<RouteItem>): List<RouteItem> = routes.map { route ->
    route.copy(
        isMuchLonger = isMuchLonger(route, routes),
        isMuchShorter = isMuchShorter(route, routes),
        overtakenBy = findOvertakingRoute(route, routes),
    )
}

/** A later train that gets there sooner, with no more changes: waiting for it beats taking this one. */
fun findOvertakingRoute(route: RouteItem, others: List<RouteItem>): OvertakingRoute? {
    var best: RouteItem? = null
    for (other in others) {
        val overtakes = other !== route &&
            !other.isCancelled &&
            other.trains.size <= route.trains.size &&
            other.departureTime >= route.departureTime &&
            other.arrivalTime <= route.arrivalTime &&
            (other.departureTime > route.departureTime || other.arrivalTime < route.arrivalTime)
        val current = best
        if (overtakes && (current == null || other.arrivalTime < current.arrivalTime ||
                (other.arrivalTime == current.arrivalTime && other.departureTime < current.departureTime))
        ) {
            best = other
        }
    }
    return best?.let { OvertakingRoute(it.departureTime, it.arrivalTime, it.trainNumbers) }
}

private fun isMuchLonger(route: RouteItem, others: List<RouteItem>): Boolean = others.any { other ->
    if (!isOneHourDifference(route.trains[0].departureTime, other.trains[0].departureTime)) return@any false
    // A change against a direct train only needs 15 minutes to count, so riders pick the comfortable journey
    val minutes = if (route.isExchange && !other.isExchange) 15 else 30
    route.durationMillis - other.durationMillis >= minutes * MINUTE_MS
}

private fun isMuchShorter(route: RouteItem, others: List<RouteItem>): Boolean = others.any { other ->
    if (!isOneHourDifference(route.trains[0].departureTime, other.trains[0].departureTime)) return@any false
    val minutes = if (!route.isExchange && other.isExchange) 15 else 30
    other.durationMillis - route.durationMillis >= minutes * MINUTE_MS
}

// ---------------------------------------------------------------------------
// Search (search-routes.ts)
// ---------------------------------------------------------------------------

/** An empty timetable is an expected outcome; request failures must remain errors. */
class RoutesNotFoundException : Exception("Not found")

/** Looks up to three days ahead when the requested day has no trains. */
suspend fun searchRoutes(
    getRoutes: suspend (LocalDateTime) -> List<RouteItem>,
    requestedTime: LocalDateTime,
): RouteSearchResult {
    for (dayOffset in 0 until 4) {
        val resolvedTime = requestedTime.plusDays(dayOffset.toLong())
        val routes = getRoutes(resolvedTime)
        if (routes.isEmpty()) continue
        val resultType = when {
            dayOffset > 0 -> ResultType.DifferentDate
            else -> {
                val closest = routes.minByOrNull { abs(IsraelTime.between(requestedTime, it.departureTime).toMillis()) }
                if (closest != null && abs(IsraelTime.between(requestedTime, closest.departureTime).toMinutes()) >= 90) {
                    ResultType.DifferentHour
                } else {
                    ResultType.Normal
                }
            }
        }
        return RouteSearchResult(routes, requestedTime, resolvedTime, resultType)
    }
    throw RoutesNotFoundException()
}

// ---------------------------------------------------------------------------
// Route list data (route-list-query.ts, settings.ts)
// ---------------------------------------------------------------------------

sealed interface RouteListItem {
    data class DateHeader(val date: LocalDate) : RouteListItem
    data class Route(val route: RouteItem) : RouteListItem
}

fun upsertRouteResult(results: List<RouteSearchResult>, result: RouteSearchResult): List<RouteSearchResult> =
    (results.filter { it.requestedTime != result.requestedTime } + result).sortedBy { it.requestedTime }

fun organizeRouteResults(results: List<RouteSearchResult>): List<RouteListItem> {
    // Adjacent service days can both include the same after-midnight departure
    val byId = LinkedHashMap<String, RouteItem>()
    results.flatMap { it.routes }.forEach { byId[it.id] = it }
    // Each day's flags only saw that day's routes; after-midnight trains need the evening before too
    val routes = withDurationFlags(byId.values.toList()).sortedBy { it.departureTime }
    val data = ArrayList<RouteListItem>()
    var previous: LocalDate? = null
    for (route in routes) {
        val date = route.trains[0].departureTime.toLocalDate()
        if (date != previous) data += RouteListItem.DateHeader(date)
        data += RouteListItem.Route(route)
        previous = date
    }
    return data
}

/** Drops routes the filters hide and date headers left empty. Slow trains include ones a later train beats. */
fun filterRouteData(data: List<RouteListItem>, hideSlowTrains: Boolean, maxChanges: Int?): List<RouteListItem> {
    if (!hideSlowTrains && maxChanges == null) return data
    val result = ArrayList<RouteListItem>()
    var pendingHeader: RouteListItem.DateHeader? = null
    for (item in data) {
        when (item) {
            is RouteListItem.DateHeader -> pendingHeader = item
            is RouteListItem.Route -> {
                val route = item.route
                val slow = hideSlowTrains && (route.isMuchLonger || route.overtakenBy != null)
                val tooManyChanges = maxChanges != null && route.trains.size - 1 > maxChanges
                if (!slow && !tooManyChanges) {
                    pendingHeader?.let { result += it }
                    pendingHeader = null
                    result += item
                }
            }
        }
    }
    return result
}

/** The row to open the list on: the train closest to the requested time, or its date header when it's the day's first. */
fun initialScrollIndex(data: List<RouteListItem>, time: LocalDateTime, dateType: DateType): Int? {
    val routes = data.filterIsInstance<RouteListItem.Route>()
    if (routes.isEmpty()) return null
    val closest = routes.minByOrNull { item ->
        val t = if (dateType == DateType.Departure) item.route.trains.first().departureTime else item.route.trains.last().arrivalTime
        abs(IsraelTime.between(time, t).toMillis())
    } ?: return null
    val index = data.indexOf(closest)
    // The first train of a later day must never hide the date that tells it apart from today
    return if (index > 0 && data[index - 1] is RouteListItem.DateHeader) index - 1 else index
}

data class RouteListWarning(val requestedTime: LocalDateTime, val routesDate: LocalDateTime, val type: ResultType)

fun routeListWarning(results: List<RouteSearchResult>): RouteListWarning? {
    val result = results.firstOrNull { it.resultType != ResultType.Normal && it.routes.isNotEmpty() } ?: return null
    return RouteListWarning(result.requestedTime, result.routes[0].trains[0].departureTime, result.resultType)
}

/** Merges fresh live data (delays, platforms, cancellations) into matching routes, keeping list-relative flags. */
fun patchRoutes(routes: List<RouteItem>, fresh: List<RouteItem>): List<RouteItem> {
    val byId = fresh.associateBy { it.id }
    return routes.map { route ->
        byId[route.id]?.let { route.copy(delay = it.delay, isCancelled = it.isCancelled, trains = it.trains) } ?: route
    }
}

/** The route leaving at `departure` on these trains, used to refresh route details; train numbers repeat daily. */
fun findSelectedRoute(routes: List<RouteItem>, departure: LocalDateTime, trainNumbers: List<Int>): RouteItem? =
    routes.firstOrNull { it.departureTime == departure && it.trainNumbers == trainNumbers }

/**
 * Merges a refresh into the route on screen: live data from `fresh`, the list's flags kept, and the
 * "better to wait" recommendation re-checked against the refreshed day so a cancelled or slower target drops out.
 */
fun refreshRoute(current: RouteItem?, fresh: RouteItem?, day: List<RouteItem>): RouteItem? {
    if (fresh == null) return current
    val merged = if (current != null) current.copy(delay = fresh.delay, isCancelled = fresh.isCancelled, trains = fresh.trains) else fresh
    return if (merged.overtakenBy != null || fresh.overtakenBy != null) merged.copy(overtakenBy = findOvertakingRoute(merged, day)) else merged
}

fun isRouteInThePast(arrivalTime: LocalDateTime, delay: Int, now: LocalDateTime): Boolean =
    now.isAfter(arrivalTime.plusMinutes(delay.toLong()))
