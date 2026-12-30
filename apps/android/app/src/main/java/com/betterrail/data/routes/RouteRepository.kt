package com.betterrail.data.routes

import com.betterrail.PerfTrace
import com.betterrail.data.cache.Dated
import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import kotlinx.coroutines.flow.Flow
import java.io.IOException
import java.io.InterruptedIOException
import java.time.LocalDateTime
import javax.inject.Inject
import javax.inject.Singleton

/** RN `routeListDayQueryKey`: ["route-search", originId, destinationId, time] — the full search with its day fallback. */
data class RouteSearchKey(val originId: String, val destinationId: String, val time: LocalDateTime) : QueryKey {
    override val queryName get() = "routeSearch"
}

/** Route details' refresh: the service day of the route's first train, optionally through a change station. */
data class RouteDayKey(val originId: String, val destinationId: String, val time: LocalDateTime, val viaStationId: String?) : QueryKey {
    override val queryName get() = "routeDay"
}

/** RN `changeStationReplacement`: the route re-planned through `viaStationId`. */
data class ChangeStationKey(val originId: String, val destinationId: String, val departure: LocalDateTime, val viaStationId: String) : QueryKey {
    override val queryName get() = "changeStation"
}

data class RouteIdentity(
    val originId: String,
    val destinationId: String,
    val departure: LocalDateTime,
    val trainNumbers: List<Int>,
    val viaStationId: String?,
)

/** The timetable queries, each defined once here with the RN react-query options it mirrors. */
@Singleton
class RouteRepository @Inject constructor(private val api: RouteApi, private val client: QueryClient) {

    // Individual routes the screens have shown, so route details opens with its route (RN `initialData`)
    private val routes = object : LinkedHashMap<RouteIdentity, RouteItem>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<RouteIdentity, RouteItem>) = size > 1_000
    }

    @Synchronized
    fun remember(items: List<RouteItem>) {
        items.forEach { routes[identity(it)] = it }
    }

    /** "Delete all data": the routes screens showed go with the searches. */
    @Synchronized
    fun forget() {
        generation++
        routes.clear()
        organizedLists.clear()
        days.clear()
        client.clear()
    }

    // A search that started before a reset doesn't put its routes back
    @Volatile private var generation = 0

    @Synchronized
    fun cached(originId: String, destinationId: String, departure: LocalDateTime, trainNumbers: List<Int>, viaStationId: String?): RouteItem? =
        routes[RouteIdentity(originId, destinationId, departure, trainNumbers, viaStationId)]

    // The timetables fetched in the last minute: every query below reads its day here instead of downloading it again
    private val days = DayTimetables(client.scope, client.clock, client.log) { api.getDay(it.originId, it.destinationId, it.time, it.viaStationId) }

    /**
     * `started`: the reset generation when the search began; nothing it brings back is kept after a later reset.
     * `reads` notes how old the timetable it read is ([DayTimetables.Reads]).
     */
    private suspend fun getRoutes(
        originId: String,
        destinationId: String,
        time: LocalDateTime,
        viaStationId: String?,
        reads: DayTimetables.Reads,
        started: Int = generation,
        withAlternative: Boolean = false,
    ): List<RouteItem> {
        // A search that began before a reset keeps nothing here either, also for the days it asks for after it
        val routes = days.get(DayRequest(originId, destinationId, time, viaStationId), reads) { generation == started }.routes(withAlternative)
        return (if (viaStationId == null) routes else routes.map { it.copy(viaStationId = viaStationId) })
            .also { synchronized(this) { if (generation == started) remember(it) } }
    }

    /** A result with the time its timetables were fetched, which can be before this fetch (a day reused). */
    private fun <T> dated(value: T, reads: DayTimetables.Reads) = Dated(value, reads.fetchedAt ?: client.clock())

    private fun searchFetcher(key: RouteSearchKey): suspend () -> Dated<RouteSearchResult> = {
        // Taken before any request: a reset while this search runs leaves its answer out of every cache here
        val started = generation
        val reads = DayTimetables.Reads()
        // Only the list shows the open stations' trains for the picked stations' empty hours
        val result = searchRoutes({ getRoutes(key.originId, key.destinationId, it, null, reads, started, withAlternative = true) }, key.time)
            .also { prepareList(listOf(it), started) }
        dated(result, reads)
    }

    private val organizedLists = OrganizedLists(MAX_ORGANIZED) { PerfTrace.section("BR:organize") { organizeRouteResults(it) } }

    /** The list rows for these results, organized once per set of results (see [OrganizedLists]). Off the main thread. */
    fun organized(results: List<RouteSearchResult>): List<RouteListItem> = organizedLists[results]

    /** How many organized lists are kept (tests) */
    internal fun preparedListCount() = organizedLists.size

    /** The list rows for these results if they're already organized; never organizes (a first frame's lookup). */
    fun organizedIfReady(results: List<RouteSearchResult>): List<RouteListItem>? = organizedLists.peek(results)

    /**
     * A landed or patched search, organized ahead of the list that will show it (off the main thread). Only the list's
     * rows are prepared: route details' cache keeps what the list remembers, with the flags of the pages it shows.
     */
    private fun prepareList(results: List<RouteSearchResult>, started: Int) {
        val entry = synchronized(this) {
            if (generation != started) return
            organizedLists.entryFor(results)
        }
        entry.items
    }

    /**
     * The route list's search. The newest day polls while observed (RN `refetchInterval: 60_000`) and is fresh for one
     * interval, so a list observed again (back from route details) only refetches data older than that; earlier days
     * keep what they loaded, as RN keeps them in the list's state.
     */
    fun search(originId: String, destinationId: String, time: LocalDateTime, newest: Boolean): Flow<QueryState<RouteSearchResult>> {
        val key = RouteSearchKey(originId, destinationId, time)
        val options = if (newest) SEARCH_OPTIONS.copy(staleTime = REFRESH_MS, refetchInterval = REFRESH_MS) else SEARCH_OPTIONS.copy(staleTime = Long.MAX_VALUE)
        return client.observeDated(key, options, searchFetcher(key))
    }

    /** The cached search, if any, for drawing a list's first frame without waiting for a collector. */
    fun peekSearch(originId: String, destinationId: String, time: LocalDateTime): RouteSearchResult? =
        client.getData(RouteSearchKey(originId, destinationId, time))

    /** Refetches this pair's searches on screen (or just the one at `time`), e.g. after an error. */
    fun retrySearch(originId: String, destinationId: String, time: LocalDateTime? = null) =
        client.invalidate { it is RouteSearchKey && it.originId == originId && it.destinationId == destinationId && (time == null || it.time == time) }

    /** The planner's prefetch of the same search: no retry, silent on failure (RN planner-screen.tsx). False if it failed. */
    suspend fun prefetchSearch(originId: String, destinationId: String, time: LocalDateTime): Boolean {
        val key = RouteSearchKey(originId, destinationId, time)
        return runCatching { client.fetchDated(key, PREFETCH_OPTIONS, searchFetcher(key)) }
            .onFailure { if (it is kotlinx.coroutines.CancellationException) throw it }
            .isSuccess
    }

    /**
     * The planner's search under a "now" that has since moved on. Find never asks for that time again, so the search
     * (and its organized rows) goes now instead of in two hours: an idle planner would keep one for every two minutes
     * it stood open. A list still showing it keeps it.
     */
    fun abandonSearch(originId: String, destinationId: String, time: LocalDateTime) {
        val key = RouteSearchKey(originId, destinationId, time)
        val result = client.getData<RouteSearchResult>(key)
        if (client.abandon(key) && result != null) organizedLists.remove(listOf(result))
    }

    /** How many timetables are kept (tests) */
    internal fun keptDayCount() = days.size

    /** Route details' live data, refreshed every minute; the fresh day is merged back into cached searches. */
    fun day(originId: String, destinationId: String, time: LocalDateTime, viaStationId: String?): Flow<QueryState<List<RouteItem>>> =
        client.observeDated(RouteDayKey(originId, destinationId, time, viaStationId), DAY_OPTIONS) {
            val started = generation
            val reads = DayTimetables.Reads()
            getRoutes(originId, destinationId, time, viaStationId, reads, started).also { fresh ->
                // A change-station search isn't what the list shows (RN publishFreshRoutes)
                if (viaStationId == null && fresh.isNotEmpty()) {
                    // Only searches whose live data changed get a new result (and are organized again)
                    val patched = client.updateData<RouteSearchResult>({ it is RouteSearchKey && it.originId == originId && it.destinationId == destinationId }) {
                        val routes = patchRoutes(it.routes, fresh)
                        if (routes === it.routes) it else it.copy(routes = routes)
                    }
                    patched.forEach { prepareList(listOf(it), started) }
                }
            }.let { dated(it, reads) }
        }

    suspend fun routeVia(originId: String, destinationId: String, departure: LocalDateTime, viaStationId: String): RouteItem? {
        val key = ChangeStationKey(originId, destinationId, departure, viaStationId)
        return client.fetchDated(key, CHANGE_STATION_OPTIONS) { replacement(key) }
            // A timetable can change, so an empty replacement doesn't stick
            .also { if (it == null) client.remove(key) }
    }

    /** Warms the change-station picker, as `prefetchChangeStations`. */
    fun prefetchVia(originId: String, destinationId: String, departure: LocalDateTime, stationIds: List<String>) {
        stationIds.take(MAX_VIA_PREFETCH).forEach { id ->
            val key = ChangeStationKey(originId, destinationId, departure, id)
            client.prefetch(key, CHANGE_STATION_OPTIONS) { replacement(key).also { if (it.value == null) client.remove(key) } }
        }
    }

    private suspend fun replacement(key: ChangeStationKey): Dated<RouteItem?> {
        val reads = DayTimetables.Reads()
        val options = getRoutes(key.originId, key.destinationId, key.departure, key.viaStationId, reads)
        val replacement = options.firstOrNull { it.departureTime == key.departure } ?: options.firstOrNull { it.departureTime > key.departure }
        // Asked again, an empty replacement asks the server again: its timetable isn't read from here
        if (replacement == null) days.drop(DayRequest(key.originId, key.destinationId, key.departure, key.viaStationId))
        return dated(replacement, reads)
    }

    companion object {
        private const val REFRESH_MS = 60_000L
        // The planner's prefetch sets cacheTime 2 h on the shared key; the list uses react-query defaults with one retry
        private const val SEARCH_CACHE_MS = 2 * 60 * 60 * 1000L
        private val SEARCH_OPTIONS = QueryOptions(cacheTime = SEARCH_CACHE_MS, retry = ::retryOnceOnNetworkError)
        private val PREFETCH_OPTIONS = QueryOptions(cacheTime = SEARCH_CACHE_MS)
        private val DAY_OPTIONS = QueryOptions(refetchInterval = REFRESH_MS)
        // RN replace-change-station.ts: staleTime 60 s
        private val CHANGE_STATION_OPTIONS = QueryOptions(staleTime = 60_000L)
        /** Roughly what fits on screen; each prefetch costs 2–3 rail API calls */
        private const val MAX_VIA_PREFETCH = 4
        /** A few lists' worth (the open list, its pages, the planner's prefetch) */
        private const val MAX_ORGANIZED = 8

        /** RN `retryOnceOnNetworkError`: once more when no response came back; timeouts already waited, so they fail. */
        fun retryOnceOnNetworkError(failures: Int, error: Throwable) =
            failures < 2 && error is IOException && error !is InterruptedIOException

        /** A route is the same journey only between the same stations, leaving at the same time on the same trains. */
        fun identity(route: RouteItem) = RouteIdentity(
            route.trains.first().originStationId.toString(),
            route.trains.last().destinationStationId.toString(),
            route.departureTime,
            route.trainNumbers,
            route.viaStationId,
        )
    }
}
