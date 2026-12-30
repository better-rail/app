package com.betterrail.data.routes

import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime

// Vectors from route-list-query.test.ts, settings.test.ts and search-routes.ts
class RouteLogicTest {
    private fun train(number: Int, departure: LocalDateTime, arrival: LocalDateTime = departure.plusMinutes(20)) = Train(
        trainNumber = number, originStationId = 3700, destinationStationId = 2300, departureTime = departure, arrivalTime = arrival,
        originPlatform = 1, destinationPlatform = 1, stopStations = emptyList(), routeStations = emptyList(), lastStopStationId = null,
        isLastStopChanged = false, isCancelled = false, originCancelled = false, destinationCancelled = false,
        originPlatformChanged = false, destinationPlatformChanged = false, delay = 0, position = null, carType = null,
    )

    private fun trip(departure: LocalDateTime, minutes: Long, vararg numbers: Int) = RouteItem(
        departureTime = departure,
        arrivalTime = departure.plusMinutes(minutes),
        // The route arrives when its last train does
        trains = numbers.mapIndexed { i, number -> if (i == numbers.lastIndex) train(number, departure, departure.plusMinutes(minutes)) else train(number, departure) },
        delay = 0,
        isCancelled = false,
    )

    private fun result(time: LocalDateTime, routes: List<RouteItem>) = RouteSearchResult(routes, time, time, ResultType.Normal)

    @Test
    fun judgesAfterMidnightTrainsAgainstTheEveningBefore() {
        val evening = LocalDateTime.of(2026, 10, 21, 23, 40)
        val fast = trip(evening, 15, 1)
        // The next day's search can't see the 23:40, so it doesn't flag its own copy of the 00:30
        val slow = trip(evening.plusMinutes(50), 52, 2)
        val data = organizeRouteResults(listOf(result(evening, listOf(fast, slow)), result(evening.plusMinutes(60), listOf(slow))))
        val kept = data.filterIsInstance<RouteListItem.Route>().single { it.route.trains[0].trainNumber == 2 }
        assertTrue(kept.route.isMuchLonger)
        assertEquals(listOf(LocalDate.of(2026, 10, 21), LocalDate.of(2026, 10, 22)), data.filterIsInstance<RouteListItem.DateHeader>().map { it.date })
    }

    @Test
    fun pointsARouteALaterTrainBeatsAtTheOneToWaitFor() {
        val evening = LocalDateTime.of(2026, 11, 29, 22, 2)
        // Rehovot → Sderot: the 22:24 via Tel Aviv arrives at 00:48, an hour after the 23:02 does
        val early = trip(evening, 45, 281, 675)
        val viaTelAviv = trip(evening.plusMinutes(22), 144, 290, 683)
        val late = trip(evening.plusMinutes(60), 46, 285, 679)
        val routes = organizeRouteResults(listOf(result(evening, listOf(early, viaTelAviv, late)))).filterIsInstance<RouteListItem.Route>().map { it.route }
        assertEquals(listOf(281, 290, 285), routes.map { it.trains[0].trainNumber })
        assertEquals(listOf(null, OvertakingRoute(late.departureTime, late.arrivalTime, listOf(285, 679)), null), routes.map { it.overtakenBy })
    }

    @Test
    fun dropsTheSlowerChoiceOfChangeForOneDeparture() {
        val noon = LocalDateTime.of(2026, 12, 14, 12, 12)
        // Be'er Sheva → Bat Yam: the 12:12 changes at Rishon LeTsiyon - Moshe Dayan for 13:48, or at Ashdod for 14:03
        val viaRishon = trip(noon, 96, 646, 320)
        val viaAshdod = trip(noon, 111, 646, 648)
        val next = trip(noon.plusMinutes(28), 107, 36, 645)
        assertEquals(listOf(viaRishon, next), withoutSlowerAlternatives(listOf(viaRishon, viaAshdod, next)))
        // Nothing to wait for once it's gone: the 12:12 doesn't overtake itself
        assertTrue(withDurationFlags(withoutSlowerAlternatives(listOf(viaAshdod, viaRishon))).all { it.overtakenBy == null })
    }

    @Test
    fun theListHidesTheSlowerChoiceButTheTimetableKeepsIt() {
        val noon = LocalDateTime.of(2026, 12, 14, 12, 12)
        val viaRishon = trip(noon, 96, 646, 320)
        val viaAshdod = trip(noon, 111, 646, 648)
        // A ride or the server's auto-start on the Ashdod change still finds it in the day
        val day = listOf(viaRishon, viaAshdod)
        assertEquals(viaAshdod.id, findSelectedRoute(day, noon, listOf(646, 648))?.id)
        fun listed(routes: List<RouteItem>) =
            organizeRouteResults(listOf(result(noon, routes))).filterIsInstance<RouteListItem.Route>().map { it.route.trainNumbers }
        assertEquals(listOf(listOf(646, 320)), listed(day))
        // A live patch that cancels the faster change brings the other back
        val patched = patchRoutes(day, listOf(viaRishon.copy(isCancelled = true)))
        assertEquals(listOf(listOf(646, 320), listOf(646, 648)), listed(patched))
    }

    @Test
    fun keepsAlternativesThatAreNotSlower() {
        val noon = LocalDateTime.of(2026, 12, 14, 12, 12)
        val direct = trip(noon, 100, 1)
        // Fewer changes at the same arrival wins; more changes to arrive sooner is a real choice
        assertEquals(listOf(direct), withoutSlowerAlternatives(listOf(direct, trip(noon, 100, 1, 2))))
        val faster = trip(noon, 90, 1, 2)
        assertEquals(listOf(direct, faster), withoutSlowerAlternatives(listOf(direct, faster)))
        // Twins with the same arrival and changes both stay
        val twin = trip(noon, 100, 1, 3)
        val other = trip(noon, 100, 1, 4)
        assertEquals(listOf(twin, other), withoutSlowerAlternatives(listOf(twin, other)))
    }

    @Test
    fun aCancelledAlternativeHidesNothing() {
        val noon = LocalDateTime.of(2026, 12, 14, 12, 12)
        val viaRishon = trip(noon, 96, 646, 320).copy(isCancelled = true)
        val viaAshdod = trip(noon, 111, 646, 648)
        assertEquals(listOf(viaRishon, viaAshdod), withoutSlowerAlternatives(listOf(viaRishon, viaAshdod)))
    }

    @Test
    fun oneCrowdedCardDropsTheDashedLinesOfTheWholeList() {
        val noon = LocalDateTime.of(2026, 12, 14, 12, 0)
        val direct = trip(noon, 60, 1)
        val change = trip(noon.plusMinutes(30), 90, 2, 3)
        val rows = { routes: List<RouteItem> -> routes.map<RouteItem, RouteListItem> { RouteListItem.Route(it) } }
        assertTrue(showsDashedLines(rows(listOf(direct, change)), hideSlowTrains = false))
        // A change and a delay crowd a card, and so do a change and a better-to-wait badge
        assertFalse(showsDashedLines(rows(listOf(direct, change.copy(delay = 4))), hideSlowTrains = false))
        val overtaken = change.copy(overtakenBy = OvertakingRoute(noon, noon, listOf(1)))
        assertFalse(showsDashedLines(rows(listOf(direct, overtaken)), hideSlowTrains = false))
        // The short-route badge only shows with the slow-trains filter off; a cancelled card shows only that it is
        val short = change.copy(isMuchShorter = true)
        assertFalse(showsDashedLines(rows(listOf(short)), hideSlowTrains = false))
        assertTrue(showsDashedLines(rows(listOf(short)), hideSlowTrains = true))
        assertTrue(showsDashedLines(rows(listOf(change.copy(delay = 4, isCancelled = true))), hideSlowTrains = false))
    }

    @Test
    fun filterDropsRoutesOverTheChangeLimitAndOrphanedHeaders() {
        val mon = LocalDateTime.of(2026, 1, 5, 8, 0)
        val direct = trip(mon, 30, 1)
        val oneChange = trip(mon.plusHours(1), 40, 2, 3)
        val twoChanges = trip(mon.plusHours(2), 50, 4, 5, 6)
        val wed = trip(mon.plusDays(2), 40, 7, 8)
        val data = listOf(
            RouteListItem.DateHeader(mon.toLocalDate()), RouteListItem.Route(direct), RouteListItem.Route(oneChange), RouteListItem.Route(twoChanges),
            RouteListItem.DateHeader(mon.plusDays(1).toLocalDate()), RouteListItem.Route(twoChanges.copy(departureTime = mon.plusDays(1))),
            RouteListItem.DateHeader(wed.departureTime.toLocalDate()), RouteListItem.Route(wed),
        )
        assertTrue(filterRouteData(data, hideSlowTrains = false, maxChanges = null) === data)
        assertEquals(listOf(data[0], data[1]), filterRouteData(data, false, 0))
        assertEquals(listOf(data[0], data[1], data[2], data[6], data[7]), filterRouteData(data, false, 1))
    }

    @Test
    fun filterHidesSlowAndOvertakenTrains() {
        val mon = LocalDateTime.of(2026, 1, 5, 8, 0)
        val fast = RouteListItem.Route(trip(mon, 30, 1))
        val slow = RouteListItem.Route(trip(mon, 70, 2).copy(isMuchLonger = true))
        val overtaken = RouteListItem.Route(trip(mon, 50, 3).copy(overtakenBy = OvertakingRoute(mon, mon, listOf(1))))
        val data = listOf(RouteListItem.DateHeader(mon.toLocalDate()), fast, slow, overtaken)
        assertEquals(listOf(data[0], fast), filterRouteData(data, true, null))
        assertEquals(data, filterRouteData(data, false, 0))
    }

    @Test
    fun opensOnTheClosestTrainOrItsDateHeader() {
        val day = LocalDateTime.of(2026, 10, 16, 0, 0)
        val data = listOf(
            RouteListItem.DateHeader(day.toLocalDate()),
            RouteListItem.Route(trip(day.withHour(8), 20, 1)),
            RouteListItem.Route(trip(day.withHour(10), 20, 2)),
            RouteListItem.DateHeader(day.plusDays(1).toLocalDate()),
            RouteListItem.Route(trip(day.plusDays(1).withHour(6), 20, 3)),
        )
        assertEquals(2, initialScrollIndex(data, day.withHour(9).withMinute(50), DateType.Departure))
        // The first train of a later day keeps its date header in view
        assertEquals(3, initialScrollIndex(data, day.plusDays(1).withHour(5), DateType.Departure))
        // By arrival, 10:20 is closest to 10:15 even though 10:00 departs earlier
        assertEquals(2, initialScrollIndex(data, day.withHour(10).withMinute(15), DateType.Arrival))
        assertNull(initialScrollIndex(emptyList(), day, DateType.Departure))
    }

    @Test
    fun keepsOnlyTheServiceDayAndItsEarlyNextMorning() {
        val day = LocalDate.of(2026, 12, 3)
        assertTrue(RouteApi.isOnServiceDay(LocalDateTime.of(2026, 12, 3, 23, 59), day))
        assertTrue(RouteApi.isOnServiceDay(LocalDateTime.of(2026, 12, 4, 1, 59), day))
        assertFalse(RouteApi.isOnServiceDay(LocalDateTime.of(2026, 12, 4, 2, 0), day))
        assertFalse(RouteApi.isOnServiceDay(LocalDateTime.of(2026, 12, 2, 23, 0), day))
    }

    @Test
    fun searchLooksAheadAndLabelsTheResult() = runTest {
        val requested = LocalDateTime.of(2026, 12, 4, 15, 0)
        // Friday afternoon has no trains; Saturday neither; Sunday does
        val sunday = trip(LocalDateTime.of(2026, 12, 6, 6, 0), 20, 1)
        val result = searchRoutes({ if (it.toLocalDate() == sunday.departureTime.toLocalDate()) listOf(sunday) else emptyList() }, requested)
        assertEquals(ResultType.DifferentDate, result.resultType)
        assertEquals(requested.plusDays(2), result.resolvedTime)
        assertEquals(RouteListWarning(requested, sunday.departureTime, ResultType.DifferentDate), routeListWarning(listOf(result)))

        val early = trip(requested.withHour(6), 20, 2)
        assertEquals(ResultType.DifferentHour, searchRoutes({ listOf(early) }, requested).resultType)
        assertEquals(ResultType.Normal, searchRoutes({ listOf(trip(requested.plusMinutes(80), 20, 3)) }, requested).resultType)
    }

    @Test
    fun searchAfterMidnightKeepsTheEveningBeforesTrainsStillOnTheirWay() = runTest {
        val evening = LocalDate.of(2026, 12, 9)
        val arrived = trip(evening.atTime(22, 29), 58, 184)
        val onTheWay = trip(evening.atTime(23, 41), 106, 780, 781)
        val first = trip(evening.plusDays(1).atTime(0, 28), 52, 2)
        val days = mapOf(evening to listOf(arrived, onTheWay), evening.plusDays(1) to listOf(first))
        val numbers = { r: RouteSearchResult -> r.routes.map { it.trains[0].trainNumber } }

        assertEquals(listOf(780, 2), numbers(searchRoutes({ days[it.toLocalDate()].orEmpty() }, evening.plusDays(1).atTime(0, 30))))
        // Arrived (01:27) is gone; the last leg's delay keeps it on the way
        assertEquals(listOf(2), numbers(searchRoutes({ days[it.toLocalDate()].orEmpty() }, evening.plusDays(1).atTime(1, 40))))
        val delayed = onTheWay.copy(trains = onTheWay.trains.mapIndexed { i, t -> if (i == 1) t.copy(delay = 20) else t })
        val delayedDays = days + (evening to listOf(arrived, delayed))
        assertEquals(listOf(780, 2), numbers(searchRoutes({ delayedDays[it.toLocalDate()].orEmpty() }, evening.plusDays(1).atTime(1, 40))))
        // A failed request for the evening before doesn't fail the search
        val failing: suspend (LocalDateTime) -> List<RouteItem> = { if (it.toLocalDate() == evening) throw java.io.IOException() else listOf(first) }
        assertEquals(listOf(2), numbers(searchRoutes(failing, evening.plusDays(1).atTime(0, 30))))
    }

    @Test(expected = RoutesNotFoundException::class)
    fun searchGivesUpAfterFourDays() = runTest {
        searchRoutes({ emptyList() }, LocalDateTime.of(2026, 12, 4, 15, 0))
    }

    @Test
    fun refreshMatchesTheDepartureAsWellAsTheTrains() {
        val tuesday = trip(LocalDateTime.of(2026, 12, 1, 0, 0), 30, 7)
        val wednesday = trip(LocalDateTime.of(2026, 12, 2, 0, 0), 30, 7)
        assertNull(findSelectedRoute(listOf(wednesday), tuesday.departureTime, listOf(7)))
        assertEquals(tuesday, findSelectedRoute(listOf(wednesday, tuesday), tuesday.departureTime, listOf(7)))
    }

    @Test
    fun refreshDropsABetterToWaitTargetThatNoLongerOvertakes() {
        val time = LocalDateTime.of(2026, 12, 3, 8, 0)
        val slow = trip(time, 90, 1, 2)
        val fast = trip(time.plusMinutes(20), 40, 3)
        val shown = slow.copy(overtakenBy = OvertakingRoute(fast.departureTime, fast.arrivalTime, listOf(3)), isMuchLonger = true)
        // The later train was cancelled: the refreshed day no longer offers it
        val refreshed = refreshRoute(shown, slow, listOf(slow, fast.copy(isCancelled = true)))
        assertNull(refreshed?.overtakenBy)
        assertTrue(refreshed!!.isMuchLonger)
        // Still running: the recommendation stays
        assertEquals(listOf(3), refreshRoute(shown, slow, listOf(slow, fast))?.overtakenBy?.trainNumbers)
    }

    @Test
    fun routeIdentityIncludesTheStations() {
        val time = LocalDateTime.of(2026, 12, 3, 8, 0)
        val toB = trip(time, 30, 1)
        val toC = toB.copy(trains = toB.trains.map { it.copy(destinationStationId = 2100) })
        assertNotEquals(RouteRepository.identity(toB), RouteRepository.identity(toC))
    }

    @Test
    fun aFailedNextDayIsRetriedInsteadOfSkipped() {
        val sunday = LocalDateTime.of(2026, 10, 11, 9, 0)
        val monday = sunday.plusDays(1)
        assertEquals(com.betterrail.ui.routelist.NextDayAction.Add, com.betterrail.ui.routelist.nextDayAction(listOf(sunday), monday))
        assertEquals(com.betterrail.ui.routelist.NextDayAction.Retry, com.betterrail.ui.routelist.nextDayAction(listOf(sunday, monday), monday))
    }

    @Test
    fun durationsAcrossTheSpringForwardNightCountElapsedTime() {
        // Israel moves the clocks from 02:00 to 03:00 on Friday 27 March 2026
        val departure = LocalDateTime.of(2026, 3, 27, 1, 55)
        assertEquals(10, trip(departure, 0, 1).copy(arrivalTime = LocalDateTime.of(2026, 3, 27, 3, 5)).durationMinutes)
        // An ordinary night is unaffected
        assertEquals(70, trip(departure.plusDays(1), 70, 1).durationMinutes)
    }

    @Test
    fun `a travel without trains or with an unreadable time is skipped, not the whole day`() {
        val good = com.betterrail.data.api.ApiTravel(
            "2026-12-03T08:00:00",
            "2026-12-03T08:30:00",
            listOf(com.betterrail.data.api.ApiTrain(trainNumber = 1, orignStation = 3700, destinationStation = 2300, arrivalTime = "2026-12-03T08:30:00", departureTime = "2026-12-03T08:00:00")),
        )
        val empty = com.betterrail.data.api.ApiTravel("2026-12-03T09:00:00", "2026-12-03T09:30:00", emptyList())
        val broken = good.copy(departureTime = "not a time")
        val routes = RouteApi.mapTravels(listOf(empty, good, broken), LocalDate.of(2026, 12, 3)) { true }
        assertEquals(listOf(1), routes.map { it.trainNumbers.single() })
    }

    // As AppModule's apiJson
    private val apiJson = kotlinx.serialization.json.Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
        explicitNulls = false
    }

    /** An answer asked at 22:40: the rail API's last train left at 22:30, so it lists the next day's, and the server added the 22:45 */
    private fun lateAnswer(mark: String): com.betterrail.data.api.SearchTrainsResult {
        fun travel(number: Int, departure: String, extra: String = "") =
            """{"departureTime":"$departure","arrivalTime":"$departure","freeSeats":0,$extra"trains":[{"trainNumber":$number,"orignStation":680,"destinationStation":2300,"departureTime":"$departure","arrivalTime":"$departure"}]}"""
        val travels = listOf(travel(790, "2026-12-03T22:30:00"), travel(596, "2026-12-03T22:45:00", mark), travel(702, "2026-12-04T05:26:00"))
        return apiJson.decodeFromString(com.betterrail.data.api.SearchTrainsResponse.serializer(), """{"result":{"travels":[${travels.joinToString(",")}]}}""").result!!
    }

    @Test
    fun `what an answer covers is read from the rail API's own travels, not the changes the server added`() {
        val asked = LocalDateTime.of(2026, 12, 3, 22, 40)
        val result = lateAnswer(""""isAdded":true,""")
        assertEquals(listOf(null, true, null), result.travels.map { it.isAdded })

        val day = RouteApi.mapDay(result, asked.toLocalDate()) { true }
        assertEquals(LocalDateTime.of(2026, 12, 3, 22, 30), day.lastDepartureOnDay)
        assertEquals(LocalDateTime.of(2026, 12, 4, 5, 26), day.lastDeparture)
        assertFalse(day.isTheDaysAnswer(asked))
        // The added change is still listed
        assertEquals(listOf(790, 596), day.routes.map { it.trainNumbers.single() })
    }

    @Test
    fun `an answer that marks no travel counts them all, as before`() {
        val asked = LocalDateTime.of(2026, 12, 3, 22, 40)
        for (mark in listOf("", """"isAdded":false,""", """"isAdded":null,""")) {
            val day = RouteApi.mapDay(lateAnswer(mark), asked.toLocalDate()) { true }
            assertEquals(LocalDateTime.of(2026, 12, 3, 22, 45), day.lastDepartureOnDay)
            assertTrue(day.isTheDaysAnswer(asked))
        }
    }

    @Test
    fun `an answer of added changes only is never another time's`() {
        val added = com.betterrail.data.api.ApiTravel(
            "2026-12-03T08:00:00",
            "2026-12-03T08:30:00",
            listOf(com.betterrail.data.api.ApiTrain(trainNumber = 1, orignStation = 3700, destinationStation = 2300, arrivalTime = "2026-12-03T08:30:00", departureTime = "2026-12-03T08:00:00")),
            isAdded = true,
        )
        val day = RouteApi.mapDay(com.betterrail.data.api.SearchTrainsResult(listOf(added)), LocalDate.of(2026, 12, 3)) { true }
        assertNull(day.lastDeparture)
        assertFalse(day.covers(LocalDateTime.of(2026, 12, 3, 7, 0)))
        // It still has a journey to show, so it is kept as its own hour's
        assertFalse(day.isEmpty)
    }
}
