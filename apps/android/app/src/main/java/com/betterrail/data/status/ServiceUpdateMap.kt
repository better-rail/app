package com.betterrail.data.status

import com.betterrail.data.tracks.RailwayNetwork
import com.betterrail.data.tracks.TrackCoordinate

// What the map shows of an announced change while it is open (iOS ServiceUpdateMap.swift): its lines, where trains run
// on them meanwhile, and what is closed. That is its own picture, of the days it is about, whatever runs today.

/** Its lines in this build's catalogue; the map shows nothing of a change that has none. */
fun ServiceUpdate.lines(rail: RailLines): List<RailLine> = lineIds.mapNotNull(rail::line)

/** The one station a change with no lines is about, for a map to go to. */
fun ServiceUpdate.loneStationId(rail: RailLines): String? = stationIds.singleOrNull()?.takeIf { lines(rail).isEmpty() }

/** It has a stretch or a station closed, which the map can mark. */
val ServiceUpdate.hasClosures: Boolean get() = closures.isNotEmpty() || closedStationIds.isNotEmpty()

/** The places in [line]'s order that each closed stretch begins and ends at. */
private fun ServiceUpdate.gaps(line: RailLine): List<IntRange> = closures.filter { it.lineId == line.id }.mapNotNull { closure ->
    val from = line.stationIds.indexOf(closure.section.fromStationId)
    val to = line.stationIds.indexOf(closure.section.toStationId)
    if (from < 0 || to < 0 || from == to) null else minOf(from, to)..maxOf(from, to)
}

/** The stations of [line] from one end of each closed stretch to the other, in the line's order. */
fun ServiceUpdate.closedStretches(line: RailLine): List<List<String>> = gaps(line).map { line.stationIds.slice(it) }

/**
 * [closedStretches] without the track at their ends that another of its [lines] still runs on: what the map goes to. A
 * line that doesn't call where the others turn back is cut farther on, at the next station of its own.
 */
fun ServiceUpdate.focusStretches(line: RailLine, lines: List<RailLine>): List<List<String>> {
    val others = lines.filter { it.id != line.id }.map { it.stationIds to runningSegments(it) }
    // Another line runs on from [end] towards [next], though it may not get there
    fun isOpen(end: String, next: String) = others.any { (ids, running) ->
        val from = ids.indexOf(end)
        val to = ids.indexOf(next)
        if (from < 0 || to < 0) return@any false
        val following = ids[if (to > from) from + 1 else from - 1]
        running.any { end in it && following in it }
    }
    return closedStretches(line).map { stretch ->
        var rest = stretch
        while (rest.size > 1 && isOpen(rest[0], rest[1])) rest = rest.drop(1)
        while (rest.size > 1 && isOpen(rest[rest.lastIndex], rest[rest.lastIndex - 1])) rest = rest.dropLast(1)
        // All of it open to the others: it is this line's own closure
        if (rest.size > 1) rest else stretch
    }
}

/**
 * The stretches of [line] where trains run: up to the stations the closed ones begin and end at, where they turn back.
 * Empty when none do.
 */
fun ServiceUpdate.runningSegments(line: RailLine): List<List<String>> = line.segmentsAround(gaps(line))

/**
 * The stations to mark on [line]: where its trains turn back and the ones that are closed, or its two ends when the
 * change closes nothing.
 */
fun ServiceUpdate.markedStations(line: RailLine): List<String> {
    val ids = line.stationIds
    val ends = listOfNotNull(ids.firstOrNull(), ids.lastOrNull())
    if (!hasClosures) return ends
    val turns = runningSegments(line).flatMap { listOf(it.first(), it.last()) } - ends.toSet()
    return ids.filter { it in turns || it in closedStationIds }
}

/** Where what it closes on [lines] is, for the map to go to; empty when it closes nothing. */
fun ServiceUpdate.closedPlaces(lines: List<RailLine>, network: RailwayNetwork): List<TrackCoordinate> =
    (lines.flatMap { focusStretches(it, lines).flatten() } + closedStationIds).distinct().mapNotNull { id -> id.toIntOrNull()?.let(network::trackCoordinate) }
