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
    (lines.flatMap { closedStretches(it).flatten() } + closedStationIds).distinct().mapNotNull { id -> id.toIntOrNull()?.let(network::trackCoordinate) }
