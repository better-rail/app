package com.betterrail.ui.map

import com.betterrail.data.tracks.TrackCoordinate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TiltedViewTest {
    private fun at(east: Double, north: Double) = TrackCoordinate(32.08 + north / 111_320, 34.8 + east / 94_335)

    private val marks = listOf(
        TiltedView.Mark(at(-17.0, -103.0), below = 63.0), TiltedView.Mark(at(17.0, -103.0)), TiltedView.Mark(at(17.0, 103.0), above = 104.0),
        TiltedView.Mark(at(-17.0, 103.0)), TiltedView.Mark(at(-60.0, 20.0), above = 40.0, below = 40.0),
    )

    @Test
    fun leavesRoomForWhatIsOverAndUnderAPlace() {
        for ((bearing, tilt) in listOf(50.0 to 55.0, -107.0 to 55.0, 0.0 to 0.0, 120.0 to 40.0)) for (height in listOf(190.0, 260.0, 420.0)) {
            val view = TiltedView.fitting(marks, 360.0, height, mapHeight = 870.0, bearing, tilt)!!
            val spots = marks.map { view.spot(it.at)!! }
            val (left, right) = spots.minOf { it.x } to spots.maxOf { it.x }
            val top = spots.zip(marks).minOf { (spot, mark) -> spot.y - mark.above }
            val bottom = spots.zip(marks).maxOf { (spot, mark) -> spot.y + mark.below }
            assertEquals(0.0, left + right, 0.2)
            assertEquals(0.0, top + bottom, 0.2)
            // From side to side, or from top to bottom
            assertEquals(1.0, maxOf((right - left) / 360, (bottom - top) / height), 0.001)
        }
    }

    /** So that it doesn't run off the side of the map */
    @Test
    fun leavesRoomForWhatIsBesideAPlace() {
        for (reach in listOf(0.0, 60.0, 134.0, 200.0)) {
            val marks = listOf(
                TiltedView.Mark(at(-40.0, -20.0)), TiltedView.Mark(at(40.0, -20.0), left = 10.0, right = reach),
                TiltedView.Mark(at(40.0, 20.0)), TiltedView.Mark(at(-40.0, 20.0), left = 30.0),
            )
            val view = TiltedView.fitting(marks, 354.0, 380.0, mapHeight = 870.0, 0.0, 55.0)!!
            val spots = marks.map { view.spot(it.at)!! }
            assertEquals(-177.0, spots.zip(marks).minOf { (spot, mark) -> spot.x - mark.left }, 0.2)
            assertEquals(177.0, spots.zip(marks).maxOf { (spot, mark) -> spot.x + mark.right }, 0.2)
            assertNull(TiltedView.fitting(marks + TiltedView.Mark(at(0.0, 0.0), left = 200.0, right = 160.0), 354.0, 380.0, mapHeight = 870.0, 0.0, 55.0))
        }
        // Each would fit, but not both of them from any distance
        val opposite = listOf(TiltedView.Mark(at(-10.0, 0.0), right = 200.0), TiltedView.Mark(at(10.0, 0.0), left = 200.0))
        assertNull(TiltedView.fitting(opposite, 354.0, 380.0, mapHeight = 870.0, 0.0, 55.0))
    }

    @Test
    fun straightFromAboveItIsAsFarAsTheMapsZoomSays() {
        val view = TiltedView.fitting(listOf(TiltedView.Mark(at(-100.0, 0.0)), TiltedView.Mark(at(100.0, 0.0))), 400.0, 300.0, mapHeight = 870.0, 0.0, 0.0)!!
        // 2 dp a meter there: 156543.03 / 2 meters a dp at zoom 0, on the equator
        assertEquals(17.0, view.zoom, 0.05)
        assertEquals(32.08, view.center.latitude, 1e-6)
        assertEquals(34.8, view.center.longitude, 1e-6)
    }

    @Test
    fun labelsNeedRoom() {
        assertNull(TiltedView.fitting(marks, 360.0, 90.0, mapHeight = 870.0, 50.0, 55.0))
        assertNotNull(TiltedView.fitting(marks.map { TiltedView.Mark(it.at) }, 360.0, 90.0, mapHeight = 870.0, 50.0, 55.0))
        assertTrue(marks.any { it.above + it.below > 90 })
    }
}
