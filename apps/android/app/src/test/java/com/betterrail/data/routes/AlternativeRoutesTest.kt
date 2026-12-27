package com.betterrail.data.routes

import com.betterrail.data.api.SearchTrainsResponse
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime

// The night line: Hadera West → Tel Aviv HaShalom has 00:05, then 04:01; the server adds Hadera West → Savidor in between
class AlternativeRoutesTest {
    // As AppModule's apiJson
    private val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
        explicitNulls = false
    }

    private val day = LocalDate.of(2026, 12, 9)
    private fun at(hour: Int, minute: Int) = day.atTime(hour, minute)

    private val savidor = AlternativeStations("3100", "3700")

    private fun train(number: Int, departure: LocalDateTime, origin: Int = 3100, destination: Int = 4600) = Train(
        trainNumber = number, originStationId = origin, destinationStationId = destination, departureTime = departure,
        arrivalTime = departure.plusMinutes(30), originPlatform = 1, destinationPlatform = 1, stopStations = emptyList(),
        routeStations = emptyList(), lastStopStationId = null, isLastStopChanged = false, isCancelled = false, originCancelled = false,
        destinationCancelled = false, originPlatformChanged = false, destinationPlatformChanged = false, delay = 0, position = null, carType = null,
    )

    private fun trip(departure: LocalDateTime, minutes: Long, vararg numbers: Int) = RouteItem(
        departureTime = departure,
        arrivalTime = departure.plusMinutes(minutes),
        trains = numbers.map { train(it, departure) },
        delay = 0,
        isCancelled = false,
    )

    private fun night(departure: LocalDateTime, minutes: Long, vararg numbers: Int, stations: AlternativeStations = savidor) =
        trip(departure, minutes, *numbers).copy(alternative = stations)

    private fun travel(number: Int, departure: String, arrival: String, origin: Int, destination: Int) = """
        {
          "departureTime": "$departure",
          "arrivalTime": "$arrival",
          "freeSeats": 100,
          "trains": [
            {
              "trainNumber": $number,
              "orignStation": $origin,
              "destinationStation": $destination,
              "departureTime": "$departure",
              "arrivalTime": "$arrival",
              "originPlatform": 2,
              "destPlatform": 1
            }
          ]
        }
    """

    private val asked = listOf(
        travel(101, "2026-12-09T00:05:00", "2026-12-09T00:40:00", 3100, 4600),
        travel(105, "2026-12-09T04:01:00", "2026-12-09T04:36:00", 3100, 4600),
    ).joinToString(",")

    private val alternative = listOf(
        travel(201, "2026-12-09T01:01:00", "2026-12-09T01:30:00", 3100, 3700),
        travel(203, "2026-12-09T02:01:00", "2026-12-09T02:30:00", 3100, 3700),
        travel(205, "2026-12-09T03:01:00", "2026-12-09T03:30:00", 3100, 3700),
    ).joinToString(",")

    private fun response(withAlternative: Boolean): SearchTrainsResponse {
        val alternativeField = if (withAlternative) "\"alternative\": { \"fromStation\": 3100, \"toStation\": 3700, \"travels\": [$alternative] }," else ""
        return json.decodeFromString(
            SearchTrainsResponse.serializer(),
            """
            {
              "result": {
                "travels": [$asked],
                "startFromIndex": 0,
                $alternativeField
                "numOfResultsToShow": 5
              }
            }
            """,
        )
    }

    @Test
    fun `the alternative travels are parsed, marked with their stations and merged by departure`() {
        val result = response(withAlternative = true).result!!
        assertEquals(3100, result.alternative?.fromStation)
        assertEquals(3700, result.alternative?.toStation)

        val routes = RouteApi.mapResult(result, day, withAlternative = true) { true }
        assertEquals(listOf(101, 201, 203, 205, 105), routes.map { it.trainNumbers.single() })
        assertEquals(listOf(null, savidor, savidor, savidor, null), routes.map { it.alternative })
        assertEquals(3700, routes[1].trains.single().destinationStationId)
        assertTrue(routes.filter { it.alternative != null }.none { it.isMuchLonger || it.isMuchShorter || it.overtakenBy != null })
    }

    @Test
    fun `an answer without the field, or a search that doesn't want it, has only the asked trains`() {
        val old = response(withAlternative = false).result!!
        assertNull(old.alternative)
        assertEquals(listOf(101, 105), RouteApi.mapResult(old, day, withAlternative = true) { true }.map { it.trainNumbers.single() })

        val ignored = RouteApi.mapResult(response(withAlternative = true).result!!, day, withAlternative = false) { true }
        assertEquals(listOf(101, 105), ignored.map { it.trainNumbers.single() })
    }

    @Test
    fun `a GTFS answer in Israel Railways' place marks all its routes until a live refresh brings theirs`() {
        fun result(source: String?) = RouteApi.mapResult(response(withAlternative = true).result!!.copy(source = source), day, withAlternative = true) { true }
        fun shown(routes: List<RouteItem>) = showsFallbackRoutes(listOf(RouteSearchResult(routes, at(0, 0), at(0, 0), ResultType.Normal)))

        val live = result(null)
        assertFalse(shown(live))
        val fallback = result("gtfs")
        assertTrue(fallback.all { it.isFallback })
        // The same trains otherwise, so only the source differs
        assertFalse(shown(patchRoutes(fallback, live)))
        assertTrue(shown(patchRoutes(live, fallback)))
    }

    @Test
    fun `merging puts the open station's train first on a tie and keeps the same list when there's nothing to add`() {
        val askedRoutes = listOf(trip(at(0, 5), 35, 101), trip(at(4, 1), 35, 105))
        assertTrue(mergeAlternativeRoutes(askedRoutes, emptyList()) === askedRoutes)
        val tie = night(at(4, 1), 30, 207)
        assertEquals(listOf(101, 207, 105), mergeAlternativeRoutes(askedRoutes, listOf(tie)).map { it.trainNumbers.single() })
    }

    // The night's trains to Savidor, hourly from 01:01 to 04:01
    private val nightRun = listOf(1 to 201, 2 to 203, 3 to 205, 4 to 207).map { (hour, number) -> night(at(hour, 1), 31, number) }

    @Test
    fun `a run stays whole when an asked route rides one of its trains`() {
        // As on 2026-12-17: the 04:01 is at Savidor at 04:32, and the route to HaShalom on it goes on at 05:10
        val lastTrain = listOf(trip(at(0, 5), 36, 101), trip(at(4, 1), 71, 207, 501), trip(at(4, 55), 46, 107))
        assertEquals(
            listOf(listOf(101), listOf(201), listOf(203), listOf(205), listOf(207), listOf(207, 501), listOf(107)),
            mergeAlternativeRoutes(lastTrain, nightRun).map { it.trainNumbers },
        )

        // To University the route leaves at 03:01 and rides the 04:01 too: it follows the run, not its own train
        val middleTrain = listOf(trip(at(0, 5), 36, 101), trip(at(3, 1), 177, 205, 207, 613))
        val data = groupAlternativeRoutes(
            organizeRouteResults(listOf(RouteSearchResult(middleTrain + nightRun, at(0, 0), at(0, 0), ResultType.Normal))),
        )
        assertEquals(
            listOf(listOf(101), listOf(201), listOf(203), listOf(205), listOf(207), listOf(205, 207, 613)),
            data.filterIsInstance<RouteListItem.Route>().map { it.route.trainNumbers },
        )
        assertEquals(1, data.count { it is RouteListItem.AlternativeHeader })
        assertEquals(listOf(6), data.indices.filter { endsAlternativeGroup(data, it) })
    }

    @Test
    fun `a train of the asked station's own still ends a run, and so does a day`() {
        // Not on any of the run's trains: the asked station has a train then, and each gap around it its own run
        assertEquals(
            listOf(201, 203, 103, 205, 207),
            mergeAlternativeRoutes(listOf(trip(at(2, 30), 36, 103)), nightRun).map { it.trainNumbers.single() },
        )

        // A route on a train of the same number another day isn't riding this run's
        val nextDay = trip(day.plusDays(1).atTime(4, 1), 71, 207, 501)
        val late = night(at(23, 30), 31, 209)
        val early = night(day.plusDays(1).atTime(0, 30), 31, 211)
        val rider = trip(at(23, 30), 120, 209, 211)
        assertEquals(
            listOf(listOf(209), listOf(209, 211), listOf(211), listOf(207, 501)),
            inListOrder(listOf(rider, nextDay, late, early)).map { it.trainNumbers },
        )
    }

    @Test
    fun `another station's trains are neither flagged nor compared with the asked ones`() {
        // Alone, the 01:10 would make the slow 01:00 much longer and the one to wait for
        val slow = trip(at(1, 0), 90, 101)
        val fast = night(at(1, 10), 20, 201)
        val routes = organizeRouteResults(listOf(RouteSearchResult(listOf(slow, fast), at(1, 0), at(1, 0), ResultType.Normal)))
            .filterIsInstance<RouteListItem.Route>().map { it.route }
        assertEquals(listOf(101, 201), routes.map { it.trainNumbers.single() })
        assertTrue(routes.none { it.isMuchLonger || it.isMuchShorter || it.overtakenBy != null })
        assertEquals(listOf(null, savidor), routes.map { it.alternative })
    }

    @Test
    fun `consecutive alternative trains share one header, which a date header or other stations break`() {
        val data = listOf(
            RouteListItem.DateHeader(day),
            RouteListItem.Route(trip(at(0, 5), 35, 101)),
            RouteListItem.Route(night(at(1, 1), 30, 201)),
            RouteListItem.Route(night(at(2, 1), 30, 203)),
            RouteListItem.Route(night(at(3, 1), 30, 205)),
            RouteListItem.Route(trip(at(4, 1), 35, 105)),
            RouteListItem.Route(night(at(23, 30), 30, 207)),
            RouteListItem.DateHeader(day.plusDays(1)),
            RouteListItem.Route(night(day.plusDays(1).atTime(0, 30), 30, 209)),
            RouteListItem.Route(night(day.plusDays(1).atTime(1, 30), 30, 211, stations = AlternativeStations("3700", "2100"))),
        )
        val grouped = groupAlternativeRoutes(data)
        assertEquals(
            listOf(
                data[0], data[1], RouteListItem.AlternativeHeader(savidor), data[2], data[3], data[4], data[5],
                RouteListItem.AlternativeHeader(savidor), data[6], data[7], RouteListItem.AlternativeHeader(savidor), data[8],
                RouteListItem.AlternativeHeader(AlternativeStations("3700", "2100")), data[9],
            ),
            grouped,
        )
        // The container closes after the 03:01, the 23:30 and each run after midnight
        assertEquals(listOf(5, 8, 11, 13), grouped.indices.filter { endsAlternativeGroup(grouped, it) })
        // Already grouped, or nothing to group: the same rows
        assertEquals(grouped, groupAlternativeRoutes(grouped))
        val plain = listOf(data[0], data[1], data[5])
        assertTrue(groupAlternativeRoutes(plain) === plain)
    }

    @Test
    fun `filters apply to alternative trains, and a hidden train between two runs joins them`() {
        val data = organizeRouteResults(
            listOf(
                RouteSearchResult(
                    listOf(
                        night(at(1, 1), 30, 201),
                        // Much longer than the 01:20 next to it
                        trip(at(1, 30), 120, 101),
                        trip(at(1, 20), 40, 102, 103),
                        night(at(2, 1), 30, 203),
                        night(at(3, 1), 60, 205, 206),
                    ),
                    at(1, 0), at(1, 0), ResultType.Normal,
                ),
            ),
        )
        val direct = groupAlternativeRoutes(filterRouteData(data, hideSlowTrains = true, maxChanges = 0))
        assertEquals(
            listOf(RouteListItem.DateHeader(day), RouteListItem.AlternativeHeader(savidor)),
            direct.take(2),
        )
        assertEquals(listOf(201, 203), direct.filterIsInstance<RouteListItem.Route>().map { it.route.trainNumbers.first() })
    }

    @Test
    fun `the header names whichever picked stations the open ones replace`() {
        // Hadera West → HaShalom becomes Hadera West → Savidor
        assertEquals(ReplacedStations.Destination, replacedStations("3100", "4600", AlternativeStations("3100", "3700")))
        // HaShalom → Hadera West becomes Savidor → Hadera West
        assertEquals(ReplacedStations.Origin, replacedStations("4600", "3100", AlternativeStations("3700", "3100")))
        // HaShalom → Bat Galim becomes Savidor → HaShmona
        assertEquals(ReplacedStations.Both, replacedStations("4600", "2200", AlternativeStations("3700", "2100")))
    }

    @Test
    fun `the list opens on the run's header when its first train is the closest`() {
        val grouped = groupAlternativeRoutes(
            listOf(
                RouteListItem.DateHeader(day),
                RouteListItem.Route(trip(at(0, 5), 35, 101)),
                RouteListItem.Route(night(at(1, 1), 30, 201)),
                RouteListItem.Route(night(at(2, 1), 30, 203)),
                RouteListItem.DateHeader(day.plusDays(1)),
                RouteListItem.Route(night(day.plusDays(1).atTime(1, 1), 30, 207)),
            ),
        )
        // 0 date, 1 00:05, 2 header, 3 01:01, 4 02:01, 5 date, 6 header, 7 01:01
        assertEquals(2, initialScrollIndex(grouped, at(1, 0), DateType.Departure))
        assertEquals(4, initialScrollIndex(grouped, at(2, 0), DateType.Departure))
        // A later day's first run keeps its date in view too (a search at 01:00 that day opens on the evening before)
        assertEquals(5, scrollAnchor(grouped, 7))
        // The day's first train still opens on its date
        assertEquals(0, scrollAnchor(grouped, 1))
    }

    @Test
    fun `no different-hour warning when the closest train is another station's`() = runTest {
        val requested = at(2, 0)
        val askedRoutes = listOf(trip(at(0, 5), 35, 101), trip(at(4, 1), 35, 105))
        assertEquals(ResultType.DifferentHour, searchRoutes({ askedRoutes }, requested).resultType)
        val withNight = mergeAlternativeRoutes(askedRoutes, listOf(night(at(1, 1), 30, 201), night(at(2, 1), 30, 203)))
        val result = searchRoutes({ withNight }, requested)
        assertEquals(ResultType.Normal, result.resultType)
        assertNull(routeListWarning(listOf(result)))
    }

    @Test
    fun `different-hour warning when even another station's closest train is far from the asked time`() = runTest {
        val requested = at(2, 0)
        val farRoutes = mergeAlternativeRoutes(listOf(trip(at(6, 0), 35, 101)), listOf(night(at(4, 21), 30, 201)))
        assertEquals(ResultType.DifferentHour, searchRoutes({ farRoutes }, requested).resultType)
    }

    @Test
    fun `alternative trains alone don't count as the day's trains`() = runTest {
        val requested = at(2, 0)
        val tomorrow = trip(day.plusDays(1).atTime(6, 0), 35, 111)
        val result = searchRoutes({ if (it.toLocalDate() == day) listOf(night(at(2, 1), 30, 203)) else listOf(tomorrow) }, requested)
        assertEquals(ResultType.DifferentDate, result.resultType)
        assertEquals(listOf(tomorrow), result.routes)
        assertFalse(result.routes.any { it.alternative != null })
    }
}
