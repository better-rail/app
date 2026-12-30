package com.betterrail.data.routes

import com.betterrail.data.time.IsraelTime
import java.time.LocalDate
import java.time.LocalDateTime
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

// ---------------------------------------------------------------------------
// Duration flags (route-duration-flags.ts)
// ---------------------------------------------------------------------------

private const val MINUTE_MS = 60_000L

/**
 * Flags are relative to the routes compared against, so compute them over every route on display.
 * The comparisons' inputs are computed once per route (one zone conversion each instead of one per pair); the
 * comparisons themselves are the same as [findOvertakingRoute], `isMuchLonger` and `isMuchShorter` of the RN app.
 */
fun withDurationFlags(routes: List<RouteItem>): List<RouteItem> {
    val n = routes.size
    if (n == 0) return emptyList()
    // Israel instants of each route's first train departure, as seconds + nanos
    val firstSecond = LongArray(n)
    val firstNano = IntArray(n)
    // Duration.toMillis of the route's elapsed Israel time
    val durationMs = LongArray(n)
    val exchange = BooleanArray(n)
    // Wall-clock departure/arrival for the overtaking check, compared as LocalDateTime (as findOvertakingRoute does)
    val departure = arrayOfNulls<LocalDateTime>(n)
    val arrival = arrayOfNulls<LocalDateTime>(n)
    val trainCount = IntArray(n)
    val cancelled = BooleanArray(n)
    for (i in 0 until n) {
        val route = routes[i]
        val first = route.trains[0].departureTime.atZone(IsraelTime.zone).toInstant()
        firstSecond[i] = first.epochSecond
        firstNano[i] = first.nano
        durationMs[i] = route.durationMillis
        exchange[i] = route.isExchange
        departure[i] = route.departureTime
        arrival[i] = route.arrivalTime
        trainCount[i] = route.trains.size
        cancelled[i] = route.isCancelled
    }
    return List(n) { i ->
        var longer = false
        var shorter = false
        for (j in 0 until n) {
            if (longer && shorter) break
            // isOneHourDifference: |Duration.between(a, b).toMillis()| <= 59 min (toMillis truncates toward zero)
            val seconds = firstSecond[j] - firstSecond[i]
            // Over an hour apart either way (also keeps the nanosecond product below from overflowing)
            if (seconds > 3_600 || seconds < -3_600) continue
            val nanos = seconds * NANOS_PER_SECOND + (firstNano[j] - firstNano[i])
            if (abs(nanos) / NANOS_PER_MILLI > 59 * MINUTE_MS) continue
            // A change against a direct train only needs 15 minutes to count, so riders pick the comfortable journey
            if (!longer) longer = durationMs[i] - durationMs[j] >= (if (exchange[i] && !exchange[j]) 15 else 30) * MINUTE_MS
            if (!shorter) shorter = durationMs[j] - durationMs[i] >= (if (!exchange[i] && exchange[j]) 15 else 30) * MINUTE_MS
        }
        // findOvertakingRoute over the cached fields: same conditions, same order, so the same tie winner
        var best = -1
        val di = departure[i]!!
        val ai = arrival[i]!!
        for (j in 0 until n) {
            val dj = departure[j]!!
            val aj = arrival[j]!!
            val overtakes = j != i &&
                routes[j] !== routes[i] &&
                !cancelled[j] &&
                trainCount[j] <= trainCount[i] &&
                dj >= di &&
                aj <= ai &&
                (dj > di || aj < ai)
            if (overtakes && (best < 0 || aj < arrival[best]!! || (aj == arrival[best] && dj < departure[best]!!))) {
                best = j
            }
        }
        val other = if (best >= 0) routes[best] else null
        routes[i].copy(
            isMuchLonger = longer,
            isMuchShorter = shorter,
            overtakenBy = other?.let { OvertakingRoute(it.departureTime, it.arrivalTime, it.trainNumbers) },
        )
    }
}

private const val NANOS_PER_SECOND = 1_000_000_000L
private const val NANOS_PER_MILLI = 1_000_000L

/**
 * Drops a route when another leaves at the same time and gets there sooner with no more changes (or as soon with
 * fewer). The timetable can offer one departure with a choice of where to change, e.g. Be'er Sheva's 12:12 changing at
 * Rishon LeTsiyon - Moshe Dayan for 13:48 or at Ashdod for 14:03; the slower choice is never worth listing, and the
 * change-station picker still reaches it. A cancelled route never hides another. Only what's displayed is thinned: the
 * day's timetable keeps every route, so a ride, the server's auto-start or a live patch still finds its own.
 */
fun withoutSlowerAlternatives(routes: List<RouteItem>): List<RouteItem> {
    val byDeparture = routes.groupBy { it.departureTime }
    return routes.filter { route ->
        byDeparture.getValue(route.departureTime).none { other ->
            other !== route &&
                !other.isCancelled &&
                other.trains.size <= route.trains.size &&
                other.arrivalTime <= route.arrivalTime &&
                (other.arrivalTime < route.arrivalTime || other.trains.size < route.trains.size)
        }
    }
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

// ---------------------------------------------------------------------------
// Search (search-routes.ts)
// ---------------------------------------------------------------------------

/** An empty timetable is an expected outcome; request failures must remain errors. */
class RoutesNotFoundException : Exception("Not found")

// Until this hour, a train that left the evening before can still be on its way
private const val PREVIOUS_EVENING_UNTIL_HOUR = 4

/** The previous day's trains still on their way at [requestedTime]. Never fails the search: they are only a bonus. */
private suspend fun previousEveningRoutes(getRoutes: suspend (LocalDateTime) -> List<RouteItem>, requestedTime: LocalDateTime): List<RouteItem> {
    if (requestedTime.hour >= PREVIOUS_EVENING_UNTIL_HOUR) return emptyList()
    val dayStart = requestedTime.toLocalDate().atStartOfDay()
    val routes = try {
        // The timetable API lists the whole day for any hour, and noon is the one it has most likely cached
        getRoutes(dayStart.minusDays(1).withHour(12))
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        return emptyList()
    }
    return routes.filter { it.departureTime < dayStart && expectedArrival(it) > requestedTime }
}

/** Looks up to three days ahead when the requested day has no trains. */
suspend fun searchRoutes(
    getRoutes: suspend (LocalDateTime) -> List<RouteItem>,
    requestedTime: LocalDateTime,
): RouteSearchResult = coroutineScope {
    // The API lists trains by departure day, so a search just after midnight would lose the one the rider is on
    val previousEvening = async { previousEveningRoutes(getRoutes, requestedTime) }
    try {
        searchDays(getRoutes, requestedTime) { previousEvening.await() }
    } finally {
        previousEvening.cancel()
    }
}

private suspend fun searchDays(
    getRoutes: suspend (LocalDateTime) -> List<RouteItem>,
    requestedTime: LocalDateTime,
    previousEvening: suspend () -> List<RouteItem>,
): RouteSearchResult {
    for (dayOffset in 0 until 4) {
        val resolvedTime = requestedTime.plusDays(dayOffset.toLong())
        val routes = getRoutes(resolvedTime)
        // The open station's trains only fill gaps between the asked ones; alone, they aren't this day's answer
        if (routes.none { it.alternative == null }) continue
        val resultType = when {
            dayOffset > 0 -> ResultType.DifferentDate
            else -> {
                val closest = routes.minByOrNull { abs(IsraelTime.between(requestedTime, it.departureTime).toMillis()) }
                // Another station's train at the asked time is a train at that time: its card says where it leaves from
                if (closest != null && abs(IsraelTime.between(requestedTime, closest.departureTime).toMinutes()) >= 90) {
                    ResultType.DifferentHour
                } else {
                    ResultType.Normal
                }
            }
        }
        val stillRunning = if (dayOffset == 0) previousEvening() else emptyList()
        return RouteSearchResult(stillRunning + routes, requestedTime, resolvedTime, resultType)
    }
    throw RoutesNotFoundException()
}

// ---------------------------------------------------------------------------
// Route list data (route-list-query.ts, settings.ts)
// ---------------------------------------------------------------------------

sealed interface RouteListItem {
    data class DateHeader(val date: LocalDate) : RouteListItem
    data class Route(val route: RouteItem) : RouteListItem

    /** Opens a run of another station's trains (see [groupAlternativeRoutes]) */
    data class AlternativeHeader(val stations: AlternativeStations) : RouteListItem
}

/** The open station's trains go in among the asked ones by departure, each run of them in one piece ([inListOrder]). */
fun mergeAlternativeRoutes(routes: List<RouteItem>, alternative: List<RouteItem>): List<RouteItem> =
    if (alternative.isEmpty()) routes else inListOrder(routes + alternative)

/**
 * Routes by departure, with each run of another station's trains in one piece. A route between the asked stations can
 * ride one of those trains and wait long for its connection: the 04:01 from Hadera West is at Savidor at 04:32, and the
 * route to HaShalom on it leaves Savidor at 05:10. By departure alone it would cut the run in two before its last train,
 * so it follows the run instead. Any other asked route ends a run: the asked station has a train of its own then. A day
 * ends a run too, as its date header does in the list.
 */
fun inListOrder(routes: List<RouteItem>): List<RouteItem> {
    val (alternative, asked) = routes.partition { it.alternative != null }
    if (alternative.isEmpty()) return routes.sortedBy { it.departureTime }
    // The open station's train goes first on a tie, so a route that rides it comes after
    val sorted = (alternative + asked).sortedBy { it.departureTime }
    val result = ArrayList<RouteItem>(sorted.size)
    var index = 0
    while (index < sorted.size) {
        val stations = sorted[index].alternative
        if (stations == null) {
            result += sorted[index++]
            continue
        }
        val day = sorted[index].trains[0].departureTime.toLocalDate()
        val sameDay = sorted.subList(index, sorted.size).takeWhile { it.trains[0].departureTime.toLocalDate() == day }
        val runTrains = sameDay.filter { it.alternative == stations }.flatMapTo(HashSet()) { it.trainNumbers }
        val riders = ArrayList<RouteItem>()
        for (route in sameDay) {
            if (route.alternative == stations) result += route
            else if (route.alternative == null && route.trainNumbers.any { it in runTrains }) riders += route
            else break
            index++
        }
        result += riders
    }
    return result
}

fun upsertRouteResult(results: List<RouteSearchResult>, result: RouteSearchResult): List<RouteSearchResult> =
    (results.filter { it.requestedTime != result.requestedTime } + result).sortedBy { it.requestedTime }

fun organizeRouteResults(results: List<RouteSearchResult>): List<RouteListItem> {
    // Adjacent service days can both include the same after-midnight departure
    val byId = LinkedHashMap<String, RouteItem>()
    results.flatMap { it.routes }.forEach { byId[it.id] = it }
    // Each day's flags only saw that day's routes; after-midnight trains need the evening before too. Another
    // station's trains are neither flagged nor compared with the asked ones.
    val (alternative, asked) = byId.values.partition { it.alternative != null }
    val routes = inListOrder(withDurationFlags(withoutSlowerAlternatives(asked)) + alternative)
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

/**
 * [organizeRouteResults] memoised by the identity of the results: a list's first frame, each of its collectors and its
 * fetch-status changes reuse one computation, and a fetch can compute it ahead of the list. Results are immutable, so
 * the same objects always organize the same way; a refetch or a live patch brings new objects and a new computation.
 * Concurrent requests for the same results share one computation.
 */
class OrganizedLists(
    private val capacity: Int,
    private val organize: (List<RouteSearchResult>) -> List<RouteListItem> = ::organizeRouteResults,
) {
    class Entry internal constructor(val key: List<RouteSearchResult>, compute: () -> List<RouteListItem>) {
        private val lazyItems = lazy(compute)
        val items: List<RouteListItem> get() = lazyItems.value
        val isComputed: Boolean get() = lazyItems.isInitialized()
    }

    // Least recently used first
    private val entries = ArrayDeque<Entry>()

    // Called holding the lock; a hit becomes the most recently used
    private fun find(results: List<RouteSearchResult>): Entry? {
        val index = entries.indexOfFirst { e -> e.key.size == results.size && e.key.indices.all { e.key[it] === results[it] } }
        if (index < 0) return null
        return entries.removeAt(index).also { entries.addLast(it) }
    }

    /** The rows if already organized; never computes (for the main thread). */
    fun peek(results: List<RouteSearchResult>): List<RouteListItem>? = synchronized(entries) { find(results)?.takeIf { it.isComputed }?.items }

    /** The entry for these results, added (not yet computed) if missing. */
    fun entryFor(results: List<RouteSearchResult>): Entry = synchronized(entries) {
        find(results) ?: Entry(results.toList()) { organize(results) }.also {
            entries.addLast(it)
            while (entries.size > capacity) entries.removeFirst()
        }
    }

    operator fun get(results: List<RouteSearchResult>): List<RouteListItem> = entryFor(results).items

    /** Forgets the rows of results nothing shows any more */
    fun remove(results: List<RouteSearchResult>) = synchronized(entries) {
        find(results)?.let { entries.remove(it) }
        Unit
    }

    fun clear() = synchronized(entries) { entries.clear() }

    val size: Int get() = synchronized(entries) { entries.size }
}

/**
 * Drops routes the filters hide and date headers left empty. Slow trains include ones a later train beats. Runs before
 * [groupAlternativeRoutes]: a hidden train between two runs of another station's trains joins them into one.
 */
fun filterRouteData(data: List<RouteListItem>, hideSlowTrains: Boolean, maxChanges: Int?): List<RouteListItem> {
    if (!hideSlowTrains && maxChanges == null) return data
    val result = ArrayList<RouteListItem>()
    var pendingHeader: RouteListItem.DateHeader? = null
    for (item in data) {
        when (item) {
            is RouteListItem.DateHeader -> pendingHeader = item
            // Grouping after filtering puts them back where they belong
            is RouteListItem.AlternativeHeader -> Unit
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

/**
 * Starts each run of consecutive trains from the same alternative stations with an [RouteListItem.AlternativeHeader],
 * so the list draws the run in one container that names the station. A date header ends a run.
 */
fun groupAlternativeRoutes(data: List<RouteListItem>): List<RouteListItem> {
    if (data.none { it is RouteListItem.Route && it.route.alternative != null }) return data
    val result = ArrayList<RouteListItem>(data.size + 4)
    var previous: AlternativeStations? = null
    for (item in data) {
        if (item is RouteListItem.AlternativeHeader) continue
        val stations = (item as? RouteListItem.Route)?.route?.alternative
        if (stations != null && stations != previous) result += RouteListItem.AlternativeHeader(stations)
        result += item
        previous = stations
    }
    return result
}

/** The row at `index` is the last of its run of another station's trains, where the container closes. */
fun endsAlternativeGroup(data: List<RouteListItem>, index: Int): Boolean {
    val stations = (data.getOrNull(index) as? RouteListItem.Route)?.route?.alternative ?: return false
    return (data.getOrNull(index + 1) as? RouteListItem.Route)?.route?.alternative != stations
}

/** Which of the picked stations the alternative ones replace, for the run's title and subtitle. */
enum class ReplacedStations { Origin, Destination, Both }

fun replacedStations(originId: String, destinationId: String, alternative: AlternativeStations): ReplacedStations {
    val origin = alternative.originId != originId
    val destination = alternative.destinationId != destinationId
    return when {
        origin && destination -> ReplacedStations.Both
        origin -> ReplacedStations.Origin
        else -> ReplacedStations.Destination
    }
}

// " - " or " – " between a station's city and its name within the city
private val STATION_NAME_SEPARATOR = Regex(" [-–] ")
private val WHITESPACE = Regex("\\s+")

/**
 * How an open station's train card names it beside the picked (closed) station it stands in for, both in the display
 * language: just the part after the city when both names start with the same city ("סבידור מרכז" for HaShalom), since
 * the rider already knows the city; the full name otherwise. A single word after the city ("חדרה - מערב") reads too
 * bare alone, so it keeps the full name too. Same rule on every platform.
 */
fun alternativeLabelName(openName: String, pickedName: String): String {
    val open = STATION_NAME_SEPARATOR.find(openName) ?: return openName
    val picked = STATION_NAME_SEPARATOR.find(pickedName) ?: return openName
    val sameCity = openName.substring(0, open.range.first).trim() == pickedName.substring(0, picked.range.first).trim()
    val place = openName.substring(open.range.last + 1).trim()
    return if (sameCity && place.split(WHITESPACE).count { it.isNotEmpty() } >= 2) place else openName
}

/** The station names an open station's train shows above its times: only on the sides it replaces, else null. */
data class AlternativeLabels(val departure: String?, val arrival: String?)

/** [name] gives a station's name in the display language, or null for an unknown station (which gets no label). */
fun alternativeLabels(originId: String, destinationId: String, alternative: AlternativeStations, name: (String) -> String?): AlternativeLabels {
    fun label(openId: String, pickedId: String): String? {
        val open = name(openId) ?: return null
        return name(pickedId)?.let { alternativeLabelName(open, it) } ?: open
    }
    val replaced = replacedStations(originId, destinationId, alternative)
    return AlternativeLabels(
        departure = if (replaced != ReplacedStations.Destination) label(alternative.originId, originId) else null,
        arrival = if (replaced != ReplacedStations.Origin) label(alternative.destinationId, destinationId) else null,
    )
}

/**
 * Where to scroll to show the route at `index`: the header of the run of another station's trains it opens, and the
 * date header of a day it's the first of, stay in view above it.
 */
fun scrollAnchor(data: List<RouteListItem>, index: Int): Int {
    var anchor = index
    if (anchor > 0 && data[anchor - 1] is RouteListItem.AlternativeHeader) anchor--
    // The first train of a later day must never hide the date that tells it apart from today
    if (anchor > 0 && data[anchor - 1] is RouteListItem.DateHeader) anchor--
    return anchor
}

/**
 * More than one of the route badge, the delay and the changes: the card's row has no room for its dashed lines.
 * [delay] is the one the card shows.
 */
fun isCrowded(route: RouteItem, hideSlowTrains: Boolean, delay: Int = route.delay): Boolean {
    if (route.isCancelled) return false
    val badge = route.overtakenBy != null || (route.isMuchShorter && !route.isMuchLonger && !hideSlowTrains)
    return listOf(badge, delay > 0, route.trains.size > 1).count { it } > 1
}

/** The list's cards draw their dashed lines only when all of them can, so a card without them doesn't stand out. */
fun showsDashedLines(data: List<RouteListItem>, hideSlowTrains: Boolean, delayOf: (RouteItem) -> Int = { it.delay }): Boolean =
    data.none { it is RouteListItem.Route && isCrowded(it.route, hideSlowTrains, delayOf(it.route)) }

/** The row to open the list on: the train closest to the requested time, with the headers above it ([scrollAnchor]). */
fun initialScrollIndex(data: List<RouteListItem>, time: LocalDateTime, dateType: DateType): Int? {
    val routes = data.filterIsInstance<RouteListItem.Route>()
    if (routes.isEmpty()) return null
    // Opens on the trains still running from the evening before: they are why the rider searches after midnight
    val opensOnEarlierDay = dateType == DateType.Departure && time.hour < PREVIOUS_EVENING_UNTIL_HOUR &&
        (data.first() as? RouteListItem.DateHeader)?.date?.isBefore(time.toLocalDate()) == true
    if (opensOnEarlierDay) return 0
    val closest = routes.minByOrNull { item ->
        val t = if (dateType == DateType.Departure) item.route.trains.first().departureTime else item.route.trains.last().arrivalTime
        abs(IsraelTime.between(time, t).toMillis())
    } ?: return null
    return scrollAnchor(data, data.indexOf(closest))
}

data class RouteListWarning(val requestedTime: LocalDateTime, val routesDate: LocalDateTime, val type: ResultType)

fun routeListWarning(results: List<RouteSearchResult>): RouteListWarning? {
    val result = results.firstOrNull { it.resultType != ResultType.Normal && it.routes.isNotEmpty() } ?: return null
    return RouteListWarning(result.requestedTime, result.routes[0].trains[0].departureTime, result.resultType)
}

/** Any day on screen came from the Ministry of Transport's timetable instead of Israel Railways. */
fun showsFallbackRoutes(results: List<RouteSearchResult>): Boolean = results.any { day -> day.routes.any { it.isFallback } }

/**
 * Merges fresh live data (delays, platforms, cancellations) into matching routes, keeping list-relative flags. Routes
 * whose live data is unchanged stay the same objects, and with nothing changed the same list comes back.
 */
fun patchRoutes(routes: List<RouteItem>, fresh: List<RouteItem>): List<RouteItem> {
    val byId = fresh.associateBy { it.id }
    var changed = false
    val patched = routes.map { route ->
        val live = byId[route.id] ?: return@map route
        if (live.delay == route.delay && live.isCancelled == route.isCancelled && live.trains == route.trains && live.isFallback == route.isFallback) return@map route
        changed = true
        route.copy(delay = live.delay, isCancelled = live.isCancelled, trains = live.trains, isFallback = live.isFallback)
    }
    return if (changed) patched else routes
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

/** The route's last train has reached the rider's stop, by its live forecast there. */
fun isRouteInThePast(route: RouteItem, now: LocalDateTime): Boolean = now.isAfter(expectedArrival(route))
