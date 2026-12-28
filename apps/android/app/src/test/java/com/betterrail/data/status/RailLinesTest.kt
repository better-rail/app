package com.betterrail.data.status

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
}
