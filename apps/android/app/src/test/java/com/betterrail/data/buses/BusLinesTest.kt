package com.betterrail.data.buses

import com.betterrail.data.prefs.SavedBusLine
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

    private val line20 = SavedBusLine("3:20:2", "20", "מתחם אנרג'י")
    private val line60 = SavedBusLine("18:60א:1", "60א", "קידמה/התמדה")
    private val line99 = SavedBusLine("3:99:1", "99", "חיפה")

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
    fun `groups each stop's departures into lines, by first departure`() {
        val sections = BusLines.stopSections(buses)
        assertEquals(listOf("42220", "42221"), sections.map { it.stop.code })
        assertEquals(listOf("60א", "52", "20", "63", "8א", "8", "15", "22"), sections[0].lines.map { it.line })

        val twenty = sections[0].lines[2]
        assertEquals("3:20:2", twenty.id)
        assertEquals("אגד", twenty.operator)
        assertEquals("מתחם אנרג'י", twenty.destination)
        assertEquals("42220", twenty.stopCode)
        // Only this stop's departures of the line
        assertEquals(listOf(1797597720000, 1797598920000), twenty.departures.map { it.time })

        assertEquals(listOf("20"), sections[1].lines.map { it.line })
        assertEquals(listOf(1797597360000), sections[1].lines[0].departures.map { it.time })
    }

    @Test
    fun `skips a stop without departures`() {
        val quiet = buses.copy(departures = buses.departures.filter { it.stopCode == "42220" })
        assertEquals(listOf("42220"), BusLines.stopSections(quiet).map { it.stop.code })
        assertTrue(BusLines.stopSections(buses.copy(departures = emptyList())).isEmpty())
    }

    @Test
    fun `lists the rider's lines by next departure, each from its nearest stop`() {
        val mine = BusLines.myLines(buses, listOf(line20, line99, line60))
        assertEquals(listOf("60א", "20", "99"), mine.map { it.line })

        // Line 20 also calls at the farther stop, six minutes before: the same bus isn't counted twice
        assertEquals("42220", mine[1].stopCode)
        assertEquals(listOf(1797597720000, 1797598920000), mine[1].departures.map { it.time })
        assertEquals("אגד", mine[1].operator)

        // A line that isn't running is listed as it was saved
        assertEquals(BusLine("3:99:1", "99", null, "חיפה", "", emptyList()), mine[2])
        // The badge takes the operator's colour from the line's departures; a line that isn't running has none
        assertEquals(buses.departures.first { it.lineId == "3:20:2" }.color, mine[1].color)
        assertNull(mine[2].color)
    }

    @Test
    fun `falls back to a stop the server didn't list`() {
        val unlisted = buses.copy(stops = buses.stops.filter { it.code != "42220" })
        val mine = BusLines.myLines(unlisted, listOf(line60, line20))
        assertEquals(listOf("42220", "42221"), mine.map { it.stopCode })
        assertEquals(listOf(1797597360000), mine[1].departures.map { it.time })
    }

    @Test
    fun `keeps the saved order of lines leaving the same minute`() {
        val line52 = SavedBusLine("18:52:2", "52", "")
        // 52 now leaves with the 20, at 14:42
        val tied = buses.copy(departures = buses.departures.map { if (it.lineId == line52.id) it.copy(time = 1797597720000) else it })
        assertEquals(listOf("20", "52"), BusLines.myLines(tied, listOf(line20, line52)).map { it.line })
        assertEquals(listOf("52", "20"), BusLines.myLines(tied, listOf(line52, line20)).map { it.line })
    }

    @Test
    fun `keeps the saved order among lines that aren't running`() {
        val none = buses.copy(departures = emptyList())
        assertEquals(listOf("20", "99", "60א"), BusLines.myLines(none, listOf(line20, line99, line60)).map { it.line })
        assertTrue(BusLines.myLines(buses, emptyList()).isEmpty())
    }

    private fun found(query: String) = BusLines.stopSections(BusLines.search(buses, query)).flatMap { section -> section.lines.map { it.line } }

    @Test
    fun `searches by the start of the line number`() {
        assertEquals(listOf("8א", "8"), found("8"))
        assertEquals(listOf("60א"), found(" 60 "))
        // Line 20 at both of the station's stops
        assertEquals(listOf("20", "22", "20"), found("2"))
        assertTrue(found("999").isEmpty())
    }

    @Test
    fun `searches by destination and operator`() {
        assertEquals(listOf("63"), found("חריש"))
        assertEquals(listOf("60א", "52", "63"), found("קווים"))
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
    fun `toggles a line in and out of the rider's lines`() {
        val twenty = BusLines.stopSections(buses)[0].lines[2]
        assertEquals(listOf(line60, line20), BusLines.toggle(listOf(line60), twenty))
        assertEquals(listOf(line60), BusLines.toggle(listOf(line20, line60), twenty))
        assertEquals(listOf(line20), BusLines.toggle(emptyList(), twenty))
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
    fun `shows nothing in route details without an answer, or without any departure`() {
        assertEquals(InlineBuses.Hidden, BusLines.inline(null, emptyList()))
        assertEquals(InlineBuses.Hidden, BusLines.inline(null, listOf(line20)))
        val none = buses.copy(departures = emptyList())
        assertEquals(InlineBuses.Hidden, BusLines.inline(none, emptyList()))
        // No times that far ahead isn't "no departures for your lines"
        assertEquals(InlineBuses.Hidden, BusLines.inline(none, listOf(line20)))
    }

    @Test
    fun `asks the rider to choose lines rather than listing them all`() {
        assertEquals(InlineBuses.Prompt, BusLines.inline(buses, emptyList()))
    }

    @Test
    fun `shows the rider's lines with their next departure`() {
        assertEquals(
            InlineBuses.Lines(
                listOf(
                    BusChip("18:60א:1", "60א", 1797597000000, live = false, color = buses.departures[0].color),
                    // From the nearest stop, with that departure's own prediction
                    BusChip("3:20:2", "20", 1797597720000, live = true, color = buses.departures.first { it.lineId == "3:20:2" }.color),
                ),
            ),
            BusLines.inline(buses, listOf(line20, line99, line60)),
        )
    }

    @Test
    fun `says when none of the rider's lines leaves in the window`() {
        assertEquals(InlineBuses.NoDepartures, BusLines.inline(buses, listOf(line99)))
        val without20 = buses.copy(departures = buses.departures.filter { it.lineId != line20.id })
        assertEquals(InlineBuses.NoDepartures, BusLines.inline(without20, listOf(line20)))
    }

    @Test
    fun `shows at most six of the rider's lines`() {
        val all = BusLines.stopSections(buses)[0].lines.map { SavedBusLine(it.id, it.line, it.destination) }
        assertEquals(8, all.size)
        val shown = BusLines.inline(buses, all) as InlineBuses.Lines
        assertEquals(listOf("60א", "52", "20", "63", "8א", "8"), shown.chips.map { it.line })
        assertFalse(shown.chips.any { it.line == "22" })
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
