package com.betterrail.data.buses

import com.betterrail.data.prefs.FavoriteBusLine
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
    fun `a row holds every later departure of its line from the stop`() {
        val more = buses.departures + (1..4).map { BusDeparture("18:52:2", "52", stopCode = "42220", time = start + (14 + it) * minute) }
        val row = BusLines.board(buses.copy(departures = more)).single { it.line.line == "52" }
        assertEquals(4, row.later.size)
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

    @Test
    fun `reads a badge colour and the text that reads on it`() {
        assertEquals(0x1B4F9C, BusBadge.rgb("#1B4F9C"))
        assertEquals(0xffd200, BusBadge.rgb("#ffd200"))
        for (bad in listOf(null, "", "1B4F9C", "#1B4F9", "#1B4F9CFF", "#GGGGGG", "#+1B4F9")) assertNull(BusBadge.rgb(bad))
        // A pale colour keeps black text, as it is
        assertEquals(BusBadge.Fill(0xFFD200, darkText = true), BusBadge.fill(0xFFD200))
        assertEquals(BusBadge.Fill(0xFFFFFF, darkText = true), BusBadge.fill(0xFFFFFF))
        // A dark one already reads with white
        assertEquals(BusBadge.Fill(0x1B4F9C, darkText = false), BusBadge.fill(0x1B4F9C))
        assertEquals(BusBadge.Fill(0x000000, darkText = false), BusBadge.fill(0x000000))
        // A mid green is deepened until white reads on it at 4.5:1
        val green = BusBadge.fill(0x00B050)
        assertFalse(green.darkText)
        assertTrue(green.rgb != 0x00B050)
        assertTrue(contrastWithWhite(green.rgb) >= 4.5)
    }

    private fun contrastWithWhite(rgb: Int): Double {
        fun linear(c: Int) = (c / 255.0).let { if (it <= 0.04045) it / 12.92 else Math.pow((it + 0.055) / 1.055, 2.4) }
        val l = 0.2126 * linear((rgb shr 16) and 0xFF) + 0.7152 * linear((rgb shr 8) and 0xFF) + 0.0722 * linear(rgb and 0xFF)
        return 1.05 / (l + 0.05)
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
    fun `the summary shows only the starred lines, by time`() {
        val favorites = listOf(FavoriteBusLine("18:63:2", "63"), FavoriteBusLine("3:99:1", "99"), FavoriteBusLine("3:20:2", "20"))
        val summary = BusLines.summary(buses, arrival = start, now = start - 60 * minute, favorites = favorites) as BusSummary.Departures
        // 99 doesn't leave in the hour, and keeps its row saying so
        assertEquals(3, summary.favorites)
        assertEquals(listOf("20", "63"), summary.next.map { it.line.line })
        assertEquals(listOf("99"), summary.quiet.map { it.line })
        assertEquals(listOf(19, 22), summary.next.map { it.minutes })
        assertTrue(summary.next.all { it.isCatchable })
        assertTrue(summary.next[0].departure.live)
        assertEquals(BusSummary.Departures(emptyList(), 0), BusLines.summary(buses, arrival = start, now = start))
    }

    @Test
    fun `the summary shows a starred line's next departure the rider makes, else the one they don't`() {
        val moved = buses.departures.filterNot { it.lineId == "3:20:2" && it.stopCode == "42221" } +
            BusDeparture("3:20:2", "20", stopCode = "42220", time = start + minute)
        val starred = listOf(FavoriteBusLine("3:20:2", "20"))
        val summary = BusLines.summary(buses.copy(departures = moved), arrival = start, now = start - 10 * minute, favorites = starred) as BusSummary.Departures
        assertEquals(listOf(19), summary.next.map { it.minutes })
        // Only the missed one left
        val missedOnly = moved.filterNot { it.lineId == "3:20:2" && it.time != start + minute }
        val onlyMissed = BusLines.summary(buses.copy(departures = missedOnly), arrival = start, now = start - 10 * minute, favorites = starred) as BusSummary.Departures
        assertEquals(listOf(false), onlyMissed.next.map { it.isCatchable })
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
        // Long arrived
        assertEquals(BusSummary.Hidden, summary(empty, -31))
    }

    @Test
    fun `the summary holds the section's place while it loads, and says when it can't`() {
        val starred = listOf(FavoriteBusLine("3:20:2", "20"), FavoriteBusLine("3:99:1", "99"))
        assertEquals(BusSummary.Loading(2), BusLines.summary(null, arrival = start, now = start - 20 * minute, favorites = starred))
        assertEquals(BusSummary.Loading(0), BusLines.summary(null, arrival = start, now = start - 20 * minute))
        assertEquals(BusSummary.Unavailable, BusLines.summary(null, arrival = start, now = start - 20 * minute, failed = true))
        // No bus at all in the hour: each starred line still has its row
        val none = BusLines.summary(StationBuses(3100, start), arrival = start, now = start - 20 * minute, favorites = starred)
        assertEquals(BusSummary.Departures(emptyList(), 2, starred), none)
    }

    @Test
    fun `a destination loses its drop-off suffix, in every language`() {
        assertEquals("Tel Aviv Savidor Train Station", BusLines.destination("Tel Aviv Savidor Train Station/Alight"))
        assertEquals("TA University", BusLines.destination("TA University /Disembark"))
        listOf("Drop-Off", "Drop-off", "Dropoff", "Drop Off").forEach {
            assertEquals("Cemetery Terminal", BusLines.destination("Cemetery Terminal/$it"))
        }
        assertEquals("מסוף אוניברסיטת ת\"א", BusLines.destination("מסוף אוניברסיטת ת\"א/הורדה"))
        assertEquals("محطة طرفية ريدينغ", BusLines.destination("محطة طرفية ريدينغ/نزول"))
        assertEquals("مجمع اور يهودا", BusLines.destination("مجمع اور يهودا /تنزيل"))
        // A street after the slash, a Metronit stop, and a name that's only the suffix stay
        assertEquals("Leonardo De Vinci/Kaplan", BusLines.destination("Leonardo De Vinci/Kaplan"))
        assertEquals("Haifa Center/Metronit Alight", BusLines.destination("Haifa Center/Metronit Alight"))
        assertEquals("/הורדה", BusLines.destination("/הורדה"))
    }

    @Test
    fun `toggle stars a line once and unstars it`() {
        val rows = BusLines.board(buses)
        var favorites = BusLines.toggle(emptyList(), rows[0].line)
        favorites = BusLines.toggle(favorites, rows[1].line)
        assertEquals(listOf("60א", "52"), favorites.map { it.line })
        // Named for its row while it doesn't leave
        assertEquals(rows[1].line.destination, favorites[1].destination)
        assertEquals(rows[1].line.color, favorites[1].color)
        favorites = BusLines.toggle(favorites, rows[0].line)
        assertEquals(listOf("52"), favorites.map { it.line })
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
