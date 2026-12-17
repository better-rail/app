package com.betterrail.ui.routelist

import com.betterrail.data.routes.AlternativeStations
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.RouteListItem
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.groupAlternativeRoutes
import com.betterrail.data.routes.scrollAnchor
import com.betterrail.ui.routelist.RowKind.DateHeader
import com.betterrail.ui.routelist.RowKind.Other
import com.betterrail.ui.routelist.RowKind.Route
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime

class HourIndexLogicTest {

    @Test
    fun `dragging the thumb to a fraction scrolls the list back to that fraction`() {
        // 40 rows of 300 px, a 2000 px viewport, 100 px of padding: 10100 px of range
        val geometry = ScrollGeometry.of(rowCount = 40, averageRow = 300f, viewport = 2000, padding = 100)!!
        assertEquals(10100f, geometry.range, 0f)
        for (f in listOf(0f, 0.137f, 0.5f, 0.99f, 1f)) {
            val (index, offset) = geometry.position(f)
            assertEquals(f, geometry.fraction(index, offset), 0.0001f)
        }
        // Past the ends holds at the first and last reachable rows
        assertEquals(0 to 0, geometry.position(-1f))
        assertEquals(geometry.position(1f), geometry.position(3f))
    }

    @Test
    fun `a list shorter than its viewport has no range to divide`() {
        assertEquals(1f, ScrollGeometry.of(rowCount = 3, averageRow = 300f, viewport = 2000, padding = 0)!!.range, 0f)
        assertEquals(null, ScrollGeometry.of(rowCount = 0, averageRow = 300f, viewport = 2000, padding = 0))
    }

    @Test
    fun `a row under a later day's pinned header doesn't count as the top`() {
        // Viewport starts at -44 (content padding); a 110 px pinned header covers -44..66.
        // The jump put the 8:06 row (index 12) right below it; the 7:50 row above it peeks out from under the header.
        val rows = listOf(
            VisibleRow(index = 8, offset = -44, size = 110, kind = DateHeader),
            VisibleRow(index = 11, offset = -264, size = 330, kind = Route),
            VisibleRow(index = 12, offset = 66, size = 330, kind = Route),
            VisibleRow(index = 13, offset = 396, size = 330, kind = Route),
        )
        assertEquals(12, topRouteIndex(rows, viewportStart = -44, viewportEnd = 2000))
    }

    @Test
    fun `a row needs at least half of itself visible`() {
        val half = listOf(
            VisibleRow(3, offset = -150, size = 300, kind = Route),
            VisibleRow(4, offset = 150, size = 300, kind = Route),
        )
        assertEquals(3, topRouteIndex(half, viewportStart = 0, viewportEnd = 2000))
        val lessThanHalf = listOf(
            VisibleRow(3, offset = -151, size = 300, kind = Route),
            VisibleRow(4, offset = 149, size = 300, kind = Route),
        )
        assertEquals(4, topRouteIndex(lessThanHalf, viewportStart = 0, viewportEnd = 2000))
    }

    @Test
    fun `today's header scrolls with the rows and hides nothing`() {
        val rows = listOf(
            VisibleRow(0, offset = 0, size = 110, kind = DateHeader),
            VisibleRow(1, offset = 110, size = 330, kind = Route),
        )
        assertEquals(1, topRouteIndex(rows, viewportStart = -44, viewportEnd = 2000))
    }

    @Test
    fun `a header pushed up by the next day's header only covers what it still overlaps`() {
        // Today's last row is mostly visible above tomorrow's header, which pushes today's pinned header out
        val rows = listOf(
            VisibleRow(20, offset = -90, size = 110, kind = DateHeader),
            VisibleRow(29, offset = -100, size = 330, kind = Route),
            VisibleRow(30, offset = 230, size = 110, kind = DateHeader),
            VisibleRow(31, offset = 340, size = 330, kind = Route),
        )
        // Row 29 shows 0..230 minus 0..20 under the old header: 210 of 330
        assertEquals(29, topRouteIndex(rows, viewportStart = 0, viewportEnd = 2000))
    }

    @Test
    fun `no route on screen gives -1`() {
        assertEquals(-1, topRouteIndex(emptyList(), viewportStart = 0, viewportEnd = 2000))
        assertEquals(-1, topRouteIndex(listOf(VisibleRow(40, offset = 0, size = 200, kind = Other)), viewportStart = 0, viewportEnd = 2000))
    }

    private fun route(number: Int, departure: LocalDateTime, alternative: AlternativeStations? = null) = RouteListItem.Route(
        RouteItem(
            departureTime = departure,
            arrivalTime = departure.plusMinutes(30),
            trains = listOf(
                Train(
                    trainNumber = number, originStationId = 3100, destinationStationId = 4600, departureTime = departure,
                    arrivalTime = departure.plusMinutes(30), originPlatform = 1, destinationPlatform = 1, stopStations = emptyList(),
                    routeStations = emptyList(), lastStopStationId = null, isLastStopChanged = false, isCancelled = false,
                    originCancelled = false, destinationCancelled = false, originPlatformChanged = false,
                    destinationPlatformChanged = false, delay = 0, position = null, carType = null,
                ),
            ),
            delay = 0,
            isCancelled = false,
            alternative = alternative,
        ),
    )

    @Test
    fun `another station's night trains get their hours, and a jump to a run's first train shows its header`() {
        val day = LocalDate.of(2026, 12, 9)
        val savidor = AlternativeStations("3100", "3700")
        val data = groupAlternativeRoutes(
            listOf(
                RouteListItem.DateHeader(day),
                route(101, day.atTime(0, 5)),
                route(201, day.atTime(1, 1), savidor),
                route(203, day.atTime(2, 1), savidor),
                route(105, day.atTime(4, 1)),
            ),
        )
        // 0 date, 1 00:05, 2 run header, 3 01:01, 4 02:01, 5 04:01
        val entries = buildHourIndexEntries(data, day)
        assertEquals(listOf(HourIndexEntry(0, 1), HourIndexEntry(1, 3), HourIndexEntry(2, 4), HourIndexEntry(4, 5)), entries)
        assertEquals(listOf(0, 2, 4, 5), entries.map { scrollAnchor(data, it.index) })
    }

    @Test
    fun `a route listed after the run it rides doesn't give its hour a second entry`() {
        val day = LocalDate.of(2026, 12, 9)
        val savidor = AlternativeStations("3100", "3700")
        val data = groupAlternativeRoutes(
            listOf(
                RouteListItem.DateHeader(day),
                route(205, day.atTime(3, 1), savidor),
                route(207, day.atTime(4, 1), savidor),
                // Leaves at 03:01 on the run's trains and follows it
                route(205, day.atTime(3, 1)),
                route(107, day.atTime(4, 55)),
            ),
        )
        assertEquals(listOf(HourIndexEntry(3, 2), HourIndexEntry(4, 3)), buildHourIndexEntries(data, day))
    }
}
