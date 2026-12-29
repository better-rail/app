package com.betterrail.data.history

import com.betterrail.data.cache.QueryClient
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import retrofit2.Response
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime

class TrainHistoryTest {
    private val key = TrainHistoryKey(3700, 2100, LocalDateTime.parse("2026-12-29T07:49:00"), LocalDateTime.parse("2026-12-29T09:08:00"))

    private fun history(vararg delays: Int?) = TrainHistory(1, "08:51", delays.map { HistoryDay("2026-12-29", it) })

    private suspend fun ask(service: TrainHistoryService) =
        TrainHistoryRepository(service, QueryClient()).history(key).first { it.data != null || (it.error != null && !it.isFetching) }

    @Test
    fun `reads the server's days`() {
        val body = """{"schemaVersion":1,"arrivalTime":"08:51","days":[{"date":"2026-12-24","delayMinutes":null,"cancelled":false},
            {"date":"2026-12-27","delayMinutes":null,"cancelled":true},{"date":"2026-12-28","delayMinutes":4,"cancelled":false},
            {"date":"2026-12-29","delayMinutes":5,"cancelled":false}]}"""
        val history = Json.decodeFromString<TrainHistory>(body)
        assertEquals(LocalTime.of(8, 51), history.arrival)
        assertEquals(LocalDate.of(2026, 12, 24), history.days.first().day)
        // Four minutes is on time and five is late; what isn't known is neither
        assertEquals(listOf(DayOutcome.Unknown, DayOutcome.Cancelled, DayOutcome.OnTime, DayOutcome.Late), history.days.map { it.outcome })
        assertEquals(3, history.counted)
    }

    @Test
    fun `the usual delay is the middle day's`() {
        assertEquals(5, history(18, null, 2, 5).usualDelay)
        assertEquals(2, history(18, 2).usualDelay)
        assertNull(history(null, null).usualDelay)
    }

    @Test
    fun `a train cancelled every time has no usual delay`() {
        fun history(vararg days: Pair<Int?, Boolean>) = TrainHistory(1, "08:51", days.map { (delay, cancelled) -> HistoryDay("2026-12-29", delay, cancelled) })
        val cancelled = history(null to false, null to true, null to true)
        assertEquals(true, cancelled.onlyCancelled)
        assertNull(cancelled.usualDelay)
        assertEquals(2, cancelled.counted)
        assertEquals(false, history(null to true, 3 to false).onlyCancelled)
        // Days nothing is known of aren't cancelled
        assertEquals(false, history(null to false, null to false).onlyCancelled)
    }

    @Test
    fun `asks for the train by its stations and times`() = runBlocking {
        var asked = emptyList<Any>()
        val state = ask { from, to, departure, arrival ->
            asked = listOf(from, to, departure, arrival)
            Response.success(history(0))
        }
        assertEquals(listOf<Any>(3700, 2100, "2026-12-29T07:49", "2026-12-29T09:08"), asked)
        assertEquals(history(0), state.data)
    }

    @Test
    fun `a server without histories has none, and a failure isn't one`() = runBlocking {
        val none = TrainHistory(schemaVersion = 1)
        assertEquals(none, ask { _, _, _, _ -> Response.error(404, "".toResponseBody()) }.data)
        assertEquals(none, ask { _, _, _, _ -> Response.success(history(0).copy(schemaVersion = 2)) }.data)
        assertNotNull(ask { _, _, _, _ -> Response.error(500, "".toResponseBody()) }.error)
    }

    @Test
    fun `the made-up days have every state the sheet draws`() {
        val outcomes = (0L..4L).flatMap { simulatedTrainHistory(key.copy(departure = key.departure.plusMinutes(it))).days }.map { it.outcome }
        assertEquals(DayOutcome.entries.toSet(), outcomes.toSet())
    }
}
