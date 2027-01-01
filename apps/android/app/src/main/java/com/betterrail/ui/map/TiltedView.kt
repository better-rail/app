package com.betterrail.ui.map

import com.betterrail.data.tracks.TrackCoordinate
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.sin

/**
 * Where a map that is turned and tilted has to be for some places to fill the part of it that is clear (iOS TiltedView.swift). MapLibre
 * also fits places in one, but not what is drawn at them as large from any distance, such as a label.
 *
 * Its camera is a plain one, 1.5 times the map's height from the place in the middle of what is clear.
 */
internal class TiltedView private constructor(private val mapHeight: Double, private val bearing: Double, private val tilt: Double, private val origin: TrackCoordinate) {
    /** What is to be on the map: a place, and the dp it needs over, under and beside it */
    data class Mark(
        val at: TrackCoordinate, val above: Double = 0.0, val below: Double = 0.0, val left: Double = 0.0, val right: Double = 0.0,
    )

    /** From the middle of what is clear, in dp to the right and down */
    data class Spot(val x: Double, val y: Double)

    private var east = 0.0
    private var north = 0.0
    /** How far the camera is from the place in the middle, in meters */
    private var distance = 1000.0

    private val metersPerLongitude = METERS_PER_LATITUDE * cos(Math.toRadians(origin.latitude))
    private val lens = 1.5 * mapHeight
    private val turn = Math.toRadians(bearing)
    private val lean = Math.toRadians(tilt)

    /** The place in the middle of what is clear */
    val center get() = TrackCoordinate(origin.latitude + north / METERS_PER_LATITUDE, origin.longitude + east / metersPerLongitude)

    val zoom get() = ln(lens / distance * cos(Math.toRadians(center.latitude)) * EARTH / 512) / ln(2.0)

    /** Where a place is on the map; null behind the camera */
    fun spot(at: TrackCoordinate): Spot? {
        val x = (at.longitude - origin.longitude) * metersPerLongitude - east
        val y = (at.latitude - origin.latitude) * METERS_PER_LATITUDE - north
        val ahead = x * sin(turn) + y * cos(turn)
        val depth = distance + ahead * sin(lean)
        if (depth <= distance / 100) return null
        return Spot((x * cos(turn) - y * sin(turn)) * lens / depth, -ahead * cos(lean) * lens / depth)
    }

    /** Looks at the place that is now at [spot]; false above the horizon */
    private fun lookAt(spot: Spot): Boolean {
        val up = -spot.y / lens
        val fall = cos(lean) - up * sin(lean)
        if (fall <= 0.01) return false
        val ahead = up * distance / fall
        val right = spot.x / lens * (distance + ahead * sin(lean))
        east += right * cos(turn) + ahead * sin(turn)
        north += ahead * cos(turn) - right * sin(turn)
        return true
    }

    private fun fit(marks: List<Mark>, width: Double, height: Double): Boolean {
        // The nearer ones grow more than the farther ones as the camera comes closer, so that it takes a few steps
        repeat(60) {
            val spots = marks.mapNotNull { spot(it.at) }
            if (spots.size < marks.size) {
                distance *= 2
                return@repeat
            }
            val left = spots.zip(marks).minOf { (spot, mark) -> spot.x - mark.left }
            val right = spots.zip(marks).maxOf { (spot, mark) -> spot.x + mark.right }
            val top = spots.zip(marks).minOf { (spot, mark) -> spot.y - mark.above }
            val bottom = spots.zip(marks).maxOf { (spot, mark) -> spot.y + mark.below }
            val off = Spot((left + right) / 2, (top + bottom) / 2)
            val scale = max((right - left) / width, (bottom - top) / height)
            if (abs(scale - 1) < 1e-4 && hypot(off.x, off.y) < 0.05) return true
            distance *= if (lookAt(off)) scale else 2.0
        }
        return false
    }

    companion object {
        private const val METERS_PER_LATITUDE = 111_320.0
        /** Around it, as web maps have it */
        private const val EARTH = 2 * PI * 6_378_137

        /** As close as [marks] fit in what is clear of the map, in dp and in the middle of it; null where they don't from any distance */
        fun fitting(marks: List<Mark>, width: Double, height: Double, mapHeight: Double, bearing: Double, tilt: Double): TiltedView? {
            if (marks.size < 2 || width <= 0 || marks.any { it.above + it.below >= height || it.left + it.right >= width }) return null
            val origin = TrackCoordinate(marks.map { it.at.latitude }.average(), marks.map { it.at.longitude }.average())
            return TiltedView(mapHeight, bearing, tilt, origin).takeIf { it.fit(marks, width, height) }
        }
    }
}
