package com.betterrail.data.status

import com.betterrail.data.time.IsraelTime

/** What became of a train, as the line's list filters them, in the order the filter offers them. */
enum class TrainKind {
    /** Runs only part of its route, or passes stations it should call at */
    PartlyCancelled,
    Cancelled,
    Delayed,

    /** An extra train */
    Added,
}

/** One stop along a train's scheduled route, in the order the train reaches it. */
data class TrainStop(
    val stationId: String,
    /** Whether the train (or its replacement) calls here */
    val calls: Boolean,
    /** First or last calling stop of a running stretch */
    val isEndpoint: Boolean,
    /** Whether a train runs the segment entering this station */
    val railAboveRuns: Boolean,
    /** Whether a train runs the segment leaving this station */
    val railBelowRuns: Boolean,
    /** Wall-clock time ("2026-09-10T08:30:00") to show beside the station, if any */
    val time: String? = null,
    /** The replacement train sets out from this station */
    val isReplacementStart: Boolean = false,
)

data class LineTrainEntry(val train: AffectedTrain, val kind: TrainKind) {
    /** When it leaves, on Israel's wall clock: from where it really sets out, for a train that starts late */
    val departureTime: String get() = train.actualDepartureTime ?: train.departureTime

    /** Where a train that starts late sets out instead */
    val lateOrigin: String? get() = train.actualOriginStationId?.takeIf { it != train.originStationId }

    /** Where a train that ends early ends instead */
    val earlyDestination: String? get() = train.actualDestinationStationId?.takeIf { it != train.destinationStationId }

    /**
     * The stations it passes without calling between where it really starts and ends; the ones beyond those go without
     * saying. A station [line] can't place counts as on the way.
     */
    fun skippedOnTheWay(line: RailLine?): List<String> {
        val skipped = train.skippedStationIds.orEmpty()
        if (lateOrigin == null && earlyDestination == null) return skipped
        // One unbroken stretch at an end of the route is all it leaves out
        if (train.notRunning != null) return emptyList()
        val ids = line?.stationIds.orEmpty()
        val start = ids.indexOf(lateOrigin ?: train.originStationId)
        val end = ids.indexOf(earlyDestination ?: train.destinationStationId)
        if (start < 0 || end < 0) return skipped
        return skipped.filter { id -> ids.indexOf(id).let { it < 0 || it in minOf(start, end)..maxOf(start, end) } }
    }

    /** The line's stations between the train's scheduled ends, in the order it reaches them. */
    fun route(line: RailLine): List<String> {
        val ids = line.stationIds
        val start = ids.indexOf(train.originStationId)
        val end = ids.indexOf(train.destinationStationId)
        if (start < 0 || end < 0) return ids
        return if (start <= end) ids.subList(start, end + 1) else ids.subList(end, start + 1).reversed()
    }

    /** The part of [route] the original train runs, whether or not it calls at every station there. Null if it doesn't run. */
    fun runRange(route: List<String>): IntRange? {
        if (route.isEmpty()) return null
        if (train.status == AffectedTrainStatus.Cancelled && lateOrigin == null && earlyDestination == null) return null
        val start = lateOrigin?.let(route::indexOf)?.takeIf { it >= 0 } ?: 0
        val end = earlyDestination?.let(route::indexOf)?.takeIf { it >= 0 } ?: route.lastIndex
        return minOf(start, end)..maxOf(start, end)
    }

    /** The part of [route] the replacement train runs, when there is one. */
    fun replacementRange(route: List<String>): IntRange? {
        val replacement = train.replacement ?: return null
        val start = route.indexOf(replacement.originStationId)
        val end = route.indexOf(replacement.destinationStationId)
        if (start < 0 || end < 0) return null
        return minOf(start, end)..maxOf(start, end)
    }

    /** The stretches of [route] that a train actually runs (the original train and, when present, its replacement). */
    fun runningSegments(line: RailLine): List<List<String>> {
        val ids = route(line)
        return listOfNotNull(runRange(ids), replacementRange(ids)).map { ids.subList(it.first, it.last + 1) }
    }

    /**
     * The stops of this train along [line], in travel order, ready for the train's station strip. Stations the line
     * runs through on the train's timetable are left out, unless the train itself was due there. So are the ones on the
     * part it no longer runs that it wasn't due at: nothing changed there.
     */
    fun stops(line: RailLine, rail: RailLines): List<TrainStop> {
        val ids = route(line)
        val run = runRange(ids)
        val replacement = replacementRange(ids)
        val skipped = train.skippedStationIds.orEmpty().toSet()
        val dayType = rail.dayTypeForLine(line.id, parseNaiveTime(train.departureTime) ?: IsraelTime.now())
        val passed = rail.pattern(dayType).skipped.filter { it.lineId == line.id }.map { it.stationId }.toSet() - skipped
        fun runsSegment(first: Int, second: Int): Boolean =
            (run != null && first in run && second in run) || (replacement != null && first in replacement && second in replacement)
        return ids.mapIndexedNotNull { index, id ->
            val inRun = run != null && index in run
            val inReplacement = replacement != null && index in replacement
            val isRangeEnd = index == run?.first || index == run?.last || index == replacement?.first || index == replacement?.last
            val isEnd = isRangeEnd || index == 0 || index == ids.lastIndex
            if (id in passed && !isEnd) return@mapIndexedNotNull null
            if (train.skippedStationIds != null && !inRun && !inReplacement && !isEnd && id !in skipped) return@mapIndexedNotNull null
            val calls = (inRun || inReplacement) && (id !in skipped || isRangeEnd)
            val time = when {
                index == run?.first -> departureTime
                index == replacement?.first -> train.replacement?.departureTime
                index == 0 -> train.departureTime
                // Nothing tells when the replacement gets there
                inReplacement && !inRun -> null
                index == ids.lastIndex -> train.arrivalTime.takeIf { it.isNotEmpty() }
                else -> null
            }
            TrainStop(
                stationId = id,
                calls = calls,
                isEndpoint = calls && isRangeEnd,
                railAboveRuns = index > 0 && runsSegment(index - 1, index),
                railBelowRuns = index < ids.lastIndex && runsSegment(index, index + 1),
                time = time,
                isReplacementStart = index == replacement?.first,
            )
        }
    }

    /**
     * The stations a train runs through without calling, though it was due there: the ones struck through amid running
     * track on its station strip, in the order it passes them. A map marks them, as they are easy to miss otherwise.
     */
    fun passedStops(line: RailLine, rail: RailLines): List<String> =
        stops(line, rail).filter { !it.calls && it.railAboveRuns && it.railBelowRuns }.map { it.stationId }

    /**
     * [runningSegments] without the stretches around [passedStops], from the last station the train calls at before them
     * to the next one after: where a map draws it running as usual. A station it calls at between two such stretches is a
     * segment of its own.
     */
    fun callingSegments(line: RailLine, rail: RailLines): List<List<String>> {
        val passed = passedStops(line, rail).toSet()
        val calling = stops(line, rail).filter { it.calls }.map { it.stationId }.toSet()
        return runningSegments(line).flatMap { segment ->
            val pieces = mutableListOf(mutableListOf<String>())
            for (id in segment) if (id in passed) pieces += mutableListOf<String>() else pieces.last() += id
            pieces.map { piece -> piece.dropWhile { it !in calling }.dropLastWhile { it !in calling } }.filter { it.isNotEmpty() }
        }
    }

    /**
     * The line's stations left without the train by the change to its route, in the line's order: what a map of the
     * change shows. Null for a train that is only late, or doesn't run at all.
     */
    fun missedSection(line: RailLine): DisruptionSection? {
        val missed = missedStations(line)
        return if (missed.isEmpty()) null else DisruptionSection(missed.first(), missed.last(), missed)
    }

    private fun missedStations(line: RailLine): List<String> {
        if (kind != TrainKind.PartlyCancelled) return emptyList()
        val ids = line.stationIds
        train.skippedStationIds?.let { skipped -> return ids.filter { it in skipped } }
        // A train said only to end early misses the stations after that
        val last = earlyDestination?.let(ids::indexOf) ?: -1
        val end = ids.indexOf(train.destinationStationId)
        if (last < 0 || end < 0) return emptyList()
        return if (end > last) ids.subList(last + 1, end + 1) else ids.subList(end, last)
    }
}

/**
 * The trains of a line that aren't running as scheduled, as one list in the order they leave (iOS LineTrains.swift).
 * A rider looks a train up by its time, whichever disruption it is filed under, so the line's page lists them together
 * and tells them apart by what became of each.
 */
data class LineTrains(val entries: List<LineTrainEntry>) {
    /** The kinds on the list, in the order the filter offers them */
    val kinds: List<TrainKind> get() = TrainKind.entries.filter { count(it) > 0 }

    fun count(kind: TrainKind): Int = entries.count { it.kind == kind }

    /** The trains of one kind, or all of them */
    fun entries(kind: TrainKind?): List<LineTrainEntry> = if (kind == null) entries else entries.filter { it.kind == kind }

    /** All affected trains grouped by severity (cancelled, route change, delayed, extra), keeping departure order within each group. */
    val displayEntries: List<LineTrainEntry>
        get() = entries(TrainKind.Cancelled) + entries(TrainKind.PartlyCancelled) + entries(TrainKind.Delayed) + entries(TrainKind.Added)
}

/** A train's kind as the disruption it is filed under has it. */
fun trainKind(train: AffectedTrain, disruption: Disruption): TrainKind =
    if (disruption.partlyCancelled) TrainKind.PartlyCancelled else when (train.status) {
        AffectedTrainStatus.Cancelled -> TrainKind.Cancelled
        AffectedTrainStatus.Curtailed, AffectedTrainStatus.SkippingStops -> TrainKind.PartlyCancelled
        AffectedTrainStatus.Added -> TrainKind.Added
        AffectedTrainStatus.Delayed -> TrainKind.Delayed
    }

/** Every train the line's disruptions name, once each, in the order they leave. */
fun LineStatus.trainList(): LineTrains {
    val found = LinkedHashMap<Int, LineTrainEntry>()
    for (disruption in disruptions) {
        for (train in disruption.trains) {
            val entry = LineTrainEntry(train, trainKind(train, disruption))
            // A train two disruptions name goes by the one that changes its route
            val known = found[train.trainNumber]
            if (known == null || known.kind > entry.kind) found[train.trainNumber] = entry
        }
    }
    return LineTrains(found.values.sortedWith(compareBy({ it.departureTime }, { it.train.trainNumber })))
}

/**
 * The stretches of [line] where trains still run, split around closed stretches (suspensions, curtailments, or
 * cancelled stretches). Empty when the whole line is suspended.
 */
fun LineStatus.runningSegments(line: RailLine): List<List<String>> =
    if (level == ServiceStatusLevel.Suspended) emptyList() else line.segmentsAround(disruptions.mapNotNull { it.gap(line) })

/**
 * The stretches of the line outside the [gaps], each from the last station with trains before it to the first one after
 * it, as places in [RailLine.stationIds]; one that reaches past an end of the line leaves nothing there.
 */
internal fun RailLine.segmentsAround(gaps: List<IntRange>): List<List<String>> {
    val segments = mutableListOf<List<String>>()
    var start = 0
    for (gap in gaps.sortedBy { it.first }) {
        if (gap.first > start) segments += stationIds.slice(start..gap.first)
        start = maxOf(start, gap.last)
    }
    if (start < stationIds.lastIndex) segments += stationIds.slice(start..stationIds.lastIndex)
    return segments
}

/**
 * Where it leaves [line] without trains, for [segmentsAround]. An announced suspension names the stations trains turn
 * back at; the live feed only the ones left without trains, so its gap begins and ends beside them.
 */
private fun Disruption.gap(line: RailLine): IntRange? {
    if (partlyCancelled || (!kind.stopsService && kind != DisruptionKind.Cancellations)) return null
    val section = section ?: return null
    fun places(ids: List<String>) = ids.map(line.stationIds::indexOf).filter { it >= 0 }
    val ends = places(listOf(section.fromStationId, section.toStationId))
    if (kind == DisruptionKind.Suspension && ends.size == 2 && ends[0] != ends[1]) return ends.min()..ends.max()
    val closed = if (section.stationIds.isEmpty()) ends else places(section.stationIds)
    if (closed.isEmpty()) return null
    return closed.min() - 1..closed.max() + 1
}

/**
 * It has more to tell than its trains: a stretch of the line, a reason, an end, ways around it or a page to read.
 * Where a train changes its route or skips stations is told on the train itself.
 */
val Disruption.hasNotice: Boolean
    get() {
        val toldOnTrains = partlyCancelled ||
            (kind == DisruptionKind.SkippedStops && source != DisruptionSource.Announcement && trains.isNotEmpty())
        return (section != null && !toldOnTrains) || reason != null || validity?.to != null || !alternatives.isNullOrEmpty() || link != null
    }

/**
 * The two ends of [stationIds], in the order given, when they are three or more stations in a row on the line: a long
 * list of stations reads better as where it starts and ends.
 */
fun RailLine.stationRun(stationIds: List<String>): Pair<String, String>? {
    if (stationIds.size < 3) return null
    val indices = stationIds.map(this.stationIds::indexOf).sorted()
    if (indices.first() < 0 || indices.last() - indices.first() != indices.size - 1) return null
    return stationIds.first() to stationIds.last()
}

/**
 * [stationIds], in the order given, broken up where they aren't neighbours on the line: trains call as usual at the
 * stations between two rows.
 */
fun RailLine.stationRows(stationIds: List<String>): List<List<String>> {
    val rows = mutableListOf<MutableList<String>>()
    var previous = -1
    for (id in stationIds) {
        val index = this.stationIds.indexOf(id)
        if (index >= 0 && previous >= 0 && kotlin.math.abs(index - previous) == 1) rows.last() += id else rows += mutableListOf(id)
        previous = index
    }
    return rows
}
