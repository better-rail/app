package com.betterrail.data.status

/** What became of a train, as the line's list filters them, in the order the filter offers them. */
enum class TrainKind {
    /** Runs only part of its route, or passes stations it should call at */
    PartlyCancelled,
    Cancelled,
    Delayed,

    /** An extra train */
    Added,
}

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
}

/** The end of the line several trains don't run to or from: between two stations, one of them a terminus. */
data class MissedStretch(val fromStationId: String, val toStationId: String)

/** The trains of the list that head one way along the line. */
data class TrainDirection(
    /** The line's terminus they head towards; a train's own destination when the line can't say */
    val towardsStationId: String,
    val entries: List<LineTrainEntry>,
)

/**
 * The trains of a line that aren't running as scheduled, as one list in the order they leave (iOS LineTrains.swift).
 * A rider looks a train up by its time, whichever disruption it is filed under, so the line's page lists them together
 * and tells them apart by what became of each.
 */
data class LineTrains(
    val entries: List<LineTrainEntry>,
    /** Null unless at least two trains leave out one unbroken end of the line */
    val stretch: MissedStretch? = null,
) {
    /** The kinds on the list, in the order the filter offers them */
    val kinds: List<TrainKind> get() = TrainKind.entries.filter { count(it) > 0 }

    fun count(kind: TrainKind): Int = entries.count { it.kind == kind }

    /** The trains of one kind, or all of them */
    fun entries(kind: TrainKind?): List<LineTrainEntry> = if (kind == null) entries else entries.filter { it.kind == kind }
}

/**
 * [entries] by the way they head along [line], the direction the line's name reads first. A rider looks for a train
 * among those going their way, and a list sorted only by time made them skip every other row.
 */
fun directionsOf(entries: List<LineTrainEntry>, line: RailLine?, among: List<LineTrainEntry> = entries): List<TrainDirection> {
    val ids = line?.stationIds.orEmpty()
    fun along(train: AffectedTrain): String? {
        val from = ids.indexOf(train.originStationId)
        val to = ids.indexOf(train.destinationStationId)
        return if (from < 0 || to < 0 || from == to) null else if (to > from) ids.last() else ids.first()
    }
    // A train that leaves the line's stations goes the way of the trains whose numbers are odd or even like its own
    val byParity = among.mapNotNull { entry -> along(entry.train)?.let { entry.train.trainNumber % 2 to it } }.toMap()
    return entries
        .groupBy { along(it.train) ?: byParity[it.train.trainNumber % 2] ?: it.train.destinationStationId }
        .map { (station, trains) -> TrainDirection(station, trains) }
        .sortedByDescending { ids.indexOf(it.towardsStationId) }
}

/** A train's kind as the disruption it is filed under has it. */
fun trainKind(train: AffectedTrain, disruption: Disruption): TrainKind =
    if (disruption.partlyCancelled) TrainKind.PartlyCancelled else when (train.status) {
        AffectedTrainStatus.Cancelled -> TrainKind.Cancelled
        AffectedTrainStatus.Curtailed, AffectedTrainStatus.SkippingStops -> TrainKind.PartlyCancelled
        AffectedTrainStatus.Added -> TrainKind.Added
        AffectedTrainStatus.Delayed -> TrainKind.Delayed
    }

/** Every train the line's disruptions name, once each, in the order they leave. With [line], the stretch several leave out. */
fun LineStatus.trainList(line: RailLine?): LineTrains {
    val found = LinkedHashMap<Int, LineTrainEntry>()
    for (disruption in disruptions) {
        for (train in disruption.trains) {
            val entry = LineTrainEntry(train, trainKind(train, disruption))
            // A train two disruptions name goes by the one that changes its route
            val known = found[train.trainNumber]
            if (known == null || known.kind > entry.kind) found[train.trainNumber] = entry
        }
    }
    val entries = found.values.sortedWith(compareBy({ it.departureTime }, { it.train.trainNumber }))
    return LineTrains(entries, line?.let { stretchOf(entries, it) })
}

private fun stretchOf(entries: List<LineTrainEntry>, line: RailLine): MissedStretch? {
    val ids = line.stationIds
    val ranges = entries.mapNotNull { entry ->
        val gap = entry.train.notRunning?.takeIf { entry.kind == TrainKind.PartlyCancelled } ?: return@mapNotNull null
        val from = ids.indexOf(gap.fromStationId)
        val to = ids.indexOf(gap.toStationId)
        if (from < 0 || to < 0 || from == to) null else minOf(from, to)..maxOf(from, to)
    }.sortedBy { it.first }
    if (ranges.size < 2) return null
    var whole = ranges.first()
    for (range in ranges.drop(1)) {
        // Two separate stretches aren't one end of the line
        if (range.first > whole.last) return null
        whole = whole.first..maxOf(whole.last, range.last)
    }
    val atStart = whole.first == 0
    if (atStart == (whole.last == ids.lastIndex)) return null
    return MissedStretch(
        fromStationId = ids[if (atStart) whole.first else whole.last],
        toStationId = ids[if (atStart) whole.last else whole.first],
    )
}

/**
 * It has more to tell than its trains: a stretch of the line, a reason, an end, ways around it or a page to read.
 * A partly cancelled train's stretch is told on the train itself.
 */
val Disruption.hasNotice: Boolean
    get() = (section != null && !partlyCancelled) || reason != null || validity?.to != null || !alternatives.isNullOrEmpty() || link != null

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
