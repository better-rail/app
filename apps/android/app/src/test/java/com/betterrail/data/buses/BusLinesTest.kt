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
    fun `the sheet lists each stop's lines by departure, nearest stop first`() {
        val sections = BusLines.stopSections(buses)
        assertEquals(listOf("42220", "42221"), sections.map { it.stop.code })
        assertEquals(listOf("60א", "52", "20", "63", "8א", "8", "15", "22"), sections[0].rows.map { it.line.line })
        assertEquals(listOf(7, 13, 19, 22, 23, 28, 29, 30), sections[0].rows.map { it.minutes })
        assertTrue(sections.flatMap { it.rows }.all { it.isCatchable })
        val line20 = sections[0].rows.single { it.line.line == "20" }
        assertEquals("42220", line20.stop?.code)
        assertEquals("אגד", line20.line.operator)
        assertEquals("מתחם אנרג'י", line20.line.destination)
        assertTrue(line20.departure.live)
        assertEquals(listOf(1797598920000), line20.later.map { it.time })
        // Line 20 also calls at the farther stop, which lists it with its own time
        assertEquals(listOf("20"), sections[1].rows.map { it.line.line })
        assertEquals(listOf(13), sections[1].rows.map { it.minutes })
    }

    @Test
    fun `a search finds lines by number, destination and operator`() {
        fun lines(query: String) = BusLines.stopSections(buses, query).map { section -> section.rows.map { it.line.line } }
        // The number from its start: 8 isn't 18 or 28. A stop without a match goes
        assertEquals(listOf(listOf("8א", "8")), lines("8"))
        assertEquals(listOf(listOf("20"), listOf("20")), lines(" 20 "))
        assertEquals(emptyList<List<String>>(), lines("0"))
        assertEquals(listOf(listOf("63")), lines("חריש"))
        assertEquals(listOf(listOf("60א", "52", "63")), lines("קווים"))
        // The drop-off suffix isn't shown on a destination, so only the stop named with it is found
        assertEquals(listOf(listOf("20")), lines("הורדה"))
        // A stop by its name or its whole code, with all its lines
        assertEquals(8, lines("רציפים").first().size)
        assertEquals(listOf(listOf("20")), lines("42221"))
        assertEquals(emptyList<List<String>>(), lines("4222"))
        assertEquals(lines(""), lines("  "))
        // In another language, still by its Hebrew name
        val translated = buses.copy(stops = listOf(buses.stops[0], buses.stops[1].copy(name = "Abba Hillel", hebrewName = "אבא הלל")))
        for (query in listOf("אבא הלל", "abba")) {
            assertEquals(listOf("42221"), BusLines.stopSections(translated, query).map { it.stop.code })
        }
    }

    @Test
    fun `the sheet keeps far stops behind a button, but not light rail`() {
        fun codes(near: Int, far: Int, lightRail: Boolean = false, query: String = ""): List<List<String>> {
            val stops = listOf(buses.stops[0].copy(distance = near), buses.stops[1].copy(distance = far, lightRail = lightRail))
            val list = BusLines.stopList(buses.copy(stops = stops), query)
            return listOf(list.near, list.more).map { sections -> sections.map { it.stop.code } }
        }
        val all = listOf(listOf("42220", "42221"), emptyList())
        assertEquals(all, codes(near = 123, far = 300))
        assertEquals(listOf(listOf("42220"), listOf("42221")), codes(near = 123, far = 432))
        assertEquals(all, codes(near = 123, far = 432, lightRail = true))
        // A search looks through all of them, and with nothing near they're all listed
        assertEquals(all, codes(near = 123, far = 432, query = "20"))
        assertEquals(all, codes(near = 400, far = 432))
    }

    @Test
    fun `a row starts at the first departure the rider can walk to`() {
        // 123 m is a two-minute walk: line 20 now also leaves a minute after the train arrives
        val more = buses.departures + BusDeparture("3:20:2", "20", stopCode = "42220", time = start + minute)
        val row = BusLines.stopSections(buses.copy(departures = more))[0].rows.single { it.line.id == "3:20:2" }
        assertEquals(19, row.minutes)
        assertTrue(row.isCatchable)
        assertEquals(1, row.later.size)
        // Only the missed one left: it still shows
        val missedOnly = more.filterNot { it.lineId == "3:20:2" && it.time != start + minute }
        val missed = BusLines.stopSections(buses.copy(departures = missedOnly))[0].rows.single { it.line.id == "3:20:2" }
        assertEquals(1, missed.minutes)
        assertFalse(missed.isCatchable)
    }

    @Test
    fun `a row is named for the departure it shows`() {
        // A short trip of line 20 the rider can't make
        val short = BusDeparture("3:20:2", "20", destination = "קיצור", stopCode = "42220", time = start + minute)
        val more = buses.copy(departures = buses.departures + short)
        val row = BusLines.stopSections(more)[0].rows.single { it.line.id == "3:20:2" }
        assertEquals("מתחם אנרג'י", row.line.destination)
        assertEquals("אגד", row.line.operator)
        assertTrue(BusLines.stopSections(more, "קיצור").isEmpty())
    }

    @Test
    fun `a row keeps its id as its departures move and pass`() {
        fun ids(departures: List<BusDeparture>) = BusLines.stopSections(buses.copy(departures = departures))
            .flatMap { it.rows }.filter { it.line.id == "3:20:2" }.map { it.id }
        val before = ids(buses.departures)
        assertEquals(2, before.toSet().size)
        assertEquals(before, ids(buses.departures.map { if (it.live) it.copy(time = it.time + minute) else it }))
        assertEquals(before, ids(buses.departures.filterNot { it.live }))
    }

    @Test
    fun `a stop the server didn't list comes last, known by its code`() {
        val unlisted = buses.copy(stops = buses.stops.filter { it.code != "42220" })
        val sections = BusLines.stopSections(unlisted)
        assertEquals(listOf("42221", "42220"), sections.map { it.stop.code })
        assertEquals(BusStop("42220"), sections[1].stop)
        assertEquals(8, sections[1].rows.size)
        assertTrue(sections[1].rows.all { it.stop == null })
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
        assertEquals(now + 6 * 60 * minute, BusLines.askTime(now + 6 * 60 * minute, now))
        assertNull(BusLines.askTime(now + 6 * 60 * minute + 1, now))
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
        assertEquals(BusSummary.Later, summary(null, 7 * 60))
        // Long arrived
        assertEquals(BusSummary.Hidden, summary(empty, -31))
    }

    @Test
    fun `the summary holds the section's place while it loads, and says when it can't`() {
        val starred = listOf(FavoriteBusLine("3:20:2", "20"), FavoriteBusLine("3:99:1", "99"))
        assertEquals(BusSummary.Loading(2), BusLines.summary(null, arrival = start, now = start - 20 * minute, favorites = starred))
        assertEquals(BusSummary.Loading(0), BusLines.summary(null, arrival = start, now = start - 20 * minute))
        assertEquals(BusSummary.Unavailable, BusLines.summary(null, arrival = start, now = start - 20 * minute, failed = true))
        // No bus at all in the hour: one answer for the station, not a row per starred line
        val none = BusLines.summary(StationBuses(3100, start), arrival = start, now = start - 20 * minute, favorites = starred)
        assertEquals(BusSummary.None, none)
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
        val rows = BusLines.stopSections(buses)[0].rows
        var favorites = BusLines.toggle(emptyList(), rows[0], buses)
        favorites = BusLines.toggle(favorites, rows[1], buses)
        assertEquals(listOf("60א", "52"), favorites.map { it.line })
        // Named for its row while it doesn't leave
        assertEquals(rows[1].line.destination, favorites[1].destination)
        assertEquals(rows[1].line.color, favorites[1].color)
        favorites = BusLines.toggle(favorites, rows[0], buses)
        assertEquals(listOf("52"), favorites.map { it.line })
    }

    /** Line 20's rows at the near stop, 42220 (in 19 minutes), and the far one, 42221 (in 13) */
    private val line20 = BusLines.stopSections(buses).flatMap { it.rows }.filter { it.line.id == "3:20:2" }
    private val near = line20.single { it.line.stopCode == "42220" }
    private val far = line20.single { it.line.stopCode == "42221" }

    private fun departures(buses: StationBuses, favorites: List<FavoriteBusLine>) =
        BusLines.summary(buses, arrival = start, now = start, favorites = favorites) as BusSummary.Departures

    @Test
    fun `a line is starred at one stop, and shows that stop's time`() {
        val atFar = BusLines.toggle(emptyList(), far, buses)
        assertEquals(setOf(far.id), BusLines.starredRows(atFar, buses))
        assertEquals(listOf(far), departures(buses, atFar).next)
        val atNear = BusLines.toggle(emptyList(), near, buses)
        assertEquals(setOf(near.id), BusLines.starredRows(atNear, buses))
        assertEquals(listOf(near), departures(buses, atNear).next)
        // Not at its stop in the hour: quiet, rather than the other stop's time
        val gone = buses.copy(departures = buses.departures.filterNot { it.stopCode == "42221" })
        assertEquals(BusSummary.Departures(emptyList(), 1, atFar), departures(gone, atFar))
    }

    @Test
    fun `a line starred at two stops has a row for each, that names its stop`() {
        val both = BusLines.toggle(BusLines.toggle(emptyList(), near, buses), far, buses)
        assertEquals(listOf(near.stop?.name, far.stop?.name), both.map { it.stopName })
        val summary = departures(buses, both)
        assertEquals(listOf(far, near), summary.next)
        assertEquals(setOf("3:20:2"), BusLines.linesAtSeveralStops(summary.next, summary.quiet))
        assertEquals(setOf("3:20:2"), BusLines.linesAtSeveralStops(listOf(near), both.takeLast(1)))
        assertEquals(emptySet<String>(), BusLines.linesAtSeveralStops(listOf(near), emptyList()))
        // One star goes, the other stays
        assertEquals(listOf("42221"), BusLines.toggle(both, near, buses).map { it.stopCode })
    }

    @Test
    fun `a line starred before stops were kept is starred at the nearest`() {
        val old = listOf(
            json.decodeFromString(FavoriteBusLine.serializer(), """{"id":"3:99:1","line":"99"}"""),
            json.decodeFromString(FavoriteBusLine.serializer(), """{"id":"3:20:2","line":"20"}"""),
        )
        assertTrue(near.id in BusLines.starredRows(old, buses))
        assertFalse(far.id in BusLines.starredRows(old, buses))
        assertEquals(listOf(near), departures(buses, old).next)
        assertEquals(old.take(1), BusLines.toggle(old, near, buses))
        // Starring it at the other stop keeps the first star where it was
        val both = BusLines.toggle(old, far, buses)
        assertEquals(listOf(null, "42220", "42221"), both.map { it.stopCode })
        assertEquals(near.stop?.name, both[1].stopName)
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
