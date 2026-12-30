package com.betterrail.data.routes

import com.betterrail.data.api.ApiAlternativeTravels
import com.betterrail.data.api.ApiTrain
import com.betterrail.data.api.ApiTravel
import com.betterrail.data.api.RailApiService
import com.betterrail.data.api.SearchTrainsRequest
import com.betterrail.data.api.SearchTrainsResponse
import com.betterrail.data.api.SearchTrainsResult
import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryState
import com.betterrail.data.stations.StationsRepository
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime

/**
 * The day's timetable under the searches: which requests read a day already fetched and which still download their
 * own, and that either way the result is the one a search with nothing cached gets.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class RouteRepositoryDayReuseTest {
    private val day = LocalDate.of(2026, 12, 13)
    private fun at(hour: Int, minute: Int = 0) = day.atTime(hour, minute)

    /**
     * Answers as the server does (apps/api `rail-api.ts`, `rail-via.ts`, `alternative-stations.ts`): the whole day for
     * any hour from 04:00 with a train after it, the next day's trains too when asked after the last one, the hour as
     * asked before 04:00, and through a change station an overnight connection from 18:00.
     */
    private class Server : RailApiService {
        val requests = ArrayList<SearchTrainsRequest>()
        var platform = 1
        var gate: CompletableDeferred<Unit>? = null
        /** Dates without a train */
        var closed = emptySet<LocalDate>()
        /** Whether the change station's connection after midnight is found */
        var overnight = true

        /** The rail API's own trains of a day */
        var daytime = listOf(LocalTime.of(6, 15), LocalTime.of(8, 15), LocalTime.of(12, 15), LocalTime.of(17, 15), LocalTime.of(23, 10))
        /**
         * The changes the server adds to the rail API's travels (apps/api `rail-shortcuts.ts`), by departure. It adds
         * them after deciding which trains to list, so they don't count as a train after the asked time.
         */
        var added = emptyList<LocalTime>()
        /** False for a server from before it marked them */
        var marksAdded = true

        private fun travel(departure: LocalDateTime, from: Int, to: Int) = ApiTravel(
            departureTime = "$departure:00",
            arrivalTime = "${departure.plusMinutes(56)}:00",
            trains = listOf(
                ApiTrain(
                    trainNumber = departure.hour * 100 + departure.minute, orignStation = from, destinationStation = to, originPlatform = platform,
                    arrivalTime = "${departure.plusMinutes(56)}:00", departureTime = "$departure:00",
                ),
            ),
        )

        override suspend fun searchTrains(request: SearchTrainsRequest): SearchTrainsResponse {
            requests += request
            gate?.await()
            val date = LocalDate.parse(request.date)
            if (date in closed) return SearchTrainsResponse(SearchTrainsResult(emptyList()))
            val asked = date.atTime(LocalTime.parse(request.hour))
            fun trains(on: LocalDate, times: List<LocalTime> = daytime) = times.map { travel(on.atTime(it), request.fromStation, request.toStation) }
            val today = trains(date)
            val own = when {
                // Joined at the change station: a train that connects after midnight is found only from 18:00
                request.viaStation != null -> today + if (asked.hour >= 18 && overnight) trains(date.plusDays(1), listOf(LocalTime.of(0, 40))) else emptyList()
                // Sent to the rail API as asked, which answers a night hour with its own trains
                asked.hour < 4 -> trains(date, listOf(LocalTime.of(3, 30))) + today
                // After the day's last train the rail API adds the next day's
                today.none { LocalDateTime.parse(it.departureTime) >= asked } -> today + trains(date.plusDays(1), listOf(LocalTime.of(0, 30)) + daytime)
                else -> today
            }
            val changes = if (request.viaStation != null) emptyList() else added.map {
                travel(date.atTime(it), request.fromStation, request.toStation).copy(isAdded = if (marksAdded) true else null)
            }
            val travels = (own + changes).sortedBy { it.departureTime }
            // The night line's trains from the open station, which only the route list shows
            val alternative = ApiAlternativeTravels(3700, request.toStation, listOf(travel(date.atTime(2, 5), 3700, request.toStation)))
            return SearchTrainsResponse(SearchTrainsResult(travels, alternative.takeIf { request.viaStation == null && request.fromStation == 4600 }))
        }

        fun asked() = requests.map { "${it.date} ${it.hour}${it.viaStation?.let { via -> " via $via" } ?: ""}" }
    }

    // The route mapper only asks the station list about a train's live last stop, which these trains don't have
    private fun stations(): StationsRepository {
        val unsafe = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe").apply { isAccessible = true }.get(null)
        return unsafe.javaClass.getMethod("allocateInstance", Class::class.java).invoke(unsafe, StationsRepository::class.java) as StationsRepository
    }

    private fun TestScope.repository(service: RailApiService) =
        RouteRepository(RouteApi(service, stations()), QueryClient(CoroutineScope(backgroundScope.coroutineContext + SupervisorJob()), clock = { testScheduler.currentTime }))

    private suspend fun RouteRepository.searched(time: LocalDateTime, origin: String = "3700"): RouteSearchResult {
        assertTrue(prefetchSearch(origin, "2300", time))
        return peekSearch(origin, "2300", time)!!
    }

    private suspend fun RouteRepository.trip(departure: LocalDateTime, via: String? = null): List<RouteItem> =
        day("3700", "2300", departure, via).first { it.data != null }.data!!

    /** What a search with nothing cached gets */
    private suspend fun TestScope.uncached(time: LocalDateTime, origin: String = "3700") = repository(Server()).searched(time, origin)

    @Test
    fun anotherTimeOnADayAlreadySearchedReadsThatDay() = runTest {
        val server = Server()
        val routes = repository(server)

        val morning = routes.searched(at(8))
        val afternoon = routes.searched(at(15))
        assertEquals(listOf("2026-12-13 08:00"), server.asked())
        assertEquals(uncached(at(15)), afternoon)
        // Each result is its own time's: what it was asked for, and how far its nearest train is from it
        assertEquals(at(15), afternoon.requestedTime)
        assertEquals(ResultType.DifferentHour, afternoon.resultType)
        assertEquals(ResultType.Normal, morning.resultType)
    }

    @Test
    fun aSearchBeforeFourDownloadsItsOwnHour() = runTest {
        val server = Server()
        val routes = repository(server)

        routes.searched(at(4))
        val night = routes.searched(at(3, 59))
        // Its own hour, and the evening before for the trains still on their way
        assertEquals(listOf("2026-12-13 04:00", "2026-12-13 03:59", "2026-12-12 12:00"), server.asked())
        assertEquals(uncached(at(3, 59)), night)
        assertTrue(night.routes.any { it.departureTime == at(3, 30) })

        // Nor is one night hour another's
        routes.searched(at(3, 58))
        assertEquals("2026-12-13 03:58", server.asked()[3])
        // The evening before is a whole day asked at noon, already here
        assertEquals(4, server.requests.size)
        // And the night's answer isn't the day's
        assertEquals(uncached(at(9)), routes.searched(at(9)))
        assertEquals(4, server.requests.size)
    }

    @Test
    fun aChangeStationSearchIsItsOwnHours() = runTest {
        val server = Server()
        val routes = repository(server)

        val before = routes.trip(at(17, 59), via = "4600")
        val from = routes.trip(at(18), via = "4600")
        assertEquals(listOf("2026-12-13 17:59 via 4600", "2026-12-13 18:00 via 4600"), server.asked())
        // From 18:00 the server also finds the connection after midnight
        assertFalse(before.any { it.departureTime == day.plusDays(1).atTime(0, 40) })
        assertTrue(from.any { it.departureTime == day.plusDays(1).atTime(0, 40) })
        assertEquals(repository(Server()).trip(at(18), via = "4600"), from)
        assertTrue(from.all { it.viaStationId == "4600" })

        // The same request within the minute is shared: the picker's replacement, then the trip it opens
        assertEquals(at(23, 10), routes.routeVia("3700", "2300", at(18), "4600")?.departureTime)
        assertEquals(2, server.requests.size)
        // A search through a change station is never the pair's own day
        routes.searched(at(18))
        assertEquals("2026-12-13 18:00", server.asked()[2])
    }

    @Test
    fun aSearchAfterTheLastTrainDownloadsItsOwnHour() = runTest {
        val server = Server()
        val routes = repository(server)

        routes.searched(at(10))
        val late = routes.searched(at(23, 30))
        assertEquals(listOf("2026-12-13 10:00", "2026-12-13 23:30"), server.asked())
        // The next day's first train, which the day's own answer lacks
        assertTrue(late.routes.any { it.departureTime == day.plusDays(1).atTime(0, 30) })
        assertEquals(uncached(at(23, 30)), late)

        // Another late minute is another request, and neither answer stands in for the day's
        routes.searched(at(23, 40))
        assertEquals("2026-12-13 23:40", server.asked()[2])
        assertEquals(uncached(at(11)), routes.searched(at(11)))
        assertEquals(3, server.requests.size)
    }

    @Test
    fun anAnswerAfterTheLastTrainIsNotTakenForTheDays() = runTest {
        val server = Server()
        val routes = repository(server)

        routes.searched(at(23, 30))
        val morning = routes.searched(at(10))
        assertEquals(listOf("2026-12-13 23:30", "2026-12-13 10:00"), server.asked())
        assertEquals(uncached(at(10)), morning)
        assertFalse(morning.routes.any { it.departureTime == day.plusDays(1).atTime(0, 30) })
    }

    /** A pair the server adds changes to: the rail API's last listed train leaves at 22:30, an added change at 22:45. */
    private fun withALateAddedChange(marked: Boolean = true) = Server().apply {
        daytime = daytime.dropLast(1) + LocalTime.of(22, 30)
        added = listOf(LocalTime.of(22, 45))
        marksAdded = marked
    }

    @Test
    fun aSearchAfterTheLastListedTrainDownloadsItsOwnHourThoughAnAddedChangeLeavesLater() = runTest {
        val server = withALateAddedChange()
        val routes = repository(server)

        val morning = routes.searched(at(10))
        assertTrue(morning.routes.any { it.departureTime == at(22, 45) })
        // The server decided on the rail API's own trains: 22:40 is after the last of them, whatever it added later
        val late = routes.searched(at(22, 40))
        assertEquals(listOf("2026-12-13 10:00", "2026-12-13 22:40"), server.asked())
        assertTrue(late.routes.any { it.departureTime == at(22, 45) })
        assertTrue(late.routes.any { it.departureTime == day.plusDays(1).atTime(0, 30) })
        assertEquals(repository(withALateAddedChange()).searched(at(22, 40)), late)
    }

    @Test
    fun aSearchBeforeTheLastListedTrainReadsTheDayOfAPairWithAddedChanges() = runTest {
        val server = withALateAddedChange()
        val routes = repository(server)

        routes.searched(at(10))
        val evening = routes.searched(at(22, 20))
        assertEquals(listOf("2026-12-13 10:00"), server.asked())
        assertTrue(evening.routes.any { it.departureTime == at(22, 45) })
        assertEquals(repository(withALateAddedChange()).searched(at(22, 20)), evening)
    }

    @Test
    fun anAnswerAfterTheLastListedTrainWithALaterAddedChangeIsNotTakenForTheDays() = runTest {
        val server = withALateAddedChange()
        val routes = repository(server)

        // It has a journey on the asked day after the asked time, but only the one the server added
        routes.searched(at(22, 40))
        val morning = routes.searched(at(10))
        assertEquals(listOf("2026-12-13 22:40", "2026-12-13 10:00"), server.asked())
        assertFalse(morning.routes.any { it.departureTime == day.plusDays(1).atTime(0, 30) })
        assertEquals(repository(withALateAddedChange()).searched(at(10)), morning)
    }

    @Test
    fun anAnswerOfAServerThatMarksNoAddedChangeIsReadAsBefore() = runTest {
        val server = withALateAddedChange(marked = false)
        val routes = repository(server)

        // Nothing tells the added change from a listed train, so it counts as one
        routes.searched(at(10))
        routes.searched(at(22, 40))
        assertEquals(listOf("2026-12-13 10:00"), server.asked())

        val other = repository(server)
        other.searched(at(22, 40))
        other.searched(at(10))
        assertEquals(listOf("2026-12-13 10:00", "2026-12-13 22:40"), server.asked())
    }

    @Test
    fun anAnswerAfterTheLastTrainIsReadAgainForUnderAMinute() = runTest {
        val server = Server()
        val routes = repository(server)

        val late = routes.searched(at(23, 30))
        advanceTimeBy(59_000)
        assertEquals(late, routes.searched(at(23, 30)))
        assertEquals(1, server.requests.size)
        advanceTimeBy(1_000)
        routes.searched(at(23, 30))
        assertEquals(listOf("2026-12-13 23:30", "2026-12-13 23:30"), server.asked())
    }

    @Test
    fun aFetchedDayIsReadForUnderAMinute() = runTest {
        val server = Server()
        val routes = repository(server)

        routes.searched(at(8))
        advanceTimeBy(59_000)
        routes.searched(at(9))
        assertEquals(1, server.requests.size)
        advanceTimeBy(1_000)
        routes.searched(at(10))
        assertEquals(listOf("2026-12-13 08:00", "2026-12-13 10:00"), server.asked())
        advanceTimeBy(60_000)
        routes.searched(at(11))
        assertEquals(3, server.requests.size)
        // The newest download is the one read from then on
        advanceTimeBy(59_000)
        routes.searched(at(12))
        assertEquals(3, server.requests.size)
    }

    @Test
    fun aTripOpenedFromAFreshListShowsItsDayThenRefreshesWhenTheDayIsAMinuteOld() = runTest {
        val server = Server()
        val routes = repository(server)
        fun platform(routes: List<RouteItem>?) = routes?.first { it.departureTime == at(8, 15) }?.trains?.first()?.originPlatform

        routes.searched(at(8))
        // The platform changes right after the list loaded
        server.platform = 5
        advanceTimeBy(10_000)
        val states = ArrayList<QueryState<List<RouteItem>>>()
        val trip = launch { routes.day("3700", "2300", at(8, 15), null).collect { states += it } }
        runCurrent()
        // Opened within the minute: the list's day, without a download
        assertEquals(1, server.requests.size)
        assertEquals(1, platform(states.last().data))
        // As old as the list's download, so due a refresh when that is a minute old, not a minute after opening
        assertEquals(0L, states.last().dataUpdatedAt)

        advanceTimeBy(49_999)
        assertEquals(1, server.requests.size)
        advanceTimeBy(1)
        runCurrent()
        assertEquals(listOf("2026-12-13 08:00", "2026-12-13 08:15"), server.asked())
        assertEquals(5, platform(states.last().data))
        // And the list's search has it too
        assertEquals(5, platform(routes.peekSearch("3700", "2300", at(8))?.routes))
        trip.cancel()
    }

    @Test
    fun tripsOpenedFromOneListDownloadNothing() = runTest {
        val server = Server()
        val routes = repository(server)

        val list = routes.searched(at(8))
        for (route in list.routes) assertEquals(listOf(route), routes.trip(route.departureTime).filter { it.id == route.id })
        assertEquals(1, server.requests.size)
        // A trip before 04:00 the next day is another day's night hour
        routes.trip(day.plusDays(1).atTime(0, 30))
        assertEquals(listOf("2026-12-13 08:00", "2026-12-14 00:30"), server.asked())
    }

    @Test
    fun onlyTheListShowsTheOpenStationsTrainsOfADayBothRead() = runTest {
        val server = Server()
        val routes = repository(server)
        val night = day.atTime(2, 5)

        // The trip downloads the day; the list reads it with the open station's trains
        val trip = routes.day("4600", "2300", at(8, 15), null).first { it.data != null }.data!!
        val list = routes.searched(at(8), origin = "4600")
        assertEquals(1, server.requests.size)
        assertFalse(trip.any { it.alternative != null })
        assertEquals(AlternativeStations("3700", "2300"), list.routes.single { it.departureTime == night }.alternative)
        assertEquals(uncached(at(8), origin = "4600"), list)

        // And the other way round
        val fresh = repository(server)
        fresh.searched(at(8), origin = "4600")
        assertFalse(fresh.day("4600", "2300", at(8, 15), null).first { it.data != null }.data!!.any { it.alternative != null })
        assertEquals(2, server.requests.size)
    }

    @Test
    fun searchesOfADayInFlightShareOneDownload() = runTest {
        val server = Server().apply { gate = CompletableDeferred() }
        val routes = repository(server)

        val morning = async { routes.searched(at(8)) }
        val afternoon = async { routes.searched(at(15)) }
        runCurrent()
        assertEquals(1, server.requests.size)
        server.gate!!.complete(Unit)
        assertEquals(at(8), morning.await().requestedTime)
        assertEquals(uncached(at(15)), afternoon.await())
        assertEquals(1, server.requests.size)
    }

    @Test
    fun aSearchJoiningALateOnesDownloadStillAsksForItsOwn() = runTest {
        val server = Server().apply { gate = CompletableDeferred() }
        val routes = repository(server)

        // In flight nobody knows the late search is past the last train
        val late = async { routes.searched(at(23, 30)) }
        val morning = async { routes.searched(at(10)) }
        runCurrent()
        assertEquals(1, server.requests.size)
        server.gate!!.complete(Unit)
        assertEquals(uncached(at(23, 30)), late.await())
        assertEquals(uncached(at(10)), morning.await())
        assertEquals(listOf("2026-12-13 23:30", "2026-12-13 10:00"), server.asked())
    }

    @Test
    fun aSearchWhoseJoinedDownloadFailsAsksForItsOwn() = runTest {
        val gate = CompletableDeferred<Unit>()
        val server = Server().apply { this.gate = gate }
        val routes = repository(server)

        val late = async { routes.prefetchSearch("3700", "2300", at(23, 30)) }
        val morning = async { routes.searched(at(10)) }
        runCurrent()
        assertEquals(1, server.requests.size)
        // The late search's download times out; the morning's own request is still to be made
        server.gate = null
        gate.completeExceptionally(java.io.InterruptedIOException("timeout"))
        assertFalse(late.await())
        assertEquals(uncached(at(10)), morning.await())
        assertEquals(listOf("2026-12-13 23:30", "2026-12-13 10:00"), server.asked())
    }

    @Test
    fun aLateSearchJoinsItsOwnHoursDownloadWhenTheDayHasGoneStale() = runTest {
        val server = Server()
        val routes = repository(server)

        routes.searched(at(10))
        advanceTimeBy(59_000)
        val gate = CompletableDeferred<Unit>()
        server.gate = gate
        val late = async { routes.searched(at(23, 30)) }
        runCurrent()
        assertEquals(2, server.requests.size)
        // The day turns a minute old while the late hour's own download runs; the same minute is asked again
        advanceTimeBy(1_000)
        val again = async { routes.searched(at(23, 30).plusSeconds(20)) }
        runCurrent()
        gate.complete(Unit)
        assertEquals(late.await().routes, again.await().routes)
        assertEquals(listOf("2026-12-13 10:00", "2026-12-13 23:30"), server.asked())
    }

    @Test
    fun aTripIsNotOpenedFromADayOlderThanItsListsAnswer() = runTest {
        val server = Server()
        val routes = repository(server)
        fun platform(routes: List<RouteItem>?) = routes?.first { it.departureTime == at(8, 15) }?.trains?.first()?.originPlatform

        routes.searched(at(10))
        advanceTimeBy(40_000)
        // The platform changes, and a night search of the same day downloads its own answer, which lists the train too
        server.platform = 5
        assertEquals(5, platform(routes.searched(at(3, 30)).routes))

        // The day from before the change is neither what the trip opens with nor what the newer list is patched with
        assertEquals(5, platform(routes.trip(at(8, 15))))
        assertEquals(5, platform(routes.peekSearch("3700", "2300", at(3, 30))?.routes))
        assertEquals("2026-12-13 08:15", server.asked().last())
    }

    @Test
    fun aChangeStationWithoutAReplacementIsAskedAgain() = runTest {
        val server = Server().apply { overnight = false }
        val routes = repository(server)

        // The trains it did get end before the asked one, and they don't stand in for the next answer
        assertNull(routes.routeVia("3700", "2300", at(23, 30), "4600"))
        server.overnight = true
        assertEquals(day.plusDays(1).atTime(0, 40), routes.routeVia("3700", "2300", at(23, 30), "4600")?.departureTime)
        assertEquals(2, server.requests.size)
    }

    @Test
    fun aSearchFromBeforeAResetKeepsNoneOfItsDays() = runTest {
        val gate = CompletableDeferred<Unit>()
        val server = Server().apply { this.gate = gate; closed = setOf(day) }
        val routes = repository(server)

        val search = async { routes.prefetchSearch("3700", "2300", at(10)) }
        runCurrent()
        routes.forget()
        server.gate = null
        gate.complete(Unit)
        search.await()
        // It went on to the next day, after the reset
        assertEquals(listOf("2026-12-13 10:00", "2026-12-14 10:00"), server.asked())
        assertEquals(0, routes.keptDayCount())
    }

    @Test
    fun anAnswerWithoutTrainsIsAskedAgain() = runTest {
        var asks = 0
        val service = object : RailApiService {
            override suspend fun searchTrains(request: SearchTrainsRequest): SearchTrainsResponse {
                asks++
                return SearchTrainsResponse(SearchTrainsResult(emptyList()))
            }
        }
        val routes = repository(service)

        assertNull(routes.routeVia("3700", "2300", at(8), "4600"))
        assertNull(routes.routeVia("3700", "2300", at(8), "4600"))
        assertEquals(2, asks)
    }

    @Test
    fun thePlannersSearchOfANowThatMovedOnIsLetGo() = runTest {
        val server = Server()
        val routes = repository(server)

        routes.searched(at(8))
        assertEquals(1, routes.preparedListCount())
        routes.abandonSearch("3700", "2300", at(8))
        assertNull(routes.peekSearch("3700", "2300", at(8)))
        assertEquals(0, routes.preparedListCount())

        // A list showing it keeps it
        val list = launch { routes.search("3700", "2300", at(8, 2), newest = true).collect { } }
        runCurrent()
        routes.abandonSearch("3700", "2300", at(8, 2))
        assertNotNull(routes.peekSearch("3700", "2300", at(8, 2)))
        list.cancel()
    }

    @Test
    fun onlyTheLastMinutesDaysAreKept() = runTest {
        val server = Server()
        val routes = repository(server)

        for (minute in 0 until 20) routes.searched(at(3, minute))
        assertTrue(routes.keptDayCount() <= 12)
        advanceTimeBy(60_000)
        routes.searched(at(8))
        assertEquals(1, routes.keptDayCount())
        routes.forget()
        assertEquals(0, routes.keptDayCount())
    }
}
