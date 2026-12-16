package com.betterrail.widget

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate
import java.time.LocalDateTime

class WidgetScheduleTest {
    private val today = LocalDate.of(2026, 12, 3)

    private fun leg(number: Int, departure: LocalDateTime) = Train(
        trainNumber = number, originStationId = 1, destinationStationId = 2, departureTime = departure, arrivalTime = departure.plusMinutes(30),
        originPlatform = 2, destinationPlatform = 1, stopStations = emptyList(), routeStations = emptyList(), lastStopStationId = 2,
        isLastStopChanged = false, isCancelled = false, originCancelled = false, destinationCancelled = false,
        originPlatformChanged = false, destinationPlatformChanged = false, delay = 0, position = null, carType = null,
    )

    private fun route(number: Int, departure: LocalDateTime, changes: Int = 0, cancelled: Boolean = false, firstLegs: Int = 0): RouteItem {
        val legs = (0..changes).map { leg(if (it == 0) number else firstLegs + number + it, departure.plusMinutes(40L * it)) }
        return RouteItem(departure, legs.last().arrivalTime, legs, delay = 0, isCancelled = cancelled)
    }

    private fun day(date: LocalDate, hours: IntRange, changesEvery: Int = 0) =
        hours.mapIndexed { i, h -> route(100 + h, date.atTime(h, 0), changes = if (changesEvery > 0 && i % changesEvery == 0) 1 else 0) }

    @Test
    fun `fetches today and stops once the large widget is full`() = runTest {
        val requested = mutableListOf<LocalDate>()
        val trains = WidgetScheduleLogic.fetch({ requested += it.toLocalDate(); day(it.toLocalDate(), 5..23) }, today.atTime(5, 30), null)
        assertEquals(listOf(today), requested)
        assertEquals(today.atTime(6, 0), trains.first().departureTime)
        assertTrue(trains.all { it.departureTime > today.atTime(5, 30) })
    }

    @Test
    fun `tops up the evening with tomorrow's first trains`() = runTest {
        val requested = mutableListOf<LocalDate>()
        val trains = WidgetScheduleLogic.fetch({ requested += it.toLocalDate(); day(it.toLocalDate(), 5..23) }, today.atTime(21, 10), null)
        assertEquals(listOf(today, today.plusDays(1)), requested)
        assertEquals(listOf(today.atTime(22, 0), today.atTime(23, 0)), trains.take(2).map { it.departureTime })
        assertEquals(today.plusDays(1).atTime(5, 0), trains[2].departureTime)
    }

    @Test
    fun `skips a day without trains, up to three days ahead`() = runTest {
        val saturday = today.plusDays(1)
        val trains = WidgetScheduleLogic.fetch({ if (it.toLocalDate() == saturday) emptyList() else day(it.toLocalDate(), 5..6) }, today.atTime(23, 30), null)
        assertEquals(today.plusDays(2).atTime(5, 0), trains.first().departureTime)

        val requested = mutableListOf<LocalDate>()
        assertTrue(WidgetScheduleLogic.fetch({ requested += it.toLocalDate(); emptyList() }, today.atTime(12, 0), null).isEmpty())
        assertEquals(4, requested.size)
    }

    @Test
    fun `after midnight the night's trains come from yesterday's service day`() = runTest {
        val requested = mutableListOf<LocalDate>()
        WidgetScheduleLogic.fetch({ requested += it.toLocalDate(); listOf(route(1, today.atTime(1, 15))) + day(it.toLocalDate(), 5..23) }, today.atTime(0, 40), null)
        assertEquals(today.minusDays(1), requested.first())
    }

    @Test
    fun `the change limit drops longer routes before counting`() = runTest {
        val trains = WidgetScheduleLogic.fetch({ day(it.toLocalDate(), 5..23, changesEvery = 2) }, today.atTime(4, 0), maxChanges = 0)
        assertTrue(trains.all { it.changes == 0 })
        assertEquals(0, WidgetScheduleLogic.fetch({ day(it.toLocalDate(), 5..6, changesEvery = 1) }, today.atTime(4, 0), maxChanges = 0).size)
    }

    @Test
    fun `a failed later day keeps today's trains, a failed today fails`() = runTest {
        val trains = WidgetScheduleLogic.fetch(
            { if (it.toLocalDate() == today) day(today, 5..23) else throw java.io.IOException("timeout") },
            today.atTime(21, 10),
            null,
        )
        assertEquals(2, trains.size)
        val failure = runCatching { WidgetScheduleLogic.fetch({ throw java.io.IOException("offline") }, today.atTime(9, 0), null) }
        assertTrue(failure.exceptionOrNull() is java.io.IOException)
    }

    @Test
    fun `cancelled journeys are left out, and journeys sharing a first train both stay`() = runTest {
        val trains = WidgetScheduleLogic.fetch(
            {
                if (it.toLocalDate() != today) emptyList() else listOf(
                    route(1, today.atTime(8, 10), cancelled = true),
                    route(2, today.atTime(8, 25), changes = 1, firstLegs = 100),
                    route(2, today.atTime(8, 25), changes = 1, firstLegs = 200),
                )
            },
            today.atTime(8, 0),
            null,
        )
        assertEquals(listOf(today.atTime(8, 25), today.atTime(8, 25)), trains.map { it.departureTime })
    }

    @Test
    fun `refreshes an old schedule, and an empty one only now and then`() {
        val now = today.atTime(10, 0)
        val train = WidgetTrain(today.atTime(11, 0).toString(), today.atTime(11, 30).toString(), 1, 1, 0)
        assertTrue(WidgetScheduleLogic.needsRefresh(null, now, 0))
        assertFalse(WidgetScheduleLogic.needsRefresh(WidgetRouteSchedule(fetchedAt = 1_000, trains = listOf(train)), now, 1_000 + 10 * 60_000))
        assertTrue(WidgetScheduleLogic.needsRefresh(WidgetRouteSchedule(fetchedAt = 1_000, trains = listOf(train)), now, 1_000 + 61 * 60_000))
        assertFalse(WidgetScheduleLogic.needsRefresh(WidgetRouteSchedule(fetchedAt = 1_000), now, 1_000 + 10 * 60_000))
        assertTrue(WidgetScheduleLogic.needsRefresh(WidgetRouteSchedule(fetchedAt = 1_000), now, 1_000 + 31 * 60_000))
        // Every fetched train has left: fetch now rather than show "loading"
        val departed = WidgetTrain(today.atTime(9, 0).toString(), today.atTime(9, 30).toString(), 1, 1, 0)
        assertTrue(WidgetScheduleLogic.needsRefresh(WidgetRouteSchedule(fetchedAt = 1_000, trains = listOf(departed)), now, 1_000 + 60_000))
        // Fetched "after" now: the clock was set back
        assertTrue(WidgetScheduleLogic.needsRefresh(WidgetRouteSchedule(fetchedAt = 10_000, trains = listOf(train)), now, 1_000))
    }

    @Test
    fun `the status follows the first train's calendar day`() {
        val route = "1" to "2"
        fun train(at: LocalDateTime) = WidgetTrain(at.toString(), at.plusMinutes(30).toString(), 1, 1, 0)
        val now = today.atTime(23, 50)
        val schedule = WidgetRouteSchedule(fetchedAt = 1, trains = listOf(train(today.atTime(23, 0)), train(today.plusDays(1).atTime(0, 20)), train(today.plusDays(1).atTime(6, 0))))
        val status = WidgetStatus.of(route, schedule, now) as WidgetStatus.Trains
        assertEquals(1, status.daysAway)
        assertEquals(1, status.later.size)
        assertEquals(3, (WidgetStatus.of(route, WidgetRouteSchedule(fetchedAt = 1, trains = listOf(train(today.plusDays(3).atTime(6, 0)))), now) as WidgetStatus.Trains).daysAway)
    }

    @Test
    fun `without upcoming trains the status tells loading, failure and no trains apart`() {
        val route = "1" to "2"
        val now = today.atTime(12, 0)
        val departed = WidgetTrain(today.atTime(11, 0).toString(), today.atTime(11, 30).toString(), 1, 1, 0)
        assertEquals(WidgetStatus.Unconfigured, WidgetStatus.of(null, null, now))
        assertEquals(WidgetStatus.Loading("1", "2"), WidgetStatus.of(route, null, now))
        assertEquals(WidgetStatus.Failed("1", "2"), WidgetStatus.of(route, WidgetRouteSchedule(failedAt = 5), now))
        assertEquals(WidgetStatus.NoTrains("1", "2"), WidgetStatus.of(route, WidgetRouteSchedule(fetchedAt = 5), now))
        assertEquals(WidgetStatus.Loading("1", "2"), WidgetStatus.of(route, WidgetRouteSchedule(fetchedAt = 5, trains = listOf(departed)), now))
        assertEquals(WidgetStatus.Failed("1", "2"), WidgetStatus.of(route, WidgetRouteSchedule(fetchedAt = 5, trains = listOf(departed), failedAt = 9), now))
    }

    @Test
    fun `layouts follow the RN size thresholds`() {
        assertEquals(WidgetLayout.Compact, WidgetLayouts.forSize(150f, 150f))
        assertEquals(WidgetLayout.Wide, WidgetLayouts.forSize(300f, 150f))
        assertEquals(WidgetLayout.Wide, WidgetLayouts.forSize(380f, 180f))
        assertEquals(WidgetLayout.Large, WidgetLayouts.forSize(300f, 260f))
        assertEquals(WidgetLayout.Compact, WidgetLayouts.forSize(120f, 300f))
        assertEquals(1, WidgetLayouts.largeRows(200f))
        assertEquals(WidgetLayouts.MAX_LARGE_ROWS, WidgetLayouts.largeRows(900f))
    }
}
