package com.betterrail.data.status

import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.Station
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume
import org.junit.Test
import java.io.File
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

/** The map's runtime logic against the real rail-lines.json (mirrors packages/rail-lines/src/map-model.test.ts). */
class RailMapModelTest {
    private val map = TestRailMap.data
    private val c = map.constants
    private val model = map.model(DayType.Weekday)

    private fun line(id: String) = model.line(id) ?: error("no line $id")

    @Test
    fun readsAMapPerDayTypeWithTheCatalogueColours() {
        assertEquals(TestRailLines.catalog.lines.map { it.id }, model.lines.map { it.lineId })
        assertEquals(TestRailLines.line("1").color, line("1").color)
        assertEquals(listOf("1", "7"), map.model(DayType.Night).lines.map { it.lineId })
        assertFalse("3X" in map.model(DayType.Weekend).lines.map { it.lineId })
        assertEquals(listOf("haifa", "telaviv", "jerusalem", "beersheva"), map.cityFrames.map { it.id })
        assertEquals("TLV Airport", map.nameOverrides["8600"]?.en)
        assertEquals("#FFFFFF", map.light.background)
        assertEquals(0.62, c.lineStroke, 0.0)
        assertEquals(listOf(0.0, -1.0, 1.0, -2.0, 2.0), c.labelSlides["left"])
        assertEquals(0.5, c.labelCosts.goodEnough, 0.0)
    }

    @Test
    fun cutsTheStretchOfALineBetweenTwoStationsInEitherOrderAlongTheLine() {
        val three = line("3")
        val forward = linePathBetween(three, "3700", "5000")
        val backward = linePathBetween(three, "5000", "3700")
        assertNotNull(forward)
        assertEquals(forward, backward)
        assertTrue(forward!!.first() is PathCommand.MoveTo)
        assertNull(linePathBetween(three, "3700", "9999"))
        // The stretch runs from the one station's point to the other's
        val (a, b) = lineStationPoints(three, listOf("3700", "5000"))
        assertEquals(a, forward.first().end)
        assertEquals(b, forward.last().end)
        assertEquals(emptyList<MapPoint>(), lineStationPoints(three, listOf("9999")))
    }

    @Test
    fun theVerticesOfAStretchRunFromTheOneStationsPointToTheOthersInEitherOrder() {
        val three = line("3")
        val (a, b) = lineStationPoints(three, listOf("3700", "5000"))
        val forward = lineVerticesBetween(three, "3700", "5000")
        assertEquals(a, forward.first())
        assertEquals(b, forward.last())
        assertTrue(forward.size > 2)
        assertEquals(forward, lineVerticesBetween(three, "5000", "3700"))
        assertEquals(emptyList<MapPoint>(), lineVerticesBetween(three, "3700", "9999"))
    }

    @Test
    fun aStretchTakesInAStationPastEachEndAndKnowsWhatLiesBeyond() {
        val one = line("1")
        val order = one.stationIndex.entries.sortedBy { it.value }.map { it.key }
        val stretch = lineStretch(one, "3600", "3700", extra = 1)!!
        assertEquals(order.subList(order.indexOf("3600") - 1, order.indexOf("3700") + 2), stretch.stationIds)
        assertEquals(order.subList(0, order.indexOf("3600") - 1).reversed(), stretch.before)
        assertEquals(order.subList(order.indexOf("3700") + 2, order.size), stretch.after)
        // Framed out to halfway to the next stations, on the line
        assertEquals(stretch.vertices.size + 2, stretch.framed.size)
        val before = one.vertices[one.stationIndex.getValue(stretch.before.first())]
        val first = stretch.vertices.first()
        assertTrue(stretch.framed.first().y in min(before.y, first.y)..max(before.y, first.y))
        // At the line's end, a little past the end station
        val end = lineStretch(one, order[0], order[1], extra = 1)!!
        assertEquals(emptyList<String>(), end.before)
        assertEquals(one.vertices[one.stationIndex.getValue(order[0])].y - c.endStationRoom, end.framed.first().y, 1e-9)
        assertNull(lineStretch(one, "3700", "9999"))
    }

    @Test
    fun findsTheStationAndTheLineUnderATap() {
        val lod = stationPoint(model, "5000")!!
        assertEquals("5000", nearestStation(model, lod, 1.0)?.stationId)
        assertNull(nearestStation(model, MapPoint(lod.x + 40, lod.y), 1.0))
        // Just off the west end of Lod's capsule is line 9's lane
        val mid = line("9").vertices[0]
        assertEquals("9", nearestLine(model, MapPoint(mid.x - 2 * c.cell, mid.y), 1.0)?.lineId)
        assertNull(nearestLine(model, MapPoint(-50.0, -50.0), 1.0))
        // No station where no line calls: the junction south of the airport
        assertNull(stationPoint(model, "j-modiin"))
    }

    @Test
    fun roundsBendsIntoArcsAndLeavesStraightRunsAlone() {
        val straight = listOf(MapPoint(0.0, 0.0), MapPoint(0.0, 10.0), MapPoint(0.0, 20.0))
        assertEquals("M0 0 L0 10 L0 20", roundedPath(straight).toSvg())
        val bent = listOf(MapPoint(0.0, 0.0), MapPoint(0.0, 10.0), MapPoint(10.0, 10.0))
        assertEquals("M0 0 L0 8 A2 2 0 0 0 2 10 L10 10", roundedPath(bent, radius = 2.0).toSvg())
        // A lane offset to the outside of the bend gets a larger radius; inside, a smaller one
        assertTrue(roundedPath(bent, listOf(0.0, -1.0, 0.0), 2.0).toSvg().contains("A3 3"))
        assertTrue(roundedPath(bent, listOf(0.0, 1.0, 0.0), 2.0).toSvg().contains("A1 1"))
        assertEquals("M0 0 L0 10 L10 10", polylinePath(bent).toSvg())
        assertTrue(roundedPath(bent, radius = 2.0, close = true).toSvg().endsWith("Z"))
    }

    @Test
    fun anArcsCentreAndAnglesDrawTheSameArc() {
        // Heading south, turning east: a left turn, anticlockwise on screen, about a centre east of the bend's start
        val arc = roundedPath(listOf(MapPoint(0.0, 0.0), MapPoint(0.0, 10.0), MapPoint(10.0, 10.0)), radius = 2.0)[2] as PathCommand.ArcTo
        assertEquals(MapPoint(2.0, 8.0), arc.center)
        assertEquals(180.0, arc.startDegrees, 1e-9)
        assertEquals(-90.0, arc.sweepDegrees, 1e-9)
        val endAngle = Math.toRadians(arc.startDegrees + arc.sweepDegrees)
        assertEquals(arc.end.x, arc.center.x + arc.radius * Math.cos(endAngle), 1e-9)
        assertEquals(arc.end.y, arc.center.y + arc.radius * Math.sin(endAngle), 1e-9)
    }

    @Test
    fun theLanesRebuiltFromTheirVerticesMatchTheExportedPathData() {
        for (dayType in DayType.entries) {
            for (lane in map.model(dayType).lines) {
                val ours = visible(tokens(lane.path(c).toSvg()))
                val theirs = visible(tokens(lane.d))
                assertEquals("${dayType.key} ${lane.lineId}: commands", theirs.map { it.first }, ours.map { it.first })
                ours.zip(theirs).forEach { (a, b) ->
                    // The export rounds the vertices to three decimals; its path data came from the exact ones
                    a.second.zip(b.second).forEach { (x, y) -> assertEquals("${dayType.key} ${lane.lineId}", y, x, 0.01) }
                }
            }
        }
    }

    /**
     * The commands that draw something: vertices a hair apart in the exact model (rounded into one in the export)
     * give the TS path zero-length segments and arcs of radius 0, which the rebuilt path doesn't have.
     */
    private fun visible(commands: List<Pair<Char, List<Double>>>): List<Pair<Char, List<Double>>> {
        val out = mutableListOf<Pair<Char, List<Double>>>()
        for (command in commands) {
            val end = command.second.takeLast(2)
            val previous = out.lastOrNull()?.second?.takeLast(2)
            if (command.first != 'M' && previous != null && end.size == 2 && abs(end[0] - previous[0]) < 0.005 && abs(end[1] - previous[1]) < 0.005) continue
            out += command
        }
        return out
    }

    /** SVG path data as (command, numbers) pairs. */
    private fun tokens(d: String): List<Pair<Char, List<Double>>> =
        Regex("([MLAZ])([^MLAZ]*)").findAll(d).map { m -> m.groupValues[1][0] to m.groupValues[2].trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.map { it.toDouble() } }.toList()

    @Test
    fun placesEveryNameBesideItsMarkerClearOfTheOtherNamesAndMarkers() {
        // A rough measure: names about eight units wide at the map's size, wrapped to the width given
        val measure = { _: String, maxWidth: Double ->
            val width = 8.0
            val lines = max(1.0, ceil(width / maxWidth))
            TextSize(min(width, maxWidth), lines * 2)
        }
        val (labels, frames) = placeLabels(model, c, map.cityFrames, measure)
        assertEquals(model.marks.map { it.stationId }.sorted(), labels.map { it.stationId }.sorted())
        assertEquals(listOf("haifa", "telaviv", "jerusalem", "beersheva"), frames.map { it.frame.id })
        val overlap = { a: MapBox, b: MapBox -> a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom }
        for (a in labels) {
            for (b in labels) if (a !== b) assertFalse("${a.stationId} over ${b.stationId}", overlap(a.box, b.box))
            for (m in model.marks) if (m.stationId != a.stationId) assertFalse("${a.stationId} over ${m.stationId}", overlap(a.box, m.clear))
        }
        // Names go on their preferred side where there is room: the trunk's on the left, Lod's on the right
        assertEquals(LabelSide.Left, labels.first { it.stationId == "3700" }.side)
        assertEquals(LabelSide.Right, labels.first { it.stationId == "5000" }.side)
        // A city's frame takes in its stations' names
        val telAviv = frames.first { it.frame.id == "telaviv" }
        for (id in telAviv.frame.stations) {
            val box = labels.first { it.stationId == id }.box
            assertTrue(id, box.left >= telAviv.box.left && box.right <= telAviv.box.right && box.top >= telAviv.box.top && box.bottom <= telAviv.box.bottom)
        }
    }

    @Test
    fun placesEveryNameAsTheTsReferenceDoesWithTheSameFakeMeasure() {
        // The golden fixture packages/rail-lines writes: TS placeLabels on this same rail-lines.json, with a fake measure
        val file = File("../../../packages/rail-lines/test-fixtures/placed-labels.json")
        Assume.assumeTrue("no ${file.path}", file.exists())
        val golden = Json.parseToJsonElement(file.readText()).jsonObject.getValue("placements").jsonObject
        val stations = Json { ignoreUnknownKeys = true }.decodeFromString<List<Station>>(File("src/main/assets/stations.json").readText()).associateBy { it.id }
        val point = { e: JsonElement -> MapPoint(e.jsonObject.getValue("x").jsonPrimitive.double, e.jsonObject.getValue("y").jsonPrimitive.double) }
        val box = { e: JsonElement ->
            val o = e.jsonObject
            MapBox(o.getValue("left").jsonPrimitive.double, o.getValue("top").jsonPrimitive.double, o.getValue("right").jsonPrimitive.double, o.getValue("bottom").jsonPrimitive.double)
        }
        val rounded = { b: MapBox -> MapBox(round3(b.left), round3(b.top), round3(b.right), round3(b.bottom)) }
        var checked = 0
        for ((dayKey, byLanguage) in golden) {
            val dayType = DayType.entries.first { it.key == dayKey }
            val model = map.model(dayType)
            for ((code, expected) in byLanguage.jsonObject) {
                val language = AppLanguage.fromCode(code) ?: error("language $code")
                // width = length × 0.55 × font size, capped at the wrap width; height = the lines it wraps to × the line height
                val measure = { stationId: String, maxWidth: Double ->
                    val name = map.nameOverrides[stationId]?.forLanguage(language) ?: stations[stationId]?.name(language) ?: stationId
                    val text = mapStationName(name, model.label(stationId)?.stationNameOnly ?: false)
                    val size = nameFontSize(text, c)
                    val full = text.length * 0.55 * size
                    TextSize(min(full, maxWidth), max(1.0, ceil(full / maxWidth)) * c.labelLineHeight * size)
                }
                val (labels, frames) = placeLabels(model, c, map.cityFrames, measure)
                val where = "$dayKey/$code"
                val expectedLabels = expected.jsonObject.getValue("labels").jsonArray.map { it.jsonObject }
                assertEquals(where, expectedLabels.map { it.getValue("stationId").jsonPrimitive.content }, labels.map { it.stationId })
                expectedLabels.zip(labels).forEach { (e, label) ->
                    val at = "$where ${label.stationId}"
                    assertEquals(at, e.getValue("side").jsonPrimitive.content, label.side.key)
                    assertEquals(at, point(e.getValue("anchor")), MapPoint(round3(label.anchor.x), round3(label.anchor.y)))
                    assertEquals(at, e.getValue("maxWidth").jsonPrimitive.double, round3(label.maxWidth), 0.0)
                    assertEquals(at, box(e.getValue("box")), rounded(label.box))
                }
                val expectedFrames = expected.jsonObject.getValue("frames").jsonArray.map { it.jsonObject }
                assertEquals(where, expectedFrames.map { it.getValue("id").jsonPrimitive.content }, frames.map { it.frame.id })
                expectedFrames.zip(frames).forEach { (e, frame) ->
                    assertEquals("$where ${frame.frame.id}", box(e.getValue("box")), rounded(frame.box))
                    assertEquals("$where ${frame.frame.id}", point(e.getValue("caption")), MapPoint(round3(frame.caption.x), round3(frame.caption.y)))
                }
                checked += 1
            }
        }
        // Every day type, in Hebrew and English
        assertEquals(DayType.entries.size * 2, checked)
    }

    @Test
    fun aNameBoxHangsOffItsAnchorOnItsSide() {
        val size = TextSize(4.0, 2.0)
        val anchor = MapPoint(10.0, 10.0)
        assertEquals(MapBox(6.0, 9.0, 10.0, 11.0), labelBox(anchor, LabelSide.Left, size))
        assertEquals(MapBox(10.0, 9.0, 14.0, 11.0), labelBox(anchor, LabelSide.Right, size))
        assertEquals(MapBox(8.0, 8.0, 12.0, 10.0), labelBox(anchor, LabelSide.Above, size))
        assertEquals(MapBox(8.0, 10.0, 12.0, 12.0), labelBox(anchor, LabelSide.Below, size))
    }

    @Test
    fun aLoneLinesTickReachesFromTheLinesEdgeTowardsTheName() {
        val sderot = model.mark("9600")!!
        assertTrue(sderot.lone)
        val (from, to) = tickFor(sderot, LabelSide.Left, c)
        val lane = sderot.lanes[0].point
        assertEquals(lane.x - c.lineStroke / 2, from.x, 1e-9)
        assertEquals(from.x - c.tickLength, to.x, 1e-9)
        assertEquals(lane.y, to.y, 1e-9)
    }

    @Test
    fun shortensNamesForTheMap() {
        assertEquals("HaShalom", mapStationName("Tel Aviv - HaShalom", true))
        assertEquals("Tel Aviv - HaShalom", mapStationName("Tel Aviv - HaShalom", false))
        assertEquals("מרכזית המפרץ (לב המפרץ)", mapStationName("מרכזית המפרץ (לב המפרץ)", false))
        assertEquals("North/\u200BUniversity", mapStationName("Be'er Sheva - North/University", true))
    }

    @Test
    fun setsHebrewAndArabicNamesLargerThanLatinOnes() {
        assertTrue(isRtlScript("תל אביב"))
        assertTrue(isRtlScript("حيفا"))
        assertFalse(isRtlScript("Тель-Авив"))
        assertEquals(1.9, nameFontSize("חיפה", c), 1e-9)
        assertEquals(1.9 * 0.85, nameFontSize("Haifa", c), 1e-9)
    }

    @Test
    fun theDayTypeFollowsTheIsraeliWeekWithTheServiceDayRollingOverAt0300() {
        val at = { s: String -> currentDayType(java.time.LocalDateTime.parse(s)) }
        assertEquals(DayType.Weekday, at("2026-09-09T12:00:00")) // Wednesday
        assertEquals(DayType.Weekend, at("2026-09-11T12:00:00")) // Friday
        assertEquals(DayType.Weekend, at("2026-09-12T23:00:00")) // Saturday night
        assertEquals(DayType.Night, at("2026-09-11T01:00:00")) // Thursday night's trains
        assertEquals(DayType.Night, at("2026-09-11T04:29:00"))
        assertEquals(DayType.Weekend, at("2026-09-11T04:30:00")) // Friday's morning service
        assertEquals(DayType.Weekday, at("2026-09-08T04:30:00")) // Tuesday's morning service
        assertEquals(DayType.Weekend, at("2026-09-13T01:00:00")) // Saturday's last trains
        assertEquals(DayType.Weekend, at("2026-09-12T01:00:00")) // Friday night: no trains
    }

    @Test
    fun printsNumbersAsJavaScriptDoes() {
        assertEquals("8", jsNumber(8.0))
        assertEquals("0", jsNumber(-0.0))
        assertEquals("40.5", jsNumber(40.5))
        assertEquals("193.242", jsNumber(round3(193.2424999)))
        assertEquals("-0.001", jsNumber(-0.001))
        assertEquals(2.001, round3(2.0006), 0.0)
    }
}

/** The real map, as the app reads it. */
object TestRailMap {
    val data: RailMapData by lazy { RailLines.parse(File("src/main/assets/rail-lines.json").readText()).map ?: error("no map") }
}
