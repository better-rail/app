package com.betterrail.data.buses

import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.BusLinesData
import com.betterrail.data.prefs.SavedBusLine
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

/** A line at one of the station's stops, with its departures there in the window, by time. */
data class BusLine(
    val id: String,
    val line: String,
    val operator: String?,
    val destination: String,
    /** The stop its departures leave from; empty for a saved line with none */
    val stopCode: String,
    val departures: List<BusDeparture>,
    /** The operator's brand colour, "#RRGGBB"; null when unknown, and for a saved line without departures */
    val color: String? = null,
)

data class BusStopSection(val stop: BusStop, val lines: List<BusLine>)

/** One of the rider's lines in route details: only its number and next departure. */
data class BusChip(val lineId: String, val line: String, val time: Long, val live: Boolean, val color: String? = null)

/** What route details shows under the destination station. */
sealed interface InlineBuses {
    /** Nothing: no answer yet, or an answer without any departure */
    data object Hidden : InlineBuses

    /** Buses leave the station, and the rider hasn't chosen lines: they're asked to, rather than listing every line */
    data object Prompt : InlineBuses

    data class Lines(val chips: List<BusChip>) : InlineBuses

    /** Buses leave in the window, but none of the rider's lines */
    data object NoDepartures : InlineBuses
}

/** The bus lines' logic, the same as iOS's `BusLines`. */
object BusLines {
    const val MAX_CHIPS = 6
    private const val PAST_LIMIT_MS = 30 * 60_000L
    private const val HORIZON_MS = 24 * 60 * 60_000L

    /** Each stop with a departure, in the server's order (nearest first), and its lines by their first departure. */
    fun stopSections(buses: StationBuses): List<BusStopSection> = buses.stops.mapNotNull { stop ->
        val departures = buses.departures.filter { it.stopCode == stop.code }.sortedBy { it.time }
        if (departures.isEmpty()) return@mapNotNull null
        // groupBy keeps the order lines first appear in, which is by first departure
        BusStopSection(stop, departures.groupBy { it.lineId }.values.map { lineOf(it) })
    }

    /**
     * The rider's lines: those with a departure in the window first, by their next departure, then the others in the
     * order they were saved, as saved. A line that calls at several of the station's stops is listed from the nearest
     * one: the same bus passes them a minute apart, and would otherwise count as two departures. Two lines leaving the
     * same minute keep the order they were saved in.
     */
    fun myLines(buses: StationBuses, saved: List<SavedBusLine>): List<BusLine> {
        val stopOrder = HashMap<String, Int>()
        buses.stops.forEachIndexed { index, stop -> stopOrder.putIfAbsent(stop.code, index) }
        val leaving = ArrayList<BusLine>()
        val idle = ArrayList<BusLine>()
        for (line in saved) {
            val departures = buses.departures.filter { it.lineId == line.id }
            // The stops come nearest first; one the server didn't list counts as the farthest
            val nearest = departures.minByOrNull { stopOrder[it.stopCode] ?: Int.MAX_VALUE }?.stopCode
            if (nearest == null) {
                idle += BusLine(line.id, line.line, null, line.destination, "", emptyList())
            } else {
                leaving += lineOf(departures.filter { it.stopCode == nearest }.sortedBy { it.time })
            }
        }
        return leaving.sortedBy { it.departures.first().time } + idle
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

    /** Removes the line when it's saved, else adds it at the end. */
    fun toggle(saved: List<SavedBusLine>, line: BusLine): List<SavedBusLine> =
        if (saved.any { it.id == line.id }) saved.filter { it.id != line.id } else saved + SavedBusLine(line.id, line.line, line.destination)

    /**
     * The time to ask the server for, given the train's arrival (both epoch ms): null when the train arrived more than
     * half an hour ago or arrives more than a day from now, when there's nothing worth showing.
     */
    fun askTime(arrival: Long, now: Long): Long? = when {
        arrival < now - PAST_LIMIT_MS -> null
        arrival > now + HORIZON_MS -> null
        else -> arrival
    }

    /**
     * [buses] is null while loading or after a failure. An answer without departures hides the block whatever the rider
     * saved: it means the server has no times that far ahead, so "no departures for your lines" would mislead.
     */
    fun inline(buses: StationBuses?, saved: List<SavedBusLine>): InlineBuses {
        if (buses == null || buses.departures.isEmpty()) return InlineBuses.Hidden
        if (saved.isEmpty()) return InlineBuses.Prompt
        val chips = myLines(buses, saved).filter { it.departures.isNotEmpty() }.take(MAX_CHIPS).map {
            val next = it.departures.first()
            BusChip(it.id, it.line, next.time, next.live, it.color)
        }
        return if (chips.isEmpty()) InlineBuses.NoDepartures else InlineBuses.Lines(chips)
    }

    /** [departures] of one line, by time and not empty */
    private fun lineOf(departures: List<BusDeparture>): BusLine {
        val first = departures.first()
        return BusLine(first.lineId, first.line, first.operator, first.destination, first.stopCode, departures, first.color)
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

/** A station's bus departures and the lines the rider chose there. */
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

    /** The lines the rider chose at this train station, in the order chosen. */
    fun saved(stationId: Int): Flow<List<SavedBusLine>> =
        stores.busLines.data.catch { emit(BusLinesData()) }.map { it.stations[stationId.toString()].orEmpty() }

    /** Saves the line for this station, or removes it when it's saved. Returns whether it's saved now. */
    suspend fun toggle(stationId: Int, line: BusLine): Boolean {
        val key = stationId.toString()
        val updated = stores.busLines.updateData { current ->
            val lines = BusLines.toggle(current.stations[key].orEmpty(), line)
            current.copy(stations = if (lines.isEmpty()) current.stations - key else current.stations + (key to lines))
        }
        return updated.stations[key].orEmpty().any { it.id == line.id }
    }

    private companion object {
        val OPTIONS = QueryOptions(staleTime = 30_000L, refetchInterval = 60_000L, retry = { failures, _ -> failures < 2 })
    }
}
