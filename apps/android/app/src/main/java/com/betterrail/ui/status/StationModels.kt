package com.betterrail.ui.status

import com.betterrail.data.tracks.TrackCoordinate
import com.betterrail.ui.map.TiltedView
import com.betterrail.ui.map.Viewpoint
import java.io.File
import kotlin.math.cos
import kotlin.math.max

/**
 * A well-known station's buildings, which are its mark once the map is close enough for them to be made out (iOS
 * StationModels.swift): its [halls], from pictures of their 3D models, by day or, on a dark map, with their lights on. They stand on
 * their own footprint, as large as they are.
 */
internal class StationModel private constructor(
    val stationId: String,
    val halls: List<StationHall>,
    /** Which way the halls are looked at from the side they were pictured from */
    private val bearing: Double,
    /** A way in that is away from the buildings */
    private val outlying: StationHall.Door? = null,
    /** What they cover of the ground: around where, and how many meters from side to side and from north to south */
    val center: TrackCoordinate,
    private val width: Double,
    private val height: Double,
    /** How many times as much as they cover the map shows: a small station's would be nearer than the others' */
    private val view: Double = 1.0,
) {
    private val length = max(width, height)

    /** All it is drawn from, by their names in StationPictures */
    val pictures get() = halls.flatMap { it.pictures }

    /** From the side the halls were pictured from */
    val viewpoint get() = Viewpoint(bearing, tilt = 55.0, marks)

    private val doors = halls.mapNotNull { it.door } + listOfNotNull(outlying)

    /** The halls with what stands out over their corners, and the entrances with their labels */
    private val marks
        get() = halls.flatMap { it.corners }.map { TiltedView.Mark(fromCenter(it, view), above = 12.0, below = 24.0) } +
            doors.map { it.label.mark(it.at) }

    private fun fromCenter(at: TrackCoordinate, times: Double) = TrackCoordinate(
        center.latitude + (at.latitude - center.latitude) * times,
        center.longitude + (at.longitude - center.longitude) * times,
    )

    fun door(mark: EntranceMark) = doors.firstOrNull { it.entrance == mark.id }

    /** Large enough to be the station's mark, and for the labels of its halls' entrances to have their places */
    fun stands(metersPerDp: Double) = length / metersPerDp >= 150

    /** Of the ground they cover: north-west, north-east, south-east, south-west */
    val corners get() = around(width / 2, height / 2)

    /** The buildings and what is around them */
    val surroundings: List<TrackCoordinate>
        get() = halls.flatMap { it.corners } + listOfNotNull(outlying?.at)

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
                "2300", halls = StationHall.hofHaKarmel, bearing = 146.0, center = TrackCoordinate(32.793256, 34.957379), width = 159.0, height = 170.0,
            ),
            StationModel(
                "2200", halls = StationHall.batGalim, bearing = -113.0, center = TrackCoordinate(32.830313, 34.981696), width = 198.0, height = 182.0,
            ),
            StationModel(
                "2100", halls = StationHall.haShmona, bearing = 20.0, center = TrackCoordinate(32.822272, 34.997244), width = 181.0, height = 145.0,
            ),
            StationModel(
                "1220", halls = StationHall.haMifrats, bearing = -35.0, center = TrackCoordinate(32.793667, 35.034907), width = 488.0, height = 314.0,
            ),
            StationModel(
                "1300", halls = StationHall.hutzotHaMifrats, bearing = -60.0, center = TrackCoordinate(32.809484, 35.054354), width = 113.0, height = 123.0,
            ),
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
                "3100", halls = StationHall.haderaWest, bearing = -5.0, center = TrackCoordinate(32.438326, 34.899241), width = 135.0, height = 109.0,
            ),
            StationModel(
                "3900", halls = StationHall.haderaEast, bearing = 5.0, center = TrackCoordinate(32.444722, 34.950613), width = 116.0, height = 179.0,
            ),
            StationModel(
                "3300", halls = StationHall.netanya, bearing = -15.0, center = TrackCoordinate(32.3199, 34.869365), width = 117.0, height = 134.0,
            ),
            StationModel(
                "3310", halls = StationHall.netanyaSapir, bearing = 65.0, center = TrackCoordinate(32.279588, 34.865302), width = 183.0, height = 163.0,
            ),
            StationModel(
                "3400", halls = StationHall.betYehoshua, bearing = -25.0, center = TrackCoordinate(32.26245, 34.860187), width = 113.0, height = 118.0,
                view = 1.4,
            ),
            StationModel(
                "3500", halls = StationHall.herzliya, bearing = -15.0, center = TrackCoordinate(32.164171, 34.817938), width = 160.0, height = 208.0,
            ),
            StationModel(
                "680", halls = StationHall.navon, bearing = -110.0, center = TrackCoordinate(31.788134, 35.202693), width = 88.0, height = 47.0,
            ),
        )

        /** Of all of them */
        val pictures get() = all.flatMapTo(mutableSetOf()) { it.pictures }

        fun of(stationId: String?) = all.firstOrNull { it.stationId == stationId }

        /** Unless some of its pictures aren't [downloaded] yet */
        fun of(stationId: String?, downloaded: Map<String, File>) = of(stationId)?.takeIf { downloaded.keys.containsAll(it.pictures) }
    }
}
