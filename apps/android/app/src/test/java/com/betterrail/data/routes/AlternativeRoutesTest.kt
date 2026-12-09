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
    fun `merging keeps the asked train first on a tie and the same list when there's nothing to add`() {
        val askedRoutes = listOf(trip(at(0, 5), 35, 101), trip(at(4, 1), 35, 105))
        assertTrue(mergeAlternativeRoutes(askedRoutes, emptyList()) === askedRoutes)
        val tie = night(at(4, 1), 30, 207)
        assertEquals(listOf(101, 105, 207), mergeAlternativeRoutes(askedRoutes, listOf(tie)).map { it.trainNumbers.single() })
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
    fun `alternative trains alone don't count as the day's trains`() = runTest {
        val requested = at(2, 0)
        val tomorrow = trip(day.plusDays(1).atTime(6, 0), 35, 111)
        val result = searchRoutes({ if (it.toLocalDate() == day) listOf(night(at(2, 1), 30, 203)) else listOf(tomorrow) }, requested)
        assertEquals(ResultType.DifferentDate, result.resultType)
        assertEquals(listOf(tomorrow), result.routes)
        assertFalse(result.routes.any { it.alternative != null })
    }
}
