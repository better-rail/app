package com.betterrail.ui.status

import com.betterrail.data.tracks.TrackCoordinate
import com.betterrail.ui.map.TiltedView
import com.betterrail.ui.map.Viewpoint
import java.io.File
import kotlin.math.cos
import kotlin.math.max

/**
 * A well-known station's buildings, which are its mark once the map is close enough for them to be made out (iOS
 * StationModels.swift): its [halls], or a picture of their 3D model, by day or, on a dark map, with their lights on. They stand on
 * their own footprint, as large as they are: the ground in a picture is as a north-up map has it.
 */
internal class StationModel private constructor(
    val stationId: String,
    private val picture: String? = null,
    val halls: List<StationHall> = emptyList(),
    /** Which way the halls are looked at from the side they were pictured from */
    private val bearing: Double = 0.0,
    /** A way in that is away from the buildings */
    private val outlying: StationHall.Door? = null,
    /** What they cover of the ground: around where, and how many meters from side to side and from north to south */
    val center: TrackCoordinate,
    private val width: Double,
    private val height: Double,
) {
    private val length = max(width, height)

    fun picture(dark: Boolean) = picture?.let { if (dark) "$it-night" else it }

    /** All it is drawn from, by their names in StationPictures */
    val pictures get() = halls.flatMap { it.pictures } + listOfNotNull(picture(dark = false), picture(dark = true))

    /** Halls are seen from the side they were pictured from, and a picture of all from above */
    val viewpoint get() = if (halls.isEmpty()) null else Viewpoint(bearing, tilt = 55.0, marks)

    private val doors = halls.mapNotNull { it.door } + listOfNotNull(outlying)

    /** The halls with what stands out over their corners, and the entrances with their labels */
    private val marks
        get() = halls.flatMap { it.corners }.map { TiltedView.Mark(it, above = 12.0, below = 24.0) } +
            doors.map { it.label.mark(it.at) }

    fun door(mark: EntranceMark) = doors.firstOrNull { it.entrance == mark.id }

    /** Large enough to be the station's mark, and for the labels of its halls' entrances to have their places */
    fun stands(metersPerDp: Double) = length / metersPerDp >= if (halls.isEmpty()) 80 else 150

    /** The picture's corners: north-west, north-east, south-east, south-west */
    val corners get() = around(width / 2, height / 2)

    /** The buildings and what is around them */
    val surroundings: List<TrackCoordinate>
        get() = halls.flatMap { it.corners }.ifEmpty { max(0.8 * length, 110.0).let { around(it, it) } } + listOfNotNull(outlying?.at)

    private fun around(east: Double, north: Double): List<TrackCoordinate> {
        val latitude = north / 111_320
        val longitude = east / 111_320 / cos(Math.toRadians(center.latitude))
        return listOf(1 to -1, 1 to 1, -1 to 1, -1 to -1).map { (up, right) ->
            TrackCoordinate(center.latitude + up * latitude, center.longitude + right * longitude)
        }
    }

    companion object {
        val all = listOf(
            StationModel(
                "3600", halls = StationHall.university, bearing = -107.0, center = TrackCoordinate(32.103937, 34.804536), width = 144.0, height = 183.0,
            ),
            StationModel(
                "3700", halls = StationHall.savidor, bearing = 50.0, center = TrackCoordinate(32.083765, 34.798488), width = 305.0, height = 205.0,
            ),
            StationModel(
                "4600", halls = StationHall.haShalom, bearing = -62.0,
                outlying = StationHall.Door(AZRIELI_GATE_ID, TrackCoordinate(32.074036, 34.792538), LabelSide.AboveLeft),
                center = TrackCoordinate(32.07288, 34.79315), width = 34.0, height = 206.0,
            ),
            StationModel(
                "4900", halls = StationHall.haHagana, bearing = -145.0, center = TrackCoordinate(32.053796, 34.784634), width = 51.0, height = 115.0,
            ),
            StationModel(
                "680", "navon",
                center = TrackCoordinate(31.788219, 35.202543), width = 84.2, height = 53.2,
            ),
        )

        /** Of all of them */
        val pictures get() = all.flatMapTo(mutableSetOf()) { it.pictures }

        fun of(stationId: String?) = all.firstOrNull { it.stationId == stationId }

        /** Unless some of its pictures aren't [downloaded] yet */
        fun of(stationId: String?, downloaded: Map<String, File>) = of(stationId)?.takeIf { downloaded.keys.containsAll(it.pictures) }
    }
}
