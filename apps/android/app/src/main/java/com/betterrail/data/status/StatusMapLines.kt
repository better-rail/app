package com.betterrail.data.status

import com.betterrail.data.tracks.RailwayNetwork
import com.betterrail.data.tracks.TrackCoordinate
import kotlin.math.cos
import kotlin.math.hypot

/** A line as the service status map draws it: along its tracks from north to south, in a lane beside the others. */
class StatusMapLine(
    val lineId: String,
    val color: String,
    /** Its place among the lines it shares a track with, in lanes east of the track */
    val lane: Double,
    val whole: List<TrackCoordinate>,
    /** Where trains run on it, or the train does without passing stations it was due at */
    val running: List<List<TrackCoordinate>>,
    val ends: List<End>,
    /** Where the train runs through without calling */
    val passed: List<End> = emptyList(),
    /** Every station on it, for the map to go to one of them */
    val stations: List<End> = emptyList(),
) {
    class End(val stationId: String, val coordinate: TrackCoordinate, val isRunning: Boolean)
}

/**
 * The lines side by side in the order of their [ranks] ([RailMapData.ranks]), or only the route of a [train] on its line,
 * in grey where it doesn't run or passes stations it was due at. With an [update], the lines as they run while it lasts,
 * whatever runs today. Slow: it routes along the tracks.
 */
fun statusMapLines(
    lines: List<RailLine>,
    ranks: Map<String, Double>,
    status: ServiceStatusSnapshot?,
    network: RailwayNetwork,
    rail: RailLines,
    train: LineTrainEntry? = null,
    update: ServiceUpdate? = null,
): List<StatusMapLine> {
    fun track(ids: List<String>): List<TrackCoordinate> =
        network.line(ids.mapNotNull { id -> id.toIntOrNull()?.let { number -> network.trackCoordinate(number)?.let { number to it } } })

    val ordered = lines.sortedBy { ranks[it.id] ?: 0.0 }
    val tracks = ordered.map { track(train?.route(it) ?: it.stationIds) }
    val points = tracks.map { it.toHashSet() }
    val lanes = lanes(ordered.size) { a, b -> points[a].count { it in points[b] } > SHARED_POINTS }
    return ordered.mapIndexedNotNull { index, line ->
        val whole = tracks[index]
        if (whole.size < 2) return@mapIndexedNotNull null
        // A lane is to one side of the way a line is drawn, so all are drawn the same way
        val northward = whole.first().latitude < whole.last().latitude
        fun southward(points: List<TrackCoordinate>) = if (northward) points.reversed() else points
        val segments = train?.runningSegments(line) ?: update?.runningSegments(line)
            ?: status?.lines?.firstOrNull { it.lineId == line.id }?.runningSegments(line) ?: listOf(line.stationIds)
        val calling = train?.callingSegments(line, rail) ?: segments
        fun marks(ids: List<String>) = ids.distinct().mapNotNull { id ->
            id.toIntOrNull()?.let(network::trackCoordinate)?.let { StatusMapLine.End(id, it, segments.any { segment -> id in segment } && id !in update?.closedStationIds.orEmpty()) }
        }
        val ends = when {
            train == null && update != null -> update.markedStations(line).map { listOf(it) }
            train == null -> listOf(line.stationIds)
            segments.isEmpty() -> listOf(train.route(line))
            // A lone stop amid stations it passes has no track in the line's color to show it
            else -> segments + calling.filter { it.size == 1 }
        }.flatMap { listOf(it.first(), it.last()) }
        StatusMapLine(
            lineId = line.id,
            color = line.color,
            lane = lanes[index],
            whole = southward(whole),
            running = calling.map { southward(track(it)) }.filter { it.size > 1 },
            ends = marks(ends),
            passed = marks(train?.passedStops(line, rail).orEmpty() - ends.toSet()),
            stations = marks(train?.route(line) ?: line.stationIds),
        )
    }
}

/** More of the track's points than two lines have in common where they only cross */
private const val SHARED_POINTS = 10

/**
 * A lane for each of [count] lines given from west to east: past every line before it that it shares a track with, and
 * each group of lines that touch centered on the track.
 */
internal fun lanes(count: Int, shares: (Int, Int) -> Boolean): List<Double> {
    val lanes = IntArray(count)
    val group = IntArray(count) { it }
    for (index in 0 until count) {
        for (before in 0 until index) {
            if (!shares(before, index)) continue
            lanes[index] = maxOf(lanes[index], lanes[before] + 1)
            val (from, to) = group[before] to group[index]
            if (from != to) for (i in 0..index) if (group[i] == from) group[i] = to
        }
    }
    val widest = (0 until count).groupBy { group[it] }.mapValues { (_, members) -> members.maxOf { lanes[it] } }
    return List(count) { lanes[it] - widest.getValue(group[it]) / 2.0 }
}

/**
 * The lines a finger at [place] could mean, the nearest first: within [reach] of it, and with the nearest only those a few
 * lanes over ([lanes]), which it can't be told from. Both in meters on the ground, at the map's zoom.
 */
fun linesAt(place: TrackCoordinate, lines: List<StatusMapLine>, reach: Double, lanes: Double): List<String> {
    val near = lines.map { it.lineId to distance(place, it.whole) }.filter { it.second < reach }.sortedBy { it.second }
    val nearest = near.firstOrNull()?.second ?: return emptyList()
    return near.filter { it.second <= nearest + lanes }.map { it.first }
}

/**
 * The line a tap opens: the nearest of [there]. Where several share the track no finger can tell them apart, so another tap
 * there goes on from the [open] one to the next, in [order]. Null when there is nothing else to open.
 */
fun lineToOpen(there: List<String>, open: String?, order: List<String>): String? {
    if (open == null || open !in there) return there.firstOrNull()
    val turns = there.sortedBy { id -> order.indexOf(id).let { if (it < 0) Int.MAX_VALUE else it } }
    return turns[(turns.indexOf(open) + 1) % turns.size].takeIf { it != open }
}

/** In meters, from a place to the nearest place on a path. */
private fun distance(place: TrackCoordinate, path: List<TrackCoordinate>): Double {
    val metersPerLatitude = 111_320.0
    val metersPerLongitude = metersPerLatitude * cos(Math.toRadians(place.latitude))
    fun x(point: TrackCoordinate) = (point.longitude - place.longitude) * metersPerLongitude
    fun y(point: TrackCoordinate) = (point.latitude - place.latitude) * metersPerLatitude
    var best = Double.MAX_VALUE
    for (i in 1 until path.size) {
        val (fromX, fromY) = x(path[i - 1]) to y(path[i - 1])
        val (dx, dy) = x(path[i]) - fromX to y(path[i]) - fromY
        val length = dx * dx + dy * dy
        val part = if (length > 0) (-(fromX * dx + fromY * dy) / length).coerceIn(0.0, 1.0) else 0.0
        best = minOf(best, hypot(fromX + part * dx, fromY + part * dy))
    }
    return best
}
