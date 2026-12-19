package com.betterrail.data.buses

import com.betterrail.data.prefs.RecentBusLine
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import java.io.File

/**
 * The bus lines' logic over the server's answer for Hadera West (`station-buses.json`, the fixture iOS's `BusLinesTests`
 * reads too): stop 42220 with nine departures, and stop 42221 with one of line 20 six minutes before its next at 42220.
 */
class BusLinesTest {
    // AppModule's Json for the server
    private val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
        encodeDefaults = true
        explicitNulls = false
    }

    // Unit tests run in the app module's directory
    private val fixture = File("src/test/resources/station-buses.json").readText()
    private val buses = json.decodeFromString(StationBuses.serializer(), fixture)

    /** The fixture's window starts at 14:23; 60א leaves at 14:30 */
    private val start = 1_797_596_580_000L
    private val minute = 60_000L

    @Test
    fun `decodes the server's answer`() {
        assertEquals(3100, buses.stationId)
        assertEquals(1797596580000, buses.time)
        assertEquals(listOf("42220", "42221"), buses.stops.map { it.code })
        assertEquals(BusStop("42220", "ת.רכבת חדרה מערב/רציפים", 123, 32.438802, 34.900417), buses.stops[0])
        assertEquals(10, buses.departures.size)
        val first = buses.departures[0]
        assertEquals(
            BusDeparture(
                "18:60א:1", "60א", "קווים", "קידמה/התמדה", "42220", 1797597000000, 1797597000000, live = false,
                routeId = "12240", color = first.color, destinationLat = 32.462767, destinationLon = 35.058217,
            ),
            first,
        )
        // The operator's brand colour, whichever the server picked for it
        assertTrue(buses.departures.all { BusBadge.rgb(it.color) != null })
        // A bus on the road keeps its timetable time; a line the rail API has no timetable time for has none
        val live = buses.departures.single { it.live }
        assertEquals("3:20:2", live.lineId)
        assertEquals(1797597720000, live.time)
        assertEquals(1797597600000, live.scheduledTime)
        assertNull(buses.departures.single { it.line == "63" }.scheduledTime)
    }

    @Test
    fun `decodes an answer without buses, and one without the optional fields`() {
        val empty = json.decodeFromString(StationBuses.serializer(), """{"stationId":3100,"time":5,"stops":[],"departures":[]}""")
        assertEquals(StationBuses(3100, 5), empty)
        val bare = json.decodeFromString(
            StationBuses.serializer(),
            """{"stationId":1,"time":5,"stops":[{"code":"7","name":"","distance":null,"lat":0,"lon":0}],
               "departures":[{"lineId":"a","line":"1","operator":null,"destination":"","stopCode":"7","time":9,"scheduledTime":null,"live":false}]}""",
        )
        assertEquals(BusStop("7"), bare.stops.single())
        assertEquals(BusDeparture("a", "1", stopCode = "7", time = 9), bare.departures.single())
    }

    @Test
    fun `the board lists each line from its nearest stop by departure`() {
        val rows = BusLines.board(buses)
        assertEquals(listOf("60א", "52", "20", "63", "8א", "8", "15", "22"), rows.map { it.line.line })
        assertEquals(listOf(7, 13, 19, 22, 23, 28, 29, 30), rows.map { it.minutes })
        assertTrue(rows.all { it.isCatchable })
        // Line 20 also calls at the farther stop, six minutes before: the same bus isn't listed twice
        val line20 = rows.single { it.line.line == "20" }
        assertEquals("42220", line20.stop?.code)
        assertEquals("אגד", line20.line.operator)
        assertEquals("מתחם אנרג'י", line20.line.destination)
        assertTrue(line20.departure.live)
        assertEquals(listOf(1797598920000), line20.later.map { it.time })
    }

    @Test
    fun `a departure the rider can't walk to in time gets a dimmed row and the next one its own`() {
        // 123 m is a two-minute walk: line 20 now leaves a minute after the train arrives, and again at 14:42
        val moved = buses.departures.filterNot { it.lineId == "3:20:2" && it.stopCode == "42221" } +
            BusDeparture("3:20:2", "20", stopCode = "42220", time = start + minute)
        val rows = BusLines.board(buses.copy(departures = moved)).filter { it.line.id == "3:20:2" }
        assertEquals(listOf(1, 19), rows.map { it.minutes })
        assertEquals(listOf(false, true), rows.map { it.isCatchable })
        assertTrue(rows[0].later.isEmpty())
        assertEquals(1, rows[1].later.size)
    }

    @Test
    fun `a row adds at most two of the line's next departures`() {
        val more = buses.departures + (1..4).map { BusDeparture("18:52:2", "52", stopCode = "42220", time = start + (14 + it) * minute) }
        val row = BusLines.board(buses.copy(departures = more)).single { it.line.line == "52" }
        assertEquals(BusLines.LATER_SHOWN, row.later.size)
    }

    @Test
    fun `falls back to a stop the server didn't list`() {
        val unlisted = buses.copy(stops = buses.stops.filter { it.code != "42220" })
        val line20 = BusLines.board(unlisted).single { it.line.line == "20" }
        assertEquals("42221", line20.line.stopCode)
        assertEquals("42221", line20.stop?.code)
        // A line leaving from a stop the server didn't list has no stop to walk to
        assertNull(BusLines.board(unlisted).first().stop)
    }

    @Test
    fun `walking takes at least a minute, rounded up`() {
        assertEquals(1, BusWalk.minutes(0))
        assertEquals(1, BusWalk.minutes(80))
        assertEquals(2, BusWalk.minutes(81))
        assertEquals(3, BusWalk.minutes(240))
        assertNull(BusStop("1").walkMinutes)
    }

    private fun found(query: String) = BusLines.board(BusLines.search(buses, query)).map { it.line.line }

    @Test
    fun `search finds lines by number, destination or operator`() {
        // A number matches from its start: 8 and 8א, not 18 or 28
        assertEquals(listOf("8א", "8"), found("8"))
        assertEquals(listOf("60א"), found(" 60 "))
        assertEquals(listOf("20", "22"), found("2"))
        assertEquals(listOf("63"), found("חריש"))
        assertEquals(listOf("60א", "52", "63"), found("קווים"))
        assertTrue(found("999").isEmpty())
    }

    @Test
    fun `keeps everything for a blank search, and the stops for any`() {
        assertEquals(buses, BusLines.search(buses, ""))
        assertEquals(buses, BusLines.search(buses, "  "))
        assertEquals(buses.stops, BusLines.search(buses, "999").stops)
    }

    @Test
    fun `reads a badge colour and whether dark text reads on it`() {
        assertEquals(0x1B4F9C, BusBadge.rgb("#1B4F9C"))
        assertEquals(0xffd200, BusBadge.rgb("#ffd200"))
        for (bad in listOf(null, "", "1B4F9C", "#1B4F9", "#1B4F9CFF", "#GGGGGG", "#+1B4F9")) assertNull(BusBadge.rgb(bad))
        assertTrue(BusBadge.isBright(0xFFD200))
        assertTrue(BusBadge.isBright(0xFFFFFF))
        assertFalse(BusBadge.isBright(0x1B4F9C))
        assertFalse(BusBadge.isBright(0x00934C))
        assertFalse(BusBadge.isBright(0x000000))
    }

    @Test
    fun `asks only around the train's arrival`() {
        val now = 1_000_000_000_000
        val minute = 60_000L
        assertEquals(now + 25 * minute, BusLines.askTime(now + 25 * minute, now))
        // A train that just arrived: the server asks from now
        assertEquals(now - 30 * minute, BusLines.askTime(now - 30 * minute, now))
        assertNull(BusLines.askTime(now - 31 * minute, now))
        assertEquals(now + 24 * 60 * minute, BusLines.askTime(now + 24 * 60 * minute, now))
        assertNull(BusLines.askTime(now + 24 * 60 * minute + 1, now))
    }

    @Test
    fun `the summary puts the rider's recent lines first, then the next by time`() {
        val recents = listOf(RecentBusLine("18:63:2", "63"), RecentBusLine("3:99:1", "99"), RecentBusLine("3:20:2", "20"))
        val summary = BusLines.summary(buses, arrival = start, now = start - 60 * minute, recents = recents) as BusSummary.Departures
        assertEquals(8, summary.lines)
        // 20 and 63 first, by time; then the rest by time, six in all
        assertEquals(listOf("20", "63", "60א", "52", "8א", "8"), summary.next.map { it.line })
        assertEquals(listOf(19, 22, 7, 13, 23, 28), summary.next.map { it.minutes })
        assertEquals(
            BusChip("3:20:2", "20", buses.departures.first { it.lineId == "3:20:2" }.color, 1797597720000, minutes = 19, live = true),
            summary.next[0],
        )
    }

    @Test
    fun `the summary leaves out a line's missed departure for its next one`() {
        val moved = buses.departures.filterNot { it.lineId == "3:20:2" && it.stopCode == "42221" } +
            BusDeparture("3:20:2", "20", stopCode = "42220", time = start + minute)
        val summary = BusLines.summary(buses.copy(departures = moved), arrival = start, now = start - 10 * minute) as BusSummary.Departures
        assertEquals(8, summary.lines)
        assertEquals(19, summary.next.single { it.line == "20" }.minutes)
    }

    @Test
    fun `the summary says why there are no buses`() {
        val empty = StationBuses(3100, start)
        fun summary(buses: StationBuses?, aheadMinutes: Long) = BusLines.summary(buses, arrival = start, now = start - aheadMinutes * minute)
        assertEquals(BusSummary.None, summary(empty, 20))
        // Too far ahead for the live times
        assertEquals(BusSummary.Later, summary(empty, 120))
        // Too far ahead to ask at all
        assertEquals(BusSummary.Later, summary(null, 25 * 60))
        // Loading or failed, and long arrived
        assertEquals(BusSummary.Hidden, summary(null, 20))
        assertEquals(BusSummary.Hidden, summary(empty, -31))
    }

    @Test
    fun `remember puts a line first once and keeps the latest`() {
        val rows = BusLines.board(buses)
        var recents = emptyList<RecentBusLine>()
        for (row in rows) recents = BusLines.remember(recents, row.line)
        assertEquals(BusLines.RECENTS_KEPT, recents.size)
        assertEquals("22", recents.first().line)
        recents = BusLines.remember(recents, rows[4].line)
        assertEquals(listOf("8א", "22", "15", "8", "63", "20"), recents.map { it.line })
    }

    @Test
    fun `asks the server for the station's buses from a time, in the app's language`() = runTest {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse.Builder().code(200).body(fixture).build())
            val service = Retrofit.Builder()
                .baseUrl(server.url("/api/v1/"))
                .client(OkHttpClient())
                .addConverterFactory(json.asConverterFactory("application/json".toMediaType()))
                .build()
                .create(BusesService::class.java)

            assertEquals(buses, service.buses(3100, 1797597000000, "he"))
            val request = server.takeRequest()
            assertEquals("/api/v1/stations/3100/buses", request.url.encodedPath)
            assertEquals("1797597000000", request.url.queryParameter("time"))
            assertEquals("he", request.url.queryParameter("locale"))
        } finally {
            server.close()
        }
    }
}
