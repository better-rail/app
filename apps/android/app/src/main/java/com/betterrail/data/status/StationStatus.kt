package com.betterrail.data.status

import java.time.DayOfWeek
import java.time.LocalDateTime

// A station's status from the network's (RN screens/service-status/{station-status,day-type}.ts): which lines call
// there today, how each is doing, the disruptions that name the station, and how its own next trains are running.

data class StationLineStatus(
    val line: RailLine,
    /** What the server said about the line; null when the snapshot has no entry for it */
    val status: LineStatus?,
    val level: ServiceStatusLevel,
)

data class StationStatus(
    /** The station's headline level; null while it waits on the station's next trains to say */
    val level: ServiceStatusLevel?,
    /** The lines calling at the station on the day's timetable, in catalogue order */
    val lines: List<StationLineStatus>,
    /** The disruptions that name the station, worst first */
    val disruptions: List<Disruption>,
    /** A cancelled train is behind the headline. A lone one is filed under severe delays, so the level can't say it. */
    val hasCancelledTrains: Boolean,
) {
    /** The lines the card lists: the ones with trains now or soon, or whose state isn't known */
    val runningLines: List<StationLineStatus> get() = lines.filter { it.level != ServiceStatusLevel.NoService }
}

/** The lines with trains now or soon, or whose state isn't known. */
val ServiceStatusSnapshot.runningLines: List<LineStatus> get() = lines.filter { it.level != ServiceStatusLevel.NoService }

/**
 * The lines the status list shows: the running ones, then the ones without service. None when nothing runs at all (the
 * small hours, the weekend), which the list says in a line.
 */
val ServiceStatusSnapshot.listedLines: List<LineStatus>
    get() {
        val running = runningLines
        return if (running.isEmpty()) emptyList() else running + lines.filter { it.level == ServiceStatusLevel.NoService }
    }

/**
 * The station's headline the way the card colours it: green when all is well, orange for delays, red for
 * cancellations and suspended stretches, a colour of its own for works Israel Railways announced, and grey when the
 * station is closed, nothing runs, or nothing is known.
 */
enum class StationStatusKind(val key: String) {
    Good("good"),
    Delays("delays"),
    Cancellations("cancellations"),
    Planned("planned"),
    NoService("noService"),
    Closed("closed"),
    Unknown("unknown"),
}

/** When the night timetable gives way to the morning one (04:30), in minutes past midnight. */
const val NIGHT_UNTIL_MINUTES = 4 * 60 + 30

/** The timetable in force at [now], Israel's wall clock (RN rail-map-model.ts `currentDayType`). */
fun currentDayType(now: LocalDateTime): DayType {
    // The small hours after a Sunday–Thursday: the night trains, until the morning service starts
    val weekday = now.dayOfWeek
    if (weekday in DayOfWeek.MONDAY..DayOfWeek.FRIDAY && now.hour * 60 + now.minute < NIGHT_UNTIL_MINUTES) return DayType.Night
    val serviceDay = now.minusHours(3).dayOfWeek
    return if (serviceDay == DayOfWeek.FRIDAY || serviceDay == DayOfWeek.SATURDAY) DayType.Weekend else DayType.Weekday
}

/** The lines that call at the station on the day's timetable (not the ones that only run through it). */
fun RailLines.linesCallingAt(stationId: String, dayType: DayType): List<RailLine> {
    val pattern = pattern(dayType)
    val skipped = pattern.skipped.filter { it.stationId == stationId }.map { it.lineId }.toSet()
    return lines.filter { it.id in pattern.lines && stationId in it.stationIds && it.id !in skipped }
}

/** The day's timetable the line runs on: today's if it does, else the first it runs on. */
fun RailLines.dayTypeForLine(lineId: String, now: LocalDateTime): DayType {
    val today = currentDayType(now)
    val runsOn = { type: DayType -> lineId in pattern(type).lines }
    if (runsOn(today)) return today
    return DAY_TYPES.firstOrNull(runsOn) ?: today
}

/** The day's timetable a line calls at the station on: today's if one does, else the first one does. */
fun RailLines.dayTypeForStation(stationId: String, now: LocalDateTime): DayType {
    val today = currentDayType(now)
    if (linesCallingAt(stationId, today).isNotEmpty()) return today
    return DAY_TYPES.firstOrNull { linesCallingAt(stationId, it).isNotEmpty() } ?: today
}

private fun worst(levels: List<ServiceStatusLevel>): ServiceStatusLevel? = levels.maxByOrNull { it.ordinal }

/** How far ahead the station's own trains count towards its headline. */
private const val NEXT_TRAINS_HORIZON_MINUTES = 60L

/** Late trains it takes, among those, before the station has delays; one train badly late is enough alone. */
private const val LATE_TRAINS_FOR_DELAYS = 2

/**
 * Whether a disruption is about single live trains rather than a stretch of the line: the delays, and a lone
 * cancellation, whole or in part. Those can be anywhere on the line, so a station only goes by its own next trains.
 */
private fun Disruption.isAboutTrains() = partlyCancelled || (section == null && source != DisruptionSource.Announcement)

/** A naive wall-clock ISO string ("2026-09-13T15:42:00"), or null when it doesn't read as one. */
fun parseNaiveTime(time: String): LocalDateTime? = runCatching { LocalDateTime.parse(time.take(19)) }.getOrNull()

/** The trains near enough to count towards the station's headline. */
private fun nextTrains(departures: StationDepartures, now: LocalDateTime): List<StationDeparture> {
    val horizon = now.plusMinutes(NEXT_TRAINS_HORIZON_MINUTES)
    return departures.lines.flatMap { line -> line.directions.flatMap { it.trains } }
        .filter { train -> parseNaiveTime(train.time)?.let { !it.isAfter(horizon) } ?: false }
}

/**
 * How the trains about to call at the station are running, the way the board on its card shows them: a cancelled
 * train, or one badly late, is severe; two or more cancelled leave the station part suspended; a few late trains are
 * delays. A single train a few minutes late is not the station's news.
 */
fun nextTrainsLevel(departures: StationDepartures, now: LocalDateTime): ServiceStatusLevel? {
    val soon = nextTrains(departures, now)
    val cancelled = soon.filter { it.cancelled }
    val late = soon.filter { !it.cancelled && it.delayMinutes >= MINOR_DELAY_MINUTES }
    if (cancelled.size >= 2) return ServiceStatusLevel.PartSuspended
    if (cancelled.size == 1 || late.any { it.delayMinutes >= SEVERE_DELAY_MINUTES }) return ServiceStatusLevel.SevereDelays
    if (late.size >= LATE_TRAINS_FOR_DELAYS) return ServiceStatusLevel.MinorDelays
    return null
}

/** The station's departures as they load: not in yet, or known to be unavailable, or in. */
sealed interface DeparturesState {
    data object Loading : DeparturesState
    data object Unavailable : DeparturesState
    data class Loaded(val departures: StationDepartures) : DeparturesState
}

/**
 * The station's headline: what names it, with how its own next trains run; else the worst of what its lines have
 * elsewhere; else how its lines are. Delays and single cancellations on a line count only through the station's own
 * trains; when those are not in yet it waits (null), and when they can't be had it falls back to the lines'.
 */
private fun headline(
    lines: List<StationLineStatus>,
    disruptions: List<Disruption>,
    departures: DeparturesState,
    now: LocalDateTime,
): ServiceStatusLevel? {
    val lineDisruptions = lines.flatMap { it.status?.disruptions.orEmpty() }
    val aboutTrains = lineDisruptions.filter { it.isAboutTrains() && it.level.isDisrupted }
    val known = (departures as? DeparturesState.Loaded)?.departures?.takeIf { it.realtime.available }

    val ownTrains = known?.let { nextTrainsLevel(it, now) }
    val here = worst((disruptions.filterNot { it.isAboutTrains() }.map { it.level } + listOfNotNull(ownTrains)).filter { it.isDisrupted })
    if (here != null) return here
    if (departures == DeparturesState.Loading && aboutTrains.isNotEmpty()) return null

    val elsewhere = worst(
        (if (known != null) lineDisruptions.filterNot { it.isAboutTrains() }.map { it.level } else lines.map { it.level }).filter { it.isDisrupted },
    )
    if (elsewhere != null) return elsewhere
    if (lines.any { it.level == ServiceStatusLevel.GoodService || (known != null && it.level.isDisrupted) }) return ServiceStatusLevel.GoodService
    if (lines.isNotEmpty() && lines.all { it.level == ServiceStatusLevel.NoService }) return ServiceStatusLevel.NoService
    return ServiceStatusLevel.Unknown
}

/**
 * Whether one of the station's own next trains is cancelled; without its board, whether the lines' level it falls back
 * to counts a lone cancellation.
 */
private fun hasCancelledTrains(
    lines: List<StationLineStatus>,
    disruptions: List<Disruption>,
    departures: DeparturesState,
    now: LocalDateTime,
): Boolean {
    val known = (departures as? DeparturesState.Loaded)?.departures?.takeIf { it.realtime.available }
    if (known != null) return nextTrains(known, now).any { it.cancelled }
    if (disruptions.any { !it.isAboutTrains() && it.level.isDisrupted }) return false
    return lines.any { line ->
        line.status?.disruptions.orEmpty().any { (it.kind == DisruptionKind.Cancellations || it.partlyCancelled) && it.level == ServiceStatusLevel.SevereDelays }
    }
}

/** The disruptions of every line in the snapshot that name the station, once each, worst first. */
fun stationDisruptions(snapshot: ServiceStatusSnapshot?, stationId: String): List<Disruption> {
    if (snapshot == null) return emptyList()
    val seen = HashSet<String>()
    val found = ArrayList<Disruption>()
    for (line in snapshot.lines) {
        for (disruption in line.disruptions) {
            val section = disruption.section ?: continue
            if (stationId !in section.stationIds) continue
            if (seen.add("${disruption.id}:${section.fromStationId}-${section.toStationId}")) found += disruption
        }
    }
    // Stable, so equal levels keep the snapshot's order, as JS sort does
    return found.sortedByDescending { it.level.ordinal }
}

fun RailLines.stationStatus(
    snapshot: ServiceStatusSnapshot?,
    stationId: String,
    dayType: DayType,
    departures: DeparturesState,
    /** Israel's wall clock, as the departures' naive times read */
    now: LocalDateTime,
): StationStatus {
    val lines = linesCallingAt(stationId, dayType).map { line ->
        val status = snapshot?.lines?.firstOrNull { it.lineId == line.id }
        // A line the snapshot leaves out has no trains right now; with no snapshot at all, nothing is known
        val level = if (snapshot != null) status?.level ?: ServiceStatusLevel.NoService else ServiceStatusLevel.Unknown
        StationLineStatus(line, status, level)
    }
    val disruptions = stationDisruptions(snapshot, stationId)
    return StationStatus(
        level = headline(lines, disruptions, departures, now),
        lines = lines,
        disruptions = disruptions,
        hasCancelledTrains = hasCancelledTrains(lines, disruptions, departures, now),
    )
}

/** Null while the headline waits on the station's next trains. */
fun stationStatusKind(status: StationStatus, stationClosed: Boolean = false): StationStatusKind? {
    if (stationClosed) return StationStatusKind.Closed
    val level = status.level ?: return null
    // Works Israel Railways announced are planned, whatever their level, once they are the worst of what names the station
    val worstNamed = status.disruptions.firstOrNull { it.level.isDisrupted }
    if (worstNamed?.source == DisruptionSource.Announcement) return StationStatusKind.Planned
    return when (level) {
        ServiceStatusLevel.GoodService -> StationStatusKind.Good
        ServiceStatusLevel.MinorDelays -> StationStatusKind.Delays
        ServiceStatusLevel.SevereDelays -> if (status.hasCancelledTrains) StationStatusKind.Cancellations else StationStatusKind.Delays
        ServiceStatusLevel.PartSuspended, ServiceStatusLevel.Suspended -> StationStatusKind.Cancellations
        ServiceStatusLevel.NoService -> StationStatusKind.NoService
        ServiceStatusLevel.Unknown -> StationStatusKind.Unknown
    }
}

/** A stop on a line's strip: a station the line calls at on the day's timetable (RN line-stations.tsx `lineStops`). */
data class LineStop(
    val stationId: String,
    /** A fifth or more of the line's trains run through without calling */
    val irregular: Boolean,
    /** The worst disruption naming the station, if any */
    val level: ServiceStatusLevel?,
    /** The partly cancelled trains that no longer call here, when nothing worse names the station */
    val missedBy: List<Int> = emptyList(),
    /** A tenth or more of the line's trains start or end here, short of the line's own end */
    val shortTerminal: Boolean = false,
)

fun RailLines.lineStops(line: RailLine, status: LineStatus?, dayType: DayType): List<LineStop> {
    val pattern = pattern(dayType)
    val skipped = pattern.skipped.filter { it.lineId == line.id }.map { it.stationId }.toSet()
    val irregular = pattern.irregular.filter { it.lineId == line.id }.map { it.stationId }.toSet()
    val shortTerminals = pattern.terminals.filter { it.lineId == line.id }.map { it.stationId }.toSet()
    val levels = HashMap<String, ServiceStatusLevel>()
    val missedBy = HashMap<String, List<Int>>()
    for (disruption in status?.disruptions.orEmpty()) {
        // Extra trains are good news, not something to flag on a station
        if (disruption.level == ServiceStatusLevel.GoodService) continue
        val section = disruption.section ?: continue
        for (stationId in section.stationIds) {
            val known = levels[stationId]
            if (known != null && compareServiceStatusLevels(disruption.level, known) <= 0) continue
            levels[stationId] = disruption.level
            missedBy[stationId] =
                if (disruption.partlyCancelled) disruption.trains.filter { stationId in it.skippedStationIds.orEmpty() }.map { it.trainNumber }
                else emptyList()
        }
    }
    return line.stationIds.filter { it !in skipped }.map { LineStop(it, it in irregular, levels[it], missedBy[it].orEmpty(), it in shortTerminals) }
}
