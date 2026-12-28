package com.betterrail.data.status

import com.betterrail.data.prefs.StationAlert
import com.betterrail.ui.status.orderedLines
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

/** The catalogue's status map as the app reads it (assets/rail-lines.json, or the server's newer one). */
class RailLinesTest {
    @Test
    fun `the shipped catalogue has a map of its own lines for every day type`() {
        val rail = TestRailLines.catalog
        val map = rail.map!!
        for (dayType in DAY_TYPES) {
            val model = map.model(dayType)
            assertEquals(dayType, model.dayType)
            assertEquals(rail.pattern(dayType).lines.toSet(), model.lines.map { it.lineId }.toSet())
            for (path in model.lines) assertEquals(rail.line(path.lineId)?.color, path.color)
        }
    }

    @Test
    fun `lines are drawn west to east, the selected one last`() {
        val model = TestRailLines.catalog.map!!.model(DayType.Weekday)
        val ranks = orderedLines(model, null).map { it.rank }
        assertEquals(ranks.sorted(), ranks)
        assertEquals("9", orderedLines(model, null).first().lineId)
        assertEquals("9", orderedLines(model, "9").last().lineId)
    }

    @Test
    fun `a catalogue whose map doesn't read, or has no weekday, has no map`() {
        assertNull(RailLines.parse("""{"lines":[{"id":"1"}]}""").map)
        val shipped = File("src/main/assets/rail-lines.json").readText()
        assertNotNull(RailLines.parse(shipped).map)
        val noWeekday = shipped.substringBefore("\"maps\": {") + "\"maps\": {}}"
        assertNull(RailLines.parse(noWeekday).map)
    }

    private fun line(id: String, vararg stationIds: String) = RailLine(id, stationIds = stationIds.toList())

    // As iOS's CatalogueTests has it
    @Test
    fun `a retired line gives way to the lines that took over at the station`() {
        val rail = RailLines(
            listOf(line("1", "100", "200", "300"), line("51", "100", "200"), line("52", "200", "300")),
            emptyMap(),
            retired = mapOf("5" to listOf("51", "52"), "9" to emptyList(), "4" to listOf("5"), "a" to listOf("b"), "b" to listOf("a", "1")),
        )
        assertNull(rail.linesInForce(null, "100"))
        assertEquals(listOf("1", "51"), rail.linesInForce(listOf("1", "51"), "100"))
        assertEquals(listOf("52"), rail.linesInForce(listOf("52"), "100"))

        assertEquals(listOf("51"), rail.linesInForce(listOf("5"), "100"))
        assertEquals(listOf("52"), rail.linesInForce(listOf("5"), "300"))
        assertEquals(listOf("51", "52"), rail.linesInForce(listOf("5"), "200"))
        assertEquals(listOf("1", "51"), rail.linesInForce(listOf("1", "5", "51"), "100"))
        assertEquals(listOf("52"), rail.linesInForce(listOf("4"), "300"))
        assertEquals(listOf("1"), rail.linesInForce(listOf("a"), "100"))

        assertNull(rail.linesInForce(listOf("9"), "100"))
        assertNull(rail.linesInForce(listOf("nope"), "100"))
        assertEquals(listOf("1"), rail.linesInForce(listOf("1", "9"), "100"))
    }

    @Test
    fun `followed stations move to the lines in force`() {
        val rail = RailLines(listOf(line("1", "100"), line("51", "100")), emptyMap(), retired = mapOf("5" to listOf("51"), "9" to emptyList()))
        val kept = listOf(StationAlert("200", listOf("1")), StationAlert("300"))
        assertEquals(
            listOf(StationAlert("100", listOf("51"), listOf("weekday")), StationAlert("100")) + kept,
            (listOf(StationAlert("100", listOf("5"), listOf("weekday")), StationAlert("100", listOf("9"))) + kept).inForce(rail),
        )
    }
}
