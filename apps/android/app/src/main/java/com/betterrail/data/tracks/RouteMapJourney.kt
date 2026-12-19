package com.betterrail.data.tracks

import com.betterrail.data.ride.RidePosition
import com.betterrail.data.ride.callStationIds
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.Station
import kotlin.math.cos
import kotlin.math.hypot

/**
 * A route's trains as lines through their stops, for the map; origin, changes and destination are the labelled stops.
 * (iOS: RouteMapJourney in RouteMapPane.swift)
 */
class RouteMapJourney(val key: Key, station: (Int) -> Station?, tracks: RailwayNetwork?) {
    /** Delays and departure times don't change the line. Leg boundaries are kept for the change stations. */
    data class Key(val legs: List<List<Int>>, val language: AppLanguage) {
        constructor(route: RouteItem, language: AppLanguage) : this(route.trains.map { it.callStationIds }, language)
    }

    data class Stop(val id: Int, val name: String, val coordinate: TrackCoordinate, val isMajor: Boolean)

    /** The two halves of the route's line during a ride */
    data class Split(val behind: List<List<TrackCoordinate>>, val ahead: List<List<TrackCoordinate>>)

    /**
     * Each leg's line cut at its calls: `stretches[leg][index]` runs from the leg's call `index` to the next one, and is
     * empty where a call's station is unknown. A ride's position is counted in these ([RidePosition]).
     */
    val stretches: List<List<List<TrackCoordinate>>>

    /** How far along its stretch each point of [stretches] is, in meters */
    private val lengths: List<List<DoubleArray>>

    val stops: List<Stop>

    /** Every point of the line, for framing it */
    val points: List<TrackCoordinate> get() = stretches.flatMap { leg -> leg.flatten() }

    init {
        val place = { id: Int ->
            station(id)?.let { s -> if (s.lat != null && s.lon != null) TrackCoordinate(s.lat, s.lon) else null }
        }
        stretches = key.legs.map { ids ->
            ids.zipWithNext { from, to ->
                val start = place(from)
                val end = place(to)
                if (start == null || end == null) return@zipWithNext emptyList()
                // Along the tracks; straight only between stops the network doesn't connect
                val pair = listOf(from to start, to to end)
                tracks?.line(pair) ?: pair.map { it.second }
            }
        }
        lengths = stretches.map { leg ->
            leg.map { line ->
                var covered = 0.0
                DoubleArray(line.size) { index ->
                    if (index > 0) covered += meters(line[index - 1], line[index])
                    covered
                }
            }
        }
        val seen = HashSet<Int>()
        stops = key.legs.flatMap { ids ->
            ids.mapNotNull { id ->
                val known = station(id) ?: return@mapNotNull null
                val given = place(id)
                // On the line: the station's spot on the track, when the network has it
                val coordinate = tracks?.trackCoordinate(id) ?: given ?: return@mapNotNull null
                if (!seen.add(id)) return@mapNotNull null
                Stop(id, known.name(key.language), coordinate, isMajor = id == ids.first() || id == ids.last())
            }
        }
    }

    /** The line in two, split where the ride is: all of it ahead when there is no ride */
    fun split(position: RidePosition?): Split {
        val behind = ArrayList<List<TrackCoordinate>>()
        val ahead = ArrayList<List<TrackCoordinate>>()
        stretches.forEachIndexed { leg, lines ->
            lines.forEachIndexed { stretch, line ->
                if (line.size < 2) return@forEachIndexed
                when {
                    position == null -> ahead += line
                    leg < position.trainIndex || (leg == position.trainIndex && stretch < position.stretch) -> behind += line
                    leg == position.trainIndex && stretch == position.stretch -> {
                        // The stretch the train is on
                        piece(leg, stretch, 0.0, position.fraction).takeIf { it.size > 1 }?.let(behind::add)
                        piece(leg, stretch, position.fraction, 1.0).takeIf { it.size > 1 }?.let(ahead::add)
                    }
                    else -> ahead += line
                }
            }
        }
        return Split(behind, ahead)
    }

    /** One stretch between two fractions of its length; empty when there is nothing between them */
    fun piece(leg: Int, stretch: Int, from: Double, to: Double): List<TrackCoordinate> {
        val line = stretches.getOrNull(leg)?.getOrNull(stretch) ?: return emptyList()
        val distances = lengths[leg][stretch]
        val length = distances.lastOrNull() ?: return emptyList()
        if (line.size < 2 || length <= 0 || to <= from) return emptyList()
        if (from <= 0 && to >= 1) return line
        val start = length * from.coerceAtLeast(0.0)
        val end = length * to.coerceAtMost(1.0)

        /** The point [distance] along the line, and the index of the first of the line's own points past it */
        fun pointAt(distance: Double): Pair<TrackCoordinate, Int> {
            // The first point at or past the distance
            var low = 1
            var high = distances.size - 1
            while (low < high) {
                val middle = (low + high) / 2
                if (distances[middle] < distance) low = middle + 1 else high = middle
            }
            val step = distances[low] - distances[low - 1]
            val along = if (step > 0) (distance - distances[low - 1]) / step else 0.0
            val a = line[low - 1]
            val b = line[low]
            return TrackCoordinate(a.latitude + (b.latitude - a.latitude) * along, a.longitude + (b.longitude - a.longitude) * along) to low
        }
        val (first, firstNext) = pointAt(start)
        val (last, lastNext) = pointAt(end)
        return listOf(first) + line.subList(firstNext, maxOf(lastNext, firstNext)) + last
    }

    companion object {
        private const val METERS_PER_DEGREE = 111_320.0

        /** The distance between two points a short way apart, in meters */
        fun meters(a: TrackCoordinate, b: TrackCoordinate): Double {
            val x = (b.longitude - a.longitude) * METERS_PER_DEGREE * cos(Math.toRadians(a.latitude))
            return hypot(x, (b.latitude - a.latitude) * METERS_PER_DEGREE)
        }
    }
}
