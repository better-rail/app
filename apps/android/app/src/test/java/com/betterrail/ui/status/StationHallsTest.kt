package com.betterrail.ui.status

import com.betterrail.R
import com.betterrail.data.status.GeoPoint
import com.betterrail.data.status.OpenBadge
import com.betterrail.data.status.StationEntrance
import com.betterrail.data.status.StationHours
import com.betterrail.data.tracks.TrackCoordinate
import com.betterrail.ui.map.TiltedView
import kotlin.math.IEEErem
import kotlin.math.atan2
import kotlin.math.cos
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class StationHallsTest {
    @Test
    fun haShalomsMallEntranceIsAtTheAzrieliBridge() {
        val entrance = StationEntrance(
            id = 639, name = "כניסת קניון", location = GeoPoint(32.073829, 34.791027),
            hours = listOf(StationHours(days = listOf(1, 2, 3, 4, 5), opens = "05:00", closes = "01:00")),
        )
        val bridge = entrance.forDisplay("4600") {
            assertEquals(R.string.serviceStatus_station_azrieliEntrance, it)
            "כניסה דרך עזריאלי"
        }
        assertEquals(entrance.copy(name = "כניסה דרך עזריאלי"), bridge)
        val haShalom = StationModel.of("4600")!!
        val door = requireNotNull(haShalom.door(mark(bridge.id)))
        assertEquals(TrackCoordinate(32.074036, 34.792538), door.at)
        assertEquals(LabelSide.AboveLeft, door.label)
        assertTrue(door.at in haShalom.surroundings)
        assertTrue(door.label.mark(door.at) in haShalom.viewpoint.marks)
        assertEquals(entrance, entrance.forDisplay("3700") { error("Another station") })
        val north = StationEntrance(id = 638, name = "North")
        assertEquals(north, north.forDisplay("4600") { error("Another entrance") })
    }

    @Test
    fun haMifratsMallEntranceSaysItsFloor() {
        val entrance = StationEntrance(id = 769, name = "כניסת קניון לב המפרץ")
        val named = entrance.forDisplay("1220") {
            assertEquals(R.string.serviceStatus_station_levHaMifratzEntrance, it)
            "קניון לב המפרץ, קומה 2"
        }
        assertEquals(entrance.copy(name = "קניון לב המפרץ, קומה 2"), named)
        assertEquals(entrance, entrance.forDisplay("4600") { error("Another station") })
    }

    /** Each by its own entrance, and the platforms between them while any is open */
    @Test
    fun haMifratsIsOpenWhereItsEntrancesAre() {
        val halls = StationModel.of("1220")!!.halls
        val marks = listOf(mark(740), mark(769, OpenBadge.Closed), mark(772, OpenBadge.Closed))
        assertEquals(setOf(769L, 772L), halls.filter { it.isClosed(marks) }.mapNotNull { it.door?.entrance }.toSet())
        assertEquals(listOf(false, false), halls.filter { it.door == null }.map { it.isClosed(marks) })
    }

    private fun mark(id: Long, badge: OpenBadge? = OpenBadge.Open) = EntranceMark(id, TrackCoordinate(32.0, 34.8), badge, "", null)

    @Test
    fun anEntranceIsMarkedAtTheDoorOfItsHall() {
        val haShalom = StationModel.of("4600")!!
        assertEquals(StationHall.haShalom.map { it.door }, listOf(638L, 707L).map { haShalom.door(mark(it)) })
        // Israel Railways has the second one's latitude and longitude the other way around
        val navon = StationModel.of("680")!!
        assertEquals(StationHall.navon.map { it.door }, listOf(669L, 782L).map { navon.door(mark(it)) })
    }

    /** Israel Railways has the eastern one, 602, to the west of the western one */
    @Test
    fun betYehoshuasEntrancesAreOnTheirOwnSidesOfTheTracks() {
        val betYehoshua = StationModel.of("3400")!!
        val (east, west) = listOf(602L, 603L).map { requireNotNull(betYehoshua.door(mark(it))) }
        assertTrue(east.at.longitude > west.at.longitude)
        // On a Saturday night, when only the western one opens
        val marks = listOf(mark(602, OpenBadge.Closed), mark(603))
        assertEquals(listOf(false, true, false), StationHall.betYehoshua.map { it.isClosed(marks) })
    }

    /** Israel Railways has it some 20 meters to the north, at the other end of the hall */
    @Test
    fun allOfHerzliyaIsOpenWithItsOnlyEntrance() {
        val herzliya = StationModel.of("3500")!!
        assertEquals(StationHall.Door(656, TrackCoordinate(32.163669, 34.818517), LabelSide.BelowLeft), herzliya.door(mark(656)))
        assertEquals(listOf(false), herzliya.halls.map { it.isClosed(listOf(mark(656))) })
        assertEquals(listOf(true), herzliya.halls.map { it.isClosed(listOf(mark(656, OpenBadge.Closed))) })
    }

    /** Israel Railways has one by the way out, and the other out on the platforms */
    @Test
    fun haderasStationsAreOpenWithTheirOnlyEntrances() {
        val doors = mapOf(
            "3100" to StationHall.Door(657, TrackCoordinate(32.438131, 34.899474), LabelSide.BelowRight),
            "3900" to StationHall.Door(779, TrackCoordinate(32.444403, 34.95042), LabelSide.BelowLeft),
        )
        for ((station, door) in doors) {
            val model = StationModel.of(station)!!
            assertEquals(door, model.door(mark(door.entrance)))
            assertEquals(listOf(false), model.halls.map { it.isClosed(listOf(mark(door.entrance))) })
            assertEquals(listOf(true), model.halls.map { it.isClosed(listOf(mark(door.entrance, OpenBadge.Closed))) })
        }
    }

    /** Each by its own, and the platforms between them with either */
    @Test
    fun netanyasHallsAreOpenWithTheirOwnEntrances() {
        val netanya = StationModel.of("3300")!!
        val (east, west) = listOf(609L, 610L).map { requireNotNull(netanya.door(mark(it))) }
        assertTrue(east.at.longitude > west.at.longitude)
        fun closed(vararg open: Long) =
            netanya.halls.filter { hall -> hall.isClosed(listOf(609L, 610L).map { mark(it, if (it in open) OpenBadge.Open else OpenBadge.Closed) }) }
                .map { it.picture(isOpen = true, dark = false) to it.door?.entrance }
        val (tracks, westHall, eastHall) = listOf("netanya-tracks" to null, "netanya-west" to 610L, "netanya-east" to 609L)
        assertEquals(emptyList<Any>(), closed(609, 610))
        // On a Saturday night, when only the western one opens
        assertEquals(listOf(eastHall), closed(610))
        assertEquals(listOf(westHall), closed(609))
        assertEquals(listOf(tracks, westHall, eastHall), closed())
    }

    /** Israel Railways has it some 10 meters to the north, at the corner of the roof */
    @Test
    fun allOfNetanyaSapirIsOpenWithItsOnlyEntrance() {
        val sapir = StationModel.of("3310")!!
        assertEquals(TrackCoordinate(32.279664, 34.864649), sapir.door(mark(611))?.at)
        assertEquals(listOf(false), sapir.halls.map { it.isClosed(listOf(mark(611))) })
        assertEquals(listOf(true), sapir.halls.map { it.isClosed(listOf(mark(611, OpenBadge.Closed))) })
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

    /** On a phone 392 dp wide, with the map over its sheet: the label of a closed one says when it opens, and none of that is cut off */
    @Test
    fun theLabelsAreWholeOnAPhone() {
        for (model in StationModel.all) {
            val from = model.viewpoint
            val view = TiltedView.fitting(from.marks, width = 344.0, height = 360.0, mapHeight = 850.0, from.bearing, from.tilt)!!
            val width = 170
            for (door in model.halls.mapNotNull { it.door }) {
                val x = view.spot(door.at)!!.x
                val (left, right) = when (door.label) {
                    LabelSide.AboveLeft, LabelSide.HighLeft -> x - 8 - width to x - 8
                    LabelSide.Above, LabelSide.High -> x - width / 2 to x + width / 2
                    LabelSide.AboveRight -> x + 8 to x + 8 + width
                    LabelSide.AboveAndRight -> x - 32 to x - 32 + width
                    LabelSide.BelowLeft, LabelSide.LowLeft -> x + 10 - width to x + 10
                    LabelSide.BelowRight -> x - 10 to x - 10 + width
                }
                assertTrue("${door.entrance}: $left to $right", left > -189 && right < 189)
            }
        }
    }

    /** From where the map goes to it until it is too far away for the station to stand */
    @Test
    fun netanyasLabelsAreApart() {
        val from = StationModel.of("3300")!!.viewpoint
        val view = TiltedView.fitting(from.marks, width = 344.0, height = 360.0, mapHeight = 850.0, from.bearing, from.tilt)!!
        val (tracks, west, east) = StationHall.netanya
        assertEquals(null, tracks.door)
        assertEquals(listOf(LabelSide.High, LabelSide.Above), listOf(west, east).map { it.door!!.label })
        val (left, right) = listOf(west, east).map { view.spot(it.door!!.at)!! }
        for (farther in listOf(1.0, 1.25, 1.5, 2.0, 2.4)) {
            val beside = (right.x - left.x) / farther >= 170
            val over = left.y / farther - 68 <= right.y / farther - 10 - 52
            assertTrue("$farther times as far", beside || over)
        }
    }

    /** The far left, the far right, the near right and the near left of the view from where the map is turned to */
    @Test
    fun theirPicturesLieTheWayTheMapIsTurned() {
        for (model in StationModel.all) {
            val bearing = model.viewpoint.bearing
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
