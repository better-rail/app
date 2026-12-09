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
    fun `the finger maps to evenly spaced rows, past the slop above and below the bar`() {
        // 10 rows of 20 px, touch area starting 8 px above the bar
        assertEquals(0, hourIndexAt(y = 0f, slop = 8f, barHeight = 200f, count = 10))
        assertEquals(0, hourIndexAt(y = 27.9f, slop = 8f, barHeight = 200f, count = 10))
        assertEquals(1, hourIndexAt(y = 28f, slop = 8f, barHeight = 200f, count = 10))
        assertEquals(9, hourIndexAt(y = 215f, slop = 8f, barHeight = 200f, count = 10))
        // Dragged far off the bar keeps the edge hours
        assertEquals(0, hourIndexAt(y = -300f, slop = 8f, barHeight = 200f, count = 10))
        assertEquals(9, hourIndexAt(y = 900f, slop = 8f, barHeight = 200f, count = 10))
    }

    @Test
    fun `no rows before the bar is measured`() {
        assertEquals(-1, hourIndexAt(y = 50f, slop = 8f, barHeight = 0f, count = 10))
        assertEquals(-1, hourIndexAt(y = 50f, slop = 8f, barHeight = 200f, count = 0))
    }

    @Test
    fun `the bubble centres on the row and stays inside the container`() {
        // Bar of 10 × 20 px at y 300 in a 1000 px container; a 56 px bubble
        assertEquals(300f + 50f - 28f, bubbleTop(2, 10, barTop = 300f, barHeight = 200f, bubbleHeight = 56f, containerHeight = 1000f))
        // A bar near the top: the first row's bubble would poke above the list
        assertEquals(0f, bubbleTop(0, 10, barTop = 4f, barHeight = 200f, bubbleHeight = 56f, containerHeight = 1000f))
        // And near the bottom
        assertEquals(1000f - 56f, bubbleTop(9, 10, barTop = 790f, barHeight = 200f, bubbleHeight = 56f, containerHeight = 1000f))
    }

    @Test
    fun `labels follow the font scale up to 1_3 and shrink to fit the height`() {
        assertEquals(1f, hourLabelScale(fontScale = 1f, availableHeight = 700f, count = 20), 0.0001f)
        assertEquals(1.3f, hourLabelScale(fontScale = 2f, availableHeight = 2000f, count = 20), 0.0001f)
        // 24 hours in a short landscape list: (316 - 16) / (24 × 17)
        assertEquals(300f / 408f, hourLabelScale(fontScale = 1f, availableHeight = 316f, count = 24), 0.0001f)
        // Not measured yet: no fit
        assertEquals(1.15f, hourLabelScale(fontScale = 1.15f, availableHeight = 0f, count = 24), 0.0001f)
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
}
