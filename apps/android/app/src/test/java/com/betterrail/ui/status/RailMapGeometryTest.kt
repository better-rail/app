package com.betterrail.ui.status

import com.betterrail.data.status.DayType
import com.betterrail.data.status.Disruption
import com.betterrail.data.status.DisruptionKind
import com.betterrail.data.status.DisruptionSection
import com.betterrail.data.status.LabelSide
import com.betterrail.data.status.LineStatus
import com.betterrail.data.status.MapBox
import com.betterrail.data.status.MapPoint
import com.betterrail.data.status.PathCommand
import com.betterrail.data.status.PlacedLabel
import com.betterrail.data.status.TestRailMap
import com.betterrail.data.status.lineStationPoints
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The map's view, disruption and exit logic (RN rail-map.tsx). */
class RailMapGeometryTest {
    private val map = TestRailMap.data
    private val c = map.constants
    private val model = map.model(DayType.Weekday)

    private fun disruption(id: String, kind: DisruptionKind, from: String, to: String, stations: List<String>) =
        Disruption(id = id, kind = kind, section = DisruptionSection(from, to, stations))

    @Test
    fun theFirstViewFitsTheWholeWidthBelowTheTopInset() {
        val view = initialViewport(model, MapFrame(400.0, 700.0, insetTop = 50.0))
        val fit = 400.0 / (model.bounds.width + 2)
        assertEquals(fit, view.scale, 1e-9)
        assertEquals(fit, view.translateX, 1e-9)
        assertEquals(2 * fit + 50, view.translateY, 1e-9)
        // With a line, its extent fills the view between the insets, centred
        val one = model.line("1")!!
        val focused = initialViewport(model, MapFrame(400.0, 700.0, 50.0, 100.0), one)
        val centreY = (one.vertices.minOf { it.y } + one.vertices.maxOf { it.y }) / 2
        assertEquals(50 + 550 / 2.0, centreY * focused.scale + focused.translateY, 1e-6)
        assertTrue(focused.scale in zoomRange(model, 400.0))
    }

    @Test
    fun aDisruptionsStretchIsFramedNoCloserThanTwiceTheWholeWidth() {
        val stretch = focusStretch(model.line("1"), "3600", "3700", c)!!
        val frame = MapFrame(350.0, 300.0)
        val view = sectionViewport(model, frame, stretch.framed)
        assertEquals(350.0 / (model.bounds.width + 2) * 2, view.scale, 1e-9)
        val midX = (stretch.framed.minOf { it.x } + stretch.framed.maxOf { it.x }) / 2
        assertEquals(175.0, midX * view.scale + view.translateX, 1e-6)
        assertNull(focusStretch(model.line("1"), "3600", "9999", c))
        assertNull(focusStretch(null, "3600", "3700", c))
    }

    @Test
    fun aStationIsZoomedInOnAtThreeTimesTheWholeWidth() {
        val lod = model.mark("5000")!!.centre
        val view = pointViewport(model, MapFrame(400.0, 600.0), lod)
        assertEquals(400.0 / (model.bounds.width + 2) * 3, view.scale, 1e-9)
        assertEquals(200.0, lod.x * view.scale + view.translateX, 1e-6)
        assertEquals(300.0, lod.y * view.scale + view.translateY, 1e-6)
        assertEquals(lod.x, view.toMap(200.0, 300.0).x, 1e-9)
    }

    @Test
    fun theDrawingStaysInViewWithHalfOfItAsOverscrollAtMost() {
        val frame = MapFrame(400.0, 700.0)
        val scale = 400.0 / (model.bounds.width + 2)
        val bounds = translationBounds(model, frame, scale)
        assertEquals(200.0, bounds.maxX, 1e-9)
        assertEquals(350.0, bounds.maxY, 1e-9)
        assertEquals(700 - (model.bounds.height + 5) * scale, bounds.minY, 1e-9)
        assertEquals(bounds.maxX, bounds.clampX(1000.0), 0.0)
        assertEquals(bounds.minY, bounds.clampY(-1e6), 0.0)
    }

    @Test
    fun aDisruptionMapIsAsTallAsItsStretchNeedsWithinItsBounds() {
        val height = railMapSectionHeight(model, c, "1", "3600", "3700", 350.0, 170.0, 560.0)
        assertTrue(height in 170.0..560.0)
        assertEquals(Math.rint(height), height, 0.0)
        // A long stretch is held to the most; a stretch off the line, or no width yet, the least
        assertEquals(560.0, railMapSectionHeight(model, c, "1", "1600", "400", 350.0, 170.0, 560.0), 0.0)
        assertEquals(170.0, railMapSectionHeight(model, c, "1", "3600", "9999", 350.0, 170.0, 560.0), 0.0)
        assertEquals(170.0, railMapSectionHeight(model, c, "1", "3600", "3700", 0.0, 170.0, 560.0), 0.0)
        // Its height at the framed zoom: the stretch's extent at twice the whole width
        val stretch = focusStretch(model.line("1"), "3600", "3700", c)!!
        val scale = 350.0 / (model.bounds.width + 2) * 2
        val extent = stretch.framed.maxOf { it.y } - stretch.framed.minOf { it.y }
        assertEquals(Math.floor(extent * scale + 0.5).coerceIn(170.0, 560.0), height, 0.0)
    }

    @Test
    fun aSuspendedStretchFadesAndSkippedStopsOnlyGetBadges() {
        val suspended = disruption("a", DisruptionKind.Suspension, "3700", "3600", listOf("3600", "3700"))
        val skipped = disruption("b", DisruptionKind.SkippedStops, "3300", "3500", listOf("3400"))
        val status = listOf(
            LineStatus("1", disruptions = listOf(suspended, skipped, Disruption(id = "c"))),
            LineStatus("99", disruptions = listOf(suspended)),
        )
        val sections = collectDisruptedSections(model, status, c)
        assertEquals(listOf("1:a", "1:b"), sections.map { it.key })
        assertEquals(listOf(true, false), sections.map { it.fade })
        assertEquals(model.line("1")!!.color, sections[0].color)
        val (a, b) = lineStationPoints(model.line("1")!!, listOf("3600", "3700"))
        assertEquals(a, sections[0].path.first().end)
        assertEquals(b, sections[0].path.last().end)
        assertTrue(sections[0].path.first() is PathCommand.MoveTo)
        assertEquals(emptyList<DisruptedSection>(), collectDisruptedSections(model, null, c))
    }

    @Test
    fun aBadgeTakesTheMarkersPlaceOnTheAffectedLanesOnly() {
        // Lines 1 and 7 run side by side through Tel Aviv: one badge across both lanes
        val both = listOf(
            LineStatus("1", disruptions = listOf(disruption("a", DisruptionKind.Suspension, "3600", "3700", listOf("3600", "3700")))),
            LineStatus("7", disruptions = listOf(disruption("b", DisruptionKind.Suspension, "3600", "3700", listOf("3600", "3700")))),
        )
        val sections = collectDisruptedSections(model, both, c)
        val badges = disruptionBadges(model, sections, null)
        val savidor = model.mark("3700")!!
        val lanes = savidor.lanes.filter { it.calls && it.lineId in setOf("1", "7") }.map { it.point }
        val atSavidor = badges.filter { it.key.startsWith("3700:") }
        assertEquals(1, atSavidor.size)
        assertEquals(setOf(lanes.first(), lanes.last()), setOf(atSavidor[0].from, atSavidor[0].to))
        // With line 7 selected, line 1's lane gets none
        val selected = disruptionBadges(model, sections, "7").first { it.key.startsWith("3700:") }
        val seven = savidor.lanes.first { it.lineId == "7" }.point
        assertEquals(seven, selected.from)
        assertEquals(seven, selected.to)
        assertEquals(seven, selected.mid)
    }

    @Test
    fun linesAreDrawnWestToEastWithTheSelectedOneOnTop() {
        val order = orderedLines(model, null).map { it.lineId }
        assertTrue(order.indexOf("9") < order.indexOf("2"))
        assertTrue(order.indexOf("2") < order.indexOf("1"))
        assertTrue(order.indexOf("1") < order.indexOf("8"))
        assertEquals("9", orderedLines(model, "9").last().lineId)
        assertEquals(model.lines.size, order.size)
        assertTrue(isOnSelectedLine(model.mark("5000")!!, null))
        assertTrue(isOnSelectedLine(model.mark("5000")!!, "9"))
        assertFalse(isOnSelectedLine(model.mark("1600")!!, "9"))
    }

    @Test
    fun theSelectedStationsHaloReachesPastItsMarker() {
        val (centre, radius) = selectedStationHalo(model, "5000")!!
        val box = model.mark("5000")!!.box
        assertEquals(model.mark("5000")!!.centre, centre)
        assertTrue(radius > (box.right - box.left) / 2)
        assertNull(selectedStationHalo(model, "j-modiin"))
    }

    @Test
    fun aNameBesideItsMarkerIsCentredOnItsLettersAndAlignedTowardsTheMarker() {
        val size = 1.9
        val left = PlacedLabel("3700", LabelSide.Left, MapPoint(50.0, 100.0), 12.5, MapBox(0.0, 0.0, 0.0, 0.0), true)
        val layout = layoutLabel(left, listOf(6.0, 4.0), lineHeight = 2.8, baseline = 2.2, inkMiddle = -0.7, size = size, c = c)
        assertEquals(37.5, layout.x, 1e-9)
        assertEquals(50.0, layout.ink.right, 1e-9)
        assertEquals(44.0, layout.ink.left, 1e-9)
        val pitch = size * c.labelLineHeight
        // The letters' middle (baseline, half the extra lines, the ink's middle, the optical shift) on the anchor
        val top = 100 - (2.2 + pitch / 2 - 0.7 - 0.1 * size)
        assertEquals(listOf(top, top + pitch), layout.lineTops)
        assertEquals(top + 2.8 + pitch, layout.ink.bottom, 1e-9)
        val below = layoutLabel(left.copy(side = LabelSide.Below), listOf(20.0), 2.8, 2.2, -0.7, size, c)
        assertEquals(100.0, below.lineTops[0], 0.0)
        assertEquals(50.0 - 12.5 / 2, below.ink.left, 1e-9)
        assertEquals("3700", labelAt(listOf(layout), MapPoint(44.0 - 0.5, top)))
        assertNull(labelAt(listOf(layout), MapPoint(44.0 - 1.0, top)))
        // The aeroplane goes past the name's far end
        assertEquals(44.0 - 3 * 0.7, planeCentre(layout, 3.0).x, 1e-9)
    }

    @Test
    fun aTwoPartNameThatWrapsLosesItsDash() {
        assertEquals("Petah Tikva\nSegula", wrappedName("Petah Tikva - Segula") { true })
        assertEquals("Petah Tikva - Segula", wrappedName("Petah Tikva - Segula") { false })
        assertEquals("Herzliya", wrappedName("Herzliya") { true })
    }

    @Test
    fun aCitysNameCutOffInAStillPictureIsLiftedIntoView() {
        val frame = MapBox(0.0, 0.0, 50.0, 100.0)
        val view = MapViewport(2.0, 0.0, 0.0)
        // 120 dp tall: 60 map units in view; a caption at 95 is lifted to sit inside the view's bottom
        assertEquals(60 - 1.2 - 3.0, liftedCityCaptionTop(frame, 95.0, 3.0, view, 120.0, 1.2), 1e-9)
        // In view already, or the frame out of view: left alone
        assertEquals(40.0, liftedCityCaptionTop(frame, 40.0, 3.0, view, 120.0, 1.2), 0.0)
        assertEquals(95.0, liftedCityCaptionTop(frame.copy(top = 70.0), 95.0, 3.0, view, 120.0, 1.2), 0.0)
    }

    @Test
    fun exitArrowsNameWhereTheLineGoesOnAtTheTopAndBottomOfTheView() {
        val line = model.line("1")!!
        val stretch = focusStretch(line, "3600", "3700", c)!!
        val frame = MapFrame(350.0, railMapSectionHeight(model, c, "1", "3600", "3700", 350.0, 170.0, 560.0))
        val view = sectionViewport(model, frame, stretch.framed)
        val calls = mutableListOf<Pair<List<String>, List<String>>>()
        val exits = stretchExits(model, c, line, stretch, view, frame, emptyList()) { beyond, framed ->
            calls += beyond to framed
            beyond.last()
        }
        assertEquals(listOf(stretch.before to stretch.stationIds, stretch.after to stretch.stationIds), calls)
        assertEquals(setOf(ExitEdge.Top, ExitEdge.Bottom), exits.map { it.edge }.toSet())
        for (exit in exits) {
            assertTrue(exit.x in 0.0..frame.width)
            val width = exit.label.length * 7.5
            if (exit.side == LabelSide.Right) assertTrue(exit.at >= exit.x && exit.at + width <= frame.width)
            else assertTrue(exit.at <= exit.x && exit.at - width >= 0)
        }
        // No name, no arrow
        assertEquals(emptyList<MapExit>(), stretchExits(model, c, line, stretch, view, frame, emptyList()) { _, _ -> null })
    }

    @Test
    fun anExitsArrowheadPointsOutOfTheView() {
        val top = exitArrowhead(100.0, ExitEdge.Top, 200.0)
        assertEquals(MapPoint(100.0, 3.0), top[0])
        assertTrue(top[1].y > top[0].y && top[2].y > top[0].y && top[2].y < top[1].y)
        val bottom = exitArrowhead(100.0, ExitEdge.Bottom, 200.0)
        assertEquals(MapPoint(100.0, 197.0), bottom[0])
        assertTrue(bottom[1].y < bottom[0].y)
        assertEquals(MapBox(98.0, 196.0, 102.0, 200.0), exitStub(100.0, ExitEdge.Bottom, 200.0, 4.0))
        assertEquals(MapBox(98.0, 0.0, 102.0, 4.0), exitStub(100.0, ExitEdge.Top, 200.0, 4.0))
    }

    @Test
    fun aSuspendedStretchIsPaledTowardsTheBackground() {
        assertEquals("#e0f1a5", paleColor("#B1DB1F", "#FFFFFF"))
        assertEquals("#0e1220", paleColor("#0E1220", "#0E1220"))
        assertEquals("#ffffff", paleColor("#FFF", "#FFFFFF"))
    }

    @Test
    fun theBadgesExclamationMarkSitsOnItsCentre() {
        val mark = exclamation(MapPoint(10.0, 10.0), 1.4)
        assertEquals(9.76, mark.bar.left, 1e-9)
        assertEquals(9.05, mark.bar.top, 1e-9)
        assertEquals(10.2, mark.bar.bottom, 1e-9)
        assertEquals(MapPoint(10.0, 10.62), mark.dot)
    }
}
