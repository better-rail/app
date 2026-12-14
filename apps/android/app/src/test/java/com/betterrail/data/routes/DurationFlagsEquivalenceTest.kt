package com.betterrail.data.routes

import com.betterrail.data.time.IsraelTime
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDateTime
import kotlin.math.abs
import kotlin.random.Random

/**
 * [withDurationFlags] precomputes its comparison inputs; these timetables check it against the original all-pairs
 * implementation (kept verbatim below), including DST changes, identical times, cancellations and duplicate objects.
 */
class DurationFlagsEquivalenceTest {

    // --- The implementation before the optimisation, unchanged ---
    private val minuteMs = 60_000L

    private fun isOneHourDifference(a: LocalDateTime, b: LocalDateTime) = abs(IsraelTime.between(a, b).toMillis()) <= 59 * minuteMs

    private fun referenceFlags(routes: List<RouteItem>): List<RouteItem> = routes.map { route ->
        route.copy(
            isMuchLonger = referenceLonger(route, routes),
            isMuchShorter = referenceShorter(route, routes),
            overtakenBy = findOvertakingRoute(route, routes),
        )
    }

    private fun referenceLonger(route: RouteItem, others: List<RouteItem>): Boolean = others.any { other ->
        if (!isOneHourDifference(route.trains[0].departureTime, other.trains[0].departureTime)) return@any false
        val minutes = if (route.isExchange && !other.isExchange) 15 else 30
        route.durationMillis - other.durationMillis >= minutes * minuteMs
    }

    private fun referenceShorter(route: RouteItem, others: List<RouteItem>): Boolean = others.any { other ->
        if (!isOneHourDifference(route.trains[0].departureTime, other.trains[0].departureTime)) return@any false
        val minutes = if (!route.isExchange && other.isExchange) 15 else 30
        other.durationMillis - route.durationMillis >= minutes * minuteMs
    }
    // ---

    private fun train(number: Int, departure: LocalDateTime, arrival: LocalDateTime) = Train(
        trainNumber = number, originStationId = 3700, destinationStationId = 2300, departureTime = departure, arrivalTime = arrival,
        originPlatform = 1, destinationPlatform = 1, stopStations = emptyList(), routeStations = emptyList(), lastStopStationId = null,
        isLastStopChanged = false, isCancelled = false, originCancelled = false, destinationCancelled = false,
        originPlatformChanged = false, destinationPlatformChanged = false, delay = 0, position = null, carType = null,
    )

    private fun randomRoute(random: Random, day: LocalDateTime, number: Int): RouteItem {
        // Coarse departure grid so equal and near-equal times are common; some sub-second times too
        val departure = day.plusMinutes(random.nextLong(0, 26 * 60) / 7 * 7)
            .let { if (random.nextInt(10) == 0) it.plusNanos(random.nextLong(0, 1_000_000_000)) else it }
        val minutes = listOf(20L, 35L, 45L, 50L, 59L, 60L, 61L, 75L, 90L, 120L, 144L)[random.nextInt(11)]
        val arrival = departure.plusMinutes(minutes).let { if (random.nextInt(12) == 0) it.plusSeconds(random.nextLong(-90, 90)) else it }
        val legs = 1 + random.nextInt(3)
        // The first train can leave after the route's own departure time (a walk to the platform)
        val firstLeave = if (random.nextInt(8) == 0) departure.plusMinutes(random.nextLong(0, 70)) else departure
        val trains = (0 until legs).map { leg -> train(number * 10 + leg, if (leg == 0) firstLeave else departure.plusMinutes(10L * leg), arrival) }
        return RouteItem(departure, arrival, trains, delay = 0, isCancelled = random.nextInt(6) == 0)
    }

    @Test
    fun matchesTheAllPairsImplementationOnRandomTimetables() {
        val random = Random(20261205)
        // Ordinary days, the spring-forward and fall-back nights in Israel, and a day crossing midnight
        val days = listOf(
            // Where epoch nanoseconds overflow a Long (2262-04-11 23:47:16): comparisons must still hold
            LocalDateTime.of(2262, 4, 11, 22, 30),
            LocalDateTime.of(2026, 12, 6, 5, 0),
            LocalDateTime.of(2026, 3, 26, 22, 0),
            LocalDateTime.of(2026, 10, 24, 22, 0),
            LocalDateTime.of(2026, 1, 1, 0, 0),
        )
        repeat(600) { round ->
            val day = days[round % days.size]
            val count = random.nextInt(0, if (round % 10 == 0) 240 else 70)
            val routes = MutableList(count) { randomRoute(random, day, it) }
            // The same object twice, and equal but distinct copies
            if (count > 2 && round % 3 == 0) routes += routes[random.nextInt(count)]
            if (count > 2 && round % 4 == 0) routes += routes[random.nextInt(count)].copy()
            routes.shuffle(random)
            assertEquals("round $round", referenceFlags(routes), withDurationFlags(routes))
        }
    }

    @Test
    fun organizedListsAreUnchanged() {
        val random = Random(7)
        repeat(100) { round ->
            val day = LocalDateTime.of(2026, 12, 6, 5, 0)
            val pages = (0 until 1 + round % 3).map { page ->
                val time = day.plusDays(page.toLong())
                val routes = List(random.nextInt(1, 60)) { randomRoute(random, time, page * 100 + it) }
                RouteSearchResult(routes, time, time, ResultType.Normal)
            }
            // organizeRouteResults with the reference flags, built the same way
            val byId = LinkedHashMap<String, RouteItem>()
            pages.flatMap { it.routes }.forEach { byId[it.id] = it }
            val expected = referenceFlags(withoutSlowerAlternatives(byId.values.toList())).sortedBy { it.departureTime }
            val actual = organizeRouteResults(pages).filterIsInstance<RouteListItem.Route>().map { it.route }
            assertEquals(expected, actual)
        }
    }
}

class OrganizedListsTest {
    @Test
    fun peekNeverOrganizesAndConcurrentRequestsShareOneComputation() {
        val calls = java.util.concurrent.atomic.AtomicInteger()
        val lists = OrganizedLists(4) { Thread.sleep(50); calls.incrementAndGet(); organizeRouteResults(it) }
        val page = RouteSearchResult(emptyList(), LocalDateTime.of(2026, 12, 6, 8, 0), LocalDateTime.of(2026, 12, 6, 8, 0), ResultType.Normal)
        org.junit.Assert.assertNull(lists.peek(listOf(page)))
        val threads = List(4) { kotlin.concurrent.thread { lists[listOf(page)] } }
        threads.forEach { it.join() }
        assertEquals(1, calls.get())
        org.junit.Assert.assertNotNull(lists.peek(listOf(page)))
    }

    private val time = LocalDateTime.of(2026, 12, 6, 8, 0)
    private fun result() = RouteSearchResult(emptyList(), time, time, ResultType.Normal)

    @Test
    fun organizesTheSameResultsOnce() {
        var calls = 0
        val lists = OrganizedLists(2) { calls++; organizeRouteResults(it) }
        val page = result()
        val first = lists[listOf(page)]
        // A new list holding the same result (the view model folds its pages into a new list each time)
        org.junit.Assert.assertSame(first, lists[listOf(page)])
        assertEquals(1, calls)
        // An equal but new result (a refetch, a live patch) is organized again
        lists[listOf(page.copy())]
        assertEquals(2, calls)
    }

    @Test
    fun keepsTheMostRecentlyUsedEntries() {
        var calls = 0
        val lists = OrganizedLists(2) { calls++; organizeRouteResults(it) }
        val a = result(); val b = result(); val c = result()
        lists[listOf(a)]; lists[listOf(b)]
        lists[listOf(a)] // a used again: b is now the least recently used
        lists[listOf(c)]
        lists[listOf(a)]
        assertEquals(3, calls)
        lists[listOf(b)]
        assertEquals(4, calls)
    }

    @Test
    fun keepsOnlyTheNewestEntries() {
        var calls = 0
        val lists = OrganizedLists(2) { calls++; organizeRouteResults(it) }
        val a = result(); val b = result(); val c = result()
        lists[listOf(a)]; lists[listOf(b)]; lists[listOf(c)]
        lists[listOf(a)]
        assertEquals(4, calls)
        lists[listOf(c)]
        assertEquals(4, calls)
    }
}

class PatchRoutesTest {
    private val time = LocalDateTime.of(2026, 12, 6, 8, 0)
    private fun train(number: Int, delay: Int) = Train(
        trainNumber = number, originStationId = 3700, destinationStationId = 2300, departureTime = time, arrivalTime = time.plusMinutes(50),
        originPlatform = 1, destinationPlatform = 1, stopStations = emptyList(), routeStations = emptyList(), lastStopStationId = null,
        isLastStopChanged = false, isCancelled = false, originCancelled = false, destinationCancelled = false,
        originPlatformChanged = false, destinationPlatformChanged = false, delay = delay, position = null, carType = null,
    )
    private fun route(number: Int, delay: Int = 0) = RouteItem(time, time.plusMinutes(50), listOf(train(number, delay)), delay, false, isMuchLonger = true)

    @Test
    fun unchangedLiveDataKeepsTheSameList() {
        val routes = listOf(route(1), route(2))
        assertEquals(true, patchRoutes(routes, listOf(route(1), route(2))) === routes)
    }

    @Test
    fun changedLiveDataPatchesOnlyThatRouteAndKeepsListFlags() {
        val routes = listOf(route(1), route(2))
        val patched = patchRoutes(routes, listOf(route(2, delay = 4)))
        assertEquals(true, patched[0] === routes[0])
        assertEquals(4, patched[1].delay)
        assertEquals(true, patched[1].isMuchLonger)
    }
}
