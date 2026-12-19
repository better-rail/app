package com.betterrail.data.buses

import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.BusRecentsData
import com.betterrail.data.prefs.RecentBusLine
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.map
import kotlinx.serialization.Serializable
import retrofit2.http.GET
import retrofit2.http.Path
import retrofit2.http.Query
import javax.inject.Inject
import javax.inject.Singleton

// The server's `/stations/:id/buses` (apps/api `requests/station-buses.ts`): the buses leaving a train station's stops in
// the 30 minutes from a time, from Israel Railways' onward-transport ("תחבורת המשך") data. iOS: `Buses/` in BetterRailKit.

@Serializable
data class BusStop(
    /** The stop's public code, as printed on its sign */
    val code: String,
    val name: String = "",
    /** Metres from the train station in a straight line; null when the stop has no coordinates */
    val distance: Int? = null,
    val lat: Double = 0.0,
    val lon: Double = 0.0,
) {
    /** The server sends 0, 0 for a stop it couldn't place */
    val hasLocation: Boolean get() = lat != 0.0 || lon != 0.0

    /** Whole minutes on foot from the station, at [BusWalk.METRES_PER_MINUTE]; null when the server has no distance */
    val walkMinutes: Int? get() = distance?.let(BusWalk::minutes)
}

object BusWalk {
    /** An unhurried walk with a bag, through a station's exits; the distances are in a straight line */
    const val METRES_PER_MINUTE = 80.0

    /** At least a minute, rounded up */
    fun minutes(distance: Int): Int = maxOf(1, kotlin.math.ceil(distance / METRES_PER_MINUTE).toInt())
}

@Serializable
data class BusDeparture(
    /** The same for every departure of a line in one direction */
    val lineId: String,
    /** The line number as riders know it ("60א") */
    val line: String,
    val operator: String? = null,
    /** Where the bus ends; empty when the rail API doesn't name it */
    val destination: String = "",
    val stopCode: String,
    /** The expected departure, epoch ms */
    val time: Long,
    /** By the timetable */
    val scheduledTime: Long? = null,
    /** The bus is on the road, so [time] is a prediction from its position */
    val live: Boolean = false,
    /** The Ministry of Transport's id of this route (GTFS `route_id`): one direction and variant of the line */
    val routeId: String? = null,
    /** The operator's brand colour, "#RRGGBB", for the line's badge */
    val color: String? = null,
    /** The last stop's place; null when unknown */
    val destinationLat: Double? = null,
    val destinationLon: Double? = null,
)

@Serializable
data class StationBuses(
    val stationId: Int,
    /** The start of the 30-minute window the departures cover, epoch ms */
    val time: Long,
    /** The stops that have a departure, nearest first */
    val stops: List<BusStop> = emptyList(),
    /** By time */
    val departures: List<BusDeparture> = emptyList(),
)

interface BusesService {
    @GET("stations/{id}/buses")
    suspend fun buses(@Path("id") stationId: Int, @Query("time") time: Long, @Query("locale") locale: String): StationBuses
}

/** [time] is the train's arrival (epoch ms), which the server clamps to now once it has passed. */
data class StationBusesKey(val stationId: Int, val time: Long, val locale: String) : QueryKey {
    override val queryName get() = "stationBuses"
}

/** A line's departures from one stop, by time. The board's rows open it in other apps. */
data class BusLine(
    /** `BusDeparture.lineId` */
    val id: String,
    val line: String,
    val operator: String?,
    val destination: String,
    /** The stop its departures leave from */
    val stopCode: String,
    /** By time, not empty */
    val departures: List<BusDeparture>,
    /** The operator's brand colour, "#RRGGBB"; null when unknown */
    val color: String? = null,
)

/** One row of the departure board: a departure, and the same line's next ones from the same stop. */
data class BoardRow(
    /** The row's departure first */
    val line: BusLine,
    /** Null when the server didn't list the stop */
    val stop: BusStop?,
    /** Whole minutes from the board's start (the train's arrival, or now once it arrived) to the departure */
    val minutes: Int,
    /** The walk to the stop is shorter than the wait, so the rider makes it */
    val isCatchable: Boolean,
) {
    val id: String get() = "${line.id}|${line.stopCode}|${departure.time}"
    val departure: BusDeparture get() = line.departures.first()

    /** The same line's next departures from the stop */
    val later: List<BusDeparture> get() = line.departures.drop(1)
}

/** A line's next departure as a tile in route details: its number, colour and how soon it leaves. */
data class BusChip(
    val id: String,
    val line: String,
    /** The operator's brand colour, "#RRGGBB" */
    val color: String?,
    val time: Long,
    /** Whole minutes from the board's start, as [BoardRow.minutes] */
    val minutes: Int,
    val live: Boolean,
)

/** What route details says under the destination station. */
sealed interface BusSummary {
    /** Nothing worth a row: still loading, failed, or the train arrived long ago */
    data object Hidden : BusSummary

    /** The train is further ahead than the server has bus times for */
    data object Later : BusSummary

    /** The server has times then, and no bus leaves in the window */
    data object None : BusSummary

    /** [lines] lines leave in the window; [next] is each one's next catchable departure, the rider's recent lines first, then by time */
    data class Departures(val lines: Int, val next: List<BusChip>) : BusSummary
}

/** The departure board from the server's departures, and route details' summary of it: iOS's `BusLines`. */
object BusLines {
    /** How many lines route details shows as tiles */
    const val TILES_SHOWN = 6

    /** How many recent lines a station keeps */
    const val RECENTS_KEPT = 6

    /** How many of a line's next departures a row adds after its own */
    const val LATER_SHOWN = 2

    /** A train that arrived longer ago than this has no buses worth showing */
    private const val PAST_LIMIT_MS = 30 * 60_000L

    /** The server has nothing further ahead than this */
    private const val HORIZON_MS = 24 * 60 * 60_000L

    /**
     * SIRI, the live feed behind the times, sees a few hours ahead: an empty answer for an arrival further than this says
     * the times aren't out yet, not that no bus runs
     */
    private const val LIVE_HORIZON_MS = 90 * 60_000L

    /**
     * The board, by departure time. A line that calls at several of the station's stops is listed from the nearest one:
     * the same bus passes them minutes apart, and would otherwise show twice. A line's departures the rider can't walk
     * to in time each get a row of their own, and the rest one row together, so a missed bus doesn't hide the next one.
     */
    fun board(buses: StationBuses): List<BoardRow> {
        val stops = HashMap<String, BusStop>()
        buses.stops.forEach { stops.putIfAbsent(it.code, it) }
        val start = buses.time
        val rows = ArrayList<Pair<BoardRow, Int>>()
        lines(buses).forEachIndexed { order, line ->
            val stop = stops[line.stopCode]
            val walk = (stop?.walkMinutes ?: 0) * 60_000L
            fun row(departures: List<BusDeparture>, catchable: Boolean): BoardRow {
                val minutes = maxOf(0, Math.floorDiv(departures.first().time - start, 60_000L).toInt())
                return BoardRow(line.copy(departures = departures), stop, minutes, catchable)
            }
            val (catchable, missed) = line.departures.partition { it.time - start >= walk }
            missed.forEach { rows += row(listOf(it), catchable = false) to order }
            if (catchable.isNotEmpty()) rows += row(catchable.take(1 + LATER_SHOWN), catchable = true) to order
        }
        // Two leaving the same minute keep the server's order
        return rows.sortedWith(compareBy({ it.first.departure.time }, { it.second })).map { it.first }
    }

    /**
     * Route details' row for the destination station, given the train's [arrival] and [now] (epoch ms). [buses] is null
     * until the answer is in, and after it failed.
     */
    fun summary(buses: StationBuses?, arrival: Long, now: Long, recents: List<RecentBusLine> = emptyList()): BusSummary {
        val ahead = arrival - now
        if (ahead > HORIZON_MS) return BusSummary.Later
        if (ahead < -PAST_LIMIT_MS || buses == null) return BusSummary.Hidden
        val rows = board(buses)
        if (rows.isEmpty()) return if (ahead > LIVE_HORIZON_MS) BusSummary.Later else BusSummary.None
        val next = rows.filter { it.isCatchable }.distinctBy { it.line.id }
        val recent = recents.map { it.id }.toSet()
        // Stable: each group keeps its time order
        val (mine, rest) = next.partition { it.line.id in recent }
        val tiles = (mine + rest).take(TILES_SHOWN).map {
            BusChip(it.line.id, it.line.line, it.line.color, it.departure.time, it.minutes, it.departure.live)
        }
        return BusSummary.Departures(rows.map { it.line.id }.toSet().size, tiles)
    }

    /**
     * The answer narrowed to what the rider typed: lines whose number starts with it, or whose destination or operator
     * has it. An empty search keeps everything.
     */
    fun search(buses: StationBuses, query: String): StationBuses {
        val text = query.trim()
        if (text.isEmpty()) return buses
        return buses.copy(
            departures = buses.departures.filter {
                it.line.startsWith(text, ignoreCase = true) ||
                    it.destination.contains(text, ignoreCase = true) ||
                    it.operator?.contains(text, ignoreCase = true) == true
            },
        )
    }

    /** Puts the line first among the station's recent ones, keeping [RECENTS_KEPT]. */
    fun remember(recents: List<RecentBusLine>, line: BusLine): List<RecentBusLine> =
        (listOf(RecentBusLine(line.id, line.line)) + recents.filter { it.id != line.id }).take(RECENTS_KEPT)

    /**
     * The time to ask the server for, given the train's arrival (both epoch ms): null when the train arrived more than
     * half an hour ago or arrives more than a day from now, when there's nothing worth showing.
     */
    fun askTime(arrival: Long, now: Long): Long? = when {
        arrival < now - PAST_LIMIT_MS -> null
        arrival > now + HORIZON_MS -> null
        else -> arrival
    }

    /** Each line's departures from its nearest stop, in the order the server first listed the line */
    private fun lines(buses: StationBuses): List<BusLine> {
        val stopOrder = HashMap<String, Int>()
        buses.stops.forEachIndexed { index, stop -> stopOrder.putIfAbsent(stop.code, index) }
        // groupBy keeps the order lines first appear in
        return buses.departures.groupBy { it.lineId }.values.map { departures ->
            // The stops come nearest first; one the server didn't list counts as the farthest
            val nearest = departures.minBy { stopOrder[it.stopCode] ?: Int.MAX_VALUE }.stopCode
            val sorted = departures.filter { it.stopCode == nearest }.sortedBy { it.time }
            val first = sorted.first()
            BusLine(first.lineId, first.line, first.operator, first.destination, first.stopCode, sorted, first.color)
        }
    }
}

/** A line badge's fill from the server's "#RRGGBB", and whether dark text reads on it. */
object BusBadge {
    /** 0xRRGGBB; null for a missing colour or anything that isn't "#RRGGBB" */
    fun rgb(hex: String?): Int? {
        if (hex == null || hex.length != 7 || hex[0] != '#') return null
        val digits = hex.substring(1)
        if (!digits.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) return null
        return digits.toInt(16)
    }

    /** Perceived brightness: dark text on a yellow, white on the rest */
    fun isBright(rgb: Int): Boolean {
        val red = ((rgb shr 16) and 0xFF) / 255.0
        val green = ((rgb shr 8) and 0xFF) / 255.0
        val blue = (rgb and 0xFF) / 255.0
        return 0.299 * red + 0.587 * green + 0.114 * blue > 0.68
    }
}

/** A station's bus departures and the lines the rider opened there lately. */
@Singleton
class BusesRepository @Inject constructor(
    private val service: BusesService,
    private val client: QueryClient,
    private val stores: AppStores,
) {
    /** Refreshed every minute while shown: buses move by the minute, and the server keeps an answer for 30 seconds. */
    fun departures(stationId: Int, time: Long, locale: String): Flow<QueryState<StationBuses>> =
        client.observe(StationBusesKey(stationId, time, locale), OPTIONS) { service.buses(stationId, time, locale) }

    fun retry() = client.invalidate { it is StationBusesKey }

    /** The lines the rider opened lately at this train station, most recent first. */
    fun recents(stationId: Int): Flow<List<RecentBusLine>> =
        stores.busRecents.data.catch { emit(BusRecentsData()) }.map { it.stations[stationId.toString()].orEmpty() }

    /** Puts the line first among the station's recent ones */
    suspend fun remember(stationId: Int, line: BusLine) {
        val key = stationId.toString()
        stores.busRecents.updateData { current ->
            current.copy(stations = current.stations + (key to BusLines.remember(current.stations[key].orEmpty(), line)))
        }
    }

    private companion object {
        val OPTIONS = QueryOptions(staleTime = 30_000L, refetchInterval = 60_000L, retry = { failures, _ -> failures < 2 })
    }
}
