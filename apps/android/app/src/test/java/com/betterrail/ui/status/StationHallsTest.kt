package com.betterrail.ui.status

import com.betterrail.data.status.OpenBadge
import com.betterrail.data.tracks.TrackCoordinate
import kotlin.math.IEEErem
import kotlin.math.atan2
import kotlin.math.cos
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StationHallsTest {
    private fun mark(id: Long, badge: OpenBadge? = OpenBadge.Open) = EntranceMark(id, TrackCoordinate(32.0, 34.8), badge, "", null)

    @Test
    fun anEntranceIsMarkedAtTheDoorOfItsHall() {
        val haShalom = StationModel.of("4600")!!
        assertEquals(StationHall.haShalom.map { it.door }, listOf(638L, 707L).map { haShalom.door(mark(it)) })
        // The mall's, which has no hall
        assertNull(haShalom.door(mark(639)))
    }

    @Test
    fun noTwoHallsShareAnEntrance() {
        val entrances = StationModel.all.flatMap { it.halls }.mapNotNull { it.door?.entrance }
        assertEquals(entrances.distinct(), entrances)
    }

    @Test
    fun aHallIsClosedWithItsEntrance() {
        val (vault, west, expo) = StationHall.university
        fun closed(vararg marks: EntranceMark) = listOf(vault, west, expo).map { it.isClosed(marks.toList()) }
        assertEquals(listOf(false, false, false), closed(mark(724), mark(725)))
        assertEquals(listOf(false, false, true), closed(mark(724), mark(725, OpenBadge.Closed)))
        // What is between them, once no way in is left
        assertEquals(listOf(true, true, true), closed(mark(724, OpenBadge.Closed), mark(725, OpenBadge.Closed)))
        // Nothing is known of them
        assertEquals(listOf(false, false, false), closed())
        assertEquals(listOf(false, false, false), closed(mark(724, badge = null), mark(725, badge = null)))
    }

    @Test
    fun aDoorIsOnItsHall() {
        for (hall in StationModel.all.flatMap { it.halls }) {
            val door = hall.door ?: continue
            val (farLeft, farRight, _, nearLeft) = hall.corners
            val (across, along) = listOf(farRight, nearLeft).map { to -> share(farLeft, to, door.at) }
            assertTrue("${door.entrance}: $across, $along", across in 0.0..1.0 && along in 0.0..1.0)
        }
    }

    /** How far along the way from [from] to [to] a place is */
    private fun share(from: TrackCoordinate, to: TrackCoordinate, place: TrackCoordinate): Double {
        fun meters(it: TrackCoordinate) =
            (it.longitude - from.longitude) * 111_320 * cos(Math.toRadians(from.latitude)) to (it.latitude - from.latitude) * 110_900
        val (x, y) = meters(to)
        val (east, north) = meters(place)
        return (east * x + north * y) / (x * x + y * y)
    }

    /** The far left, the far right, the near right and the near left of the view from where the map is turned to */
    @Test
    fun theirPicturesLieTheWayTheMapIsTurned() {
        for (model in StationModel.all.filter { it.halls.isNotEmpty() }) {
            val bearing = model.viewpoint!!.bearing
            for ((farLeft, farRight, nearRight, nearLeft) in model.halls.map { it.corners }) {
                assertTurned(bearing + 90, bearing(farLeft, farRight))
                assertTurned(bearing + 90, bearing(nearLeft, nearRight))
                assertTurned(bearing, bearing(nearLeft, farLeft))
            }
        }
    }

    private fun assertTurned(expected: Double, actual: Double) = assertEquals(0.0, (expected - actual).IEEErem(360.0), 0.5)

    private fun bearing(from: TrackCoordinate, to: TrackCoordinate) = Math.toDegrees(
        atan2((to.longitude - from.longitude) * 111_320 * cos(Math.toRadians(from.latitude)), (to.latitude - from.latitude) * 110_900),
    )
}
