package com.betterrail.data.status

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

// Mirrors of the server's contracts (apps/api/src/types/{service-status,station-info,station-departures}.ts; RN
// services/api/*.types.ts). Station ids are the app's "3700"-style ids. Enum fields default, so a value a newer server
// adds is read as the default (the API Json coerces it) rather than failing the whole snapshot.

/** Ordered from healthiest to most disrupted; [Unknown] sorts last (RN SERVICE_STATUS_LEVELS). */
@Serializable
enum class ServiceStatusLevel(val key: String) {
    @SerialName("goodService") GoodService("goodService"),
    @SerialName("minorDelays") MinorDelays("minorDelays"),
    @SerialName("severeDelays") SevereDelays("severeDelays"),
    @SerialName("partSuspended") PartSuspended("partSuspended"),
    @SerialName("suspended") Suspended("suspended"),
    @SerialName("noService") NoService("noService"),
    @SerialName("unknown") Unknown("unknown"),
}

/** Positive when [a] is worse than [b]. */
fun compareServiceStatusLevels(a: ServiceStatusLevel, b: ServiceStatusLevel): Int = a.ordinal - b.ordinal

/** Levels that mean the line is running but not as scheduled. */
val ServiceStatusLevel.isDisrupted: Boolean
    get() = this == ServiceStatusLevel.MinorDelays || this == ServiceStatusLevel.SevereDelays ||
        this == ServiceStatusLevel.PartSuspended || this == ServiceStatusLevel.Suspended

/** Delay thresholds (minutes) the server applies; shown in the legend. */
const val MINOR_DELAY_MINUTES = 7
const val SEVERE_DELAY_MINUTES = 15

@Serializable
enum class DisruptionKind(val key: String) {
    @SerialName("delays") Delays("delays"),
    @SerialName("cancellations") Cancellations("cancellations"),
    @SerialName("skippedStops") SkippedStops("skippedStops"),
    @SerialName("curtailment") Curtailment("curtailment"),
    @SerialName("suspension") Suspension("suspension"),
    @SerialName("extraTrains") ExtraTrains("extraTrains"),
}

@Serializable
enum class AffectedTrainStatus {
    @SerialName("delayed") Delayed,
    @SerialName("cancelled") Cancelled,
    @SerialName("curtailed") Curtailed,
    @SerialName("skippingStops") SkippingStops,
    @SerialName("added") Added,
}

/** Where a disruption was seen: the live feed, an Israel Railways announcement, or their timetable vs the schedule. */
@Serializable
enum class DisruptionSource {
    @SerialName("realtime") Realtime,
    @SerialName("announcement") Announcement,
    @SerialName("timetable") Timetable,
}

/** The ways Israel Railways offers around a disruption. */
@Serializable
enum class TransportMode(val key: String) {
    @SerialName("shuttle") Shuttle("shuttle"),
    @SerialName("bus") Bus("bus"),
    @SerialName("train") Train("train"),
    @SerialName("lightRail") LightRail("lightRail"),
    @SerialName("other") Other("other"),
}

/** A sentence in every language the app speaks. */
@Serializable
data class LocalizedText(val he: String = "", val en: String = "", val ru: String = "", val ar: String = "")

/** One way around a disruption that Israel Railways offers. */
@Serializable
data class TravelAlternative(
    val mode: TransportMode = TransportMode.Other,
    /** Whether Israel Railways says it costs nothing (shuttle buses usually do) */
    val free: Boolean = false,
    val description: LocalizedText = LocalizedText(),
)

/** A stretch by its two ends. */
@Serializable
data class TrainStretch(val fromStationId: String, val toStationId: String)

/** The train run in place of the cancelled part of another. */
@Serializable
data class ReplacementTrain(
    val trainNumber: Int,
    val originStationId: String,
    val destinationStationId: String,
    val departureTime: String,
)

@Serializable
data class AffectedTrain(
    val trainNumber: Int,
    val status: AffectedTrainStatus = AffectedTrainStatus.Delayed,
    val originStationId: String,
    val destinationStationId: String,
    /** Naive wall-clock ISO strings ("YYYY-MM-DDTHH:MM:SS"), like the timetable API */
    val departureTime: String,
    val arrivalTime: String,
    val delayMinutes: Int = 0,
    val nextStationId: String? = null,
    val actualDestinationStationId: String? = null,
    /** Where and when a partly cancelled train that starts late sets out instead */
    val actualOriginStationId: String? = null,
    val actualDepartureTime: String? = null,
    /** The stations it passes; for a partly cancelled train, the ones left without it and without its replacement */
    val skippedStationIds: List<String>? = null,
    /** Partly cancelled trains only: the stretch neither it nor its replacement runs, when there is one such stretch */
    val notRunning: TrainStretch? = null,
    /** Partly cancelled trains only */
    val replacement: ReplacementTrain? = null,
)

@Serializable
data class DisruptionSection(
    val fromStationId: String,
    val toStationId: String,
    /**
     * The stations concerned, in the line's station order: every station of the stretch for a stretch with no
     * service, only the skipped ones (not necessarily adjacent) for skipped stops.
     */
    val stationIds: List<String> = emptyList(),
)

/**
 * When an announced disruption is in force (naive wall-clock); [to] is null when open-ended, and [from] on a change in
 * force when Israel Railways doesn't say since when. [fromTimeGiven] and [toTimeGiven]: it gave the hour itself, and not
 * only a day or a part of it; missing from older servers.
 */
@Serializable
data class DisruptionValidity(
    val from: String? = null,
    val to: String? = null,
    val fromTimeGiven: Boolean = false,
    val toTimeGiven: Boolean = false,
)

@Serializable
data class Disruption(
    val id: String,
    val kind: DisruptionKind = DisruptionKind.Delays,
    val level: ServiceStatusLevel = ServiceStatusLevel.Unknown,
    /** The stretch of the line the map flags; null when it concerns the whole line or single trains */
    val section: DisruptionSection? = null,
    /** Live trains it concerns; empty for an announcement no live train has confirmed yet */
    val trains: List<AffectedTrain> = emptyList(),
    /**
     * On skipped stops: the trains are cancelled on part of their route, and the section is the stations left without
     * them
     */
    val partlyCancelled: Boolean = false,
    /** Missing from older servers, which only had the live feed */
    val source: DisruptionSource? = null,
    /** Why, as Israel Railways put it. Announcements only */
    val reason: LocalizedText? = null,
    val alternatives: List<TravelAlternative>? = null,
    /** Israel Railways' page about it */
    val link: String? = null,
    val validity: DisruptionValidity? = null,
)

@Serializable
data class LineTrainCounts(val active: Int = 0, val delayed: Int = 0, val cancelled: Int = 0, val maxDelayMinutes: Int = 0)

@Serializable
data class LineEchoName(val he: String = "", val en: String = "")

/** The server's catalogue echo, used when the app's own catalogue doesn't know the line. */
@Serializable
data class LineEcho(
    val badge: String = "",
    val color: String = "#8E8E93",
    val name: LineEchoName = LineEchoName(),
    val stationIds: List<String> = emptyList(),
)

@Serializable
data class LineStatus(
    val lineId: String,
    val level: ServiceStatusLevel = ServiceStatusLevel.Unknown,
    /** Worst first */
    val disruptions: List<Disruption> = emptyList(),
    val trains: LineTrainCounts = LineTrainCounts(),
    val line: LineEcho = LineEcho(),
) {
    /**
     * What a list row says is wrong with the line, worst first. Extra trains aren't a problem, and delays give way to
     * cancelled trains: the line's own page has both.
     */
    val headlineDisruptions: List<Disruption>
        get() {
            val problems = disruptions.filter { it.level != ServiceStatusLevel.GoodService }
            if (problems.none { it.kind == DisruptionKind.Cancellations }) return problems
            return problems.filter { it.kind != DisruptionKind.Delays }
        }
}

/**
 * How these lines are running, taken together: the worst disruption; NoService when nothing runs on any of them
 * (Shabbat, a holiday, the small hours); Unknown when a running line's state isn't known; else GoodService.
 */
fun List<LineStatus>.overallLevel(): ServiceStatusLevel {
    val running = map { it.level }.filter { it != ServiceStatusLevel.NoService }
    return when {
        running.isEmpty() -> ServiceStatusLevel.NoService
        running.any { it.isDisrupted } -> running.filter { it.isDisrupted }.maxBy { it.ordinal }
        ServiceStatusLevel.Unknown in running -> ServiceStatusLevel.Unknown
        else -> ServiceStatusLevel.GoodService
    }
}

@Serializable
data class RealtimeState(val available: Boolean = false, val updatedAt: String? = null)

@Serializable
data class AnnouncementsState(val updatedAt: String? = null)

@Serializable
data class TimetableState(val checkedAt: String? = null, val available: Boolean = false)

@Serializable
data class NetworkStatus(
    val level: ServiceStatusLevel = ServiceStatusLevel.Unknown,
    /** By level key; a map of strings so a level a newer server adds doesn't fail the snapshot */
    val counts: Map<String, Int> = emptyMap(),
)

@Serializable
enum class ServiceUpdateStatus {
    @SerialName("current") Current,
    @SerialName("upcoming") Upcoming,
}

/** A stretch of a line without trains, and where they turn back: its two ends, unless the line ends there too. */
@Serializable
data class LineClosure(val lineId: String, val section: DisruptionSection)

/**
 * A change Israel Railways announced, in force or still to come: works, a fault, more trains, a new entrance. What of
 * it a line can show is also in the line's disruptions while it lasts.
 */
@Serializable
data class ServiceUpdate(
    val id: String,
    val status: ServiceUpdateStatus = ServiceUpdateStatus.Current,
    /** In force, bad for service, and on no line: shown above the lines too */
    val prominent: Boolean = false,
    val title: LocalizedText = LocalizedText(),
    /** Why, in a few words, when Israel Railways says */
    val reason: LocalizedText? = null,
    val summary: LocalizedText = LocalizedText(),
    /** The specifics, a point each */
    val details: List<LocalizedText> = emptyList(),
    /** The lines whose trains change */
    val lineIds: List<String> = emptyList(),
    /** Where no trains run on them meanwhile */
    val closures: List<LineClosure> = emptyList(),
    /** The stations no train calls at meanwhile */
    val closedStationIds: List<String> = emptyList(),
    /** The stations it is about, whose cards show it; empty from an older server */
    val stationIds: List<String> = emptyList(),
    /** Israel Railways' own notices it was read from, by the ids they have on a station's page */
    val noticeIds: List<String> = emptyList(),
    /** The period it is in, or its next one */
    val validity: DisruptionValidity,
    /** Israel Railways' page about it */
    val link: String? = null,
)

@Serializable
data class ServiceStatusSnapshot(
    val schemaVersion: Int,
    val generatedAt: String = "",
    val serviceDate: String = "",
    val realtime: RealtimeState = RealtimeState(),
    /** When Israel Railways' announcements were last read in; missing from older servers */
    val announcements: AnnouncementsState? = null,
    /** When Israel Railways' timetable was last compared with the schedule; missing from older servers */
    val timetable: TimetableState? = null,
    val network: NetworkStatus = NetworkStatus(),
    val lines: List<LineStatus> = emptyList(),
    /** Every announced change, what is in force first, then by date; missing from older servers */
    val updates: List<ServiceUpdate>? = null,
)

// --- Station info: a station's page from Israel Railways, cleaned up by the server ---------------------------

/** Whose hours these are: the entrance's gates, the ticket office, or the customer-service desk. */
@Serializable
enum class StationHoursKind {
    @SerialName("entrance") Entrance,
    @SerialName("ticketOffice") TicketOffice,
    @SerialName("customerService") CustomerService,
}

@Serializable
data class StationHours(
    val kind: StationHoursKind = StationHoursKind.Entrance,
    /** Days of the week these hours apply to: 1 = Sunday … 7 = Saturday */
    val days: List<Int> = emptyList(),
    /** "HH:mm"; null when closed all day or open around the clock. A closing time before the opening is past midnight */
    val opens: String? = null,
    val closes: String? = null,
    /** Open around the clock */
    val allDay: Boolean = false,
    /** Closed all day */
    val closed: Boolean = false,
    /** Something the page says beside the hours ("intermittently"), as it says it */
    val note: String? = null,
)

@Serializable
data class GeoPoint(val lat: Double, val lon: Double)

@Serializable
data class StationEntrance(
    val id: Long,
    val name: String = "",
    val address: String? = null,
    val location: GeoPoint? = null,
    val hours: List<StationHours> = emptyList(),
    /** Facilities at the entrance, named as the page names them */
    val services: List<String> = emptyList(),
    /** Elevators out of service, as the page puts it; null when it says nothing */
    val inactiveElevators: String? = null,
)

/** A notice about the station on its page ("the northern entrance opens…"). */
@Serializable
data class StationNotice(
    val id: String,
    /** "dd.MM.yyyy" as the page gives it; null when missing */
    val date: String? = null,
    val header: String = "",
    val content: String = "",
    val link: String? = null,
    val type: String = "",
)

/** The whole station is closed: until when (an ISO date, or null) and what the page says about it. */
@Serializable
data class StationClosure(val until: String? = null, val text: String? = null)

@Serializable
data class StationParking(val car: String? = null, val carCost: String? = null, val bike: String? = null, val bikeCost: String? = null)

@Serializable
data class StationInfo(
    val schemaVersion: Int,
    val stationId: String,
    val locale: String = "",
    val name: String = "",
    val closed: StationClosure? = null,
    val notices: List<StationNotice> = emptyList(),
    val parking: StationParking = StationParking(),
    val entrances: List<StationEntrance> = emptyList(),
    /** The station's page on the Israel Railways site */
    val link: String = "",
    val fetchedAt: String = "",
)

// --- Station departures: the next trains calling at a station, per line and direction -----------------------

@Serializable
data class StationDeparture(
    val trainNumber: Int,
    /** The scheduled time the rider can board, as a naive wall-clock ISO string ("2026-09-13T15:42:00") */
    val time: String,
    /** Minutes late per the live feed; 0 when on time or unknown */
    val delayMinutes: Int = 0,
    /** Live platform when reported, else the scheduled one; 0 when unknown */
    val platform: Int = 0,
    /** Where the train ends; the live destination when it was curtailed */
    val destinationStationId: String = "",
    val cancelled: Boolean = false,
    /** The live feed has seen this train */
    val live: Boolean = false,
)

@Serializable
data class StationDepartureDirection(
    /** The line's terminus the trains head for */
    val towardsStationId: String,
    /** Soonest first */
    val trains: List<StationDeparture> = emptyList(),
)

@Serializable
data class StationLineDepartures(val lineId: String, val directions: List<StationDepartureDirection> = emptyList())

@Serializable
data class DeparturesRealtime(val available: Boolean = false)

@Serializable
data class StationDepartures(
    val schemaVersion: Int,
    val stationId: String,
    /** Real UTC time */
    val generatedAt: String = "",
    val realtime: DeparturesRealtime = DeparturesRealtime(),
    /** Lines with a train calling within the window, in catalogue order */
    val lines: List<StationLineDepartures> = emptyList(),
)
