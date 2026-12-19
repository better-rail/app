package com.betterrail.data.buses

import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.BusFavoritesData
import com.betterrail.data.prefs.FavoriteBusLine
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.map
import kotlinx.serialization.Serializable
import retrofit2.http.GET
import retrofit2.http.Path
import retrofit2.http.Query
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.math.pow
import kotlin.math.roundToInt

// The server's `/stations/:id/buses` (apps/api `requests/station-buses.ts`): the buses leaving a train station's stops in
// the hour from a time, from Israel Railways' onward-transport ("תחבורת המשך") data. iOS: `Buses/` in BetterRailKit.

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
    /** The start of the hour the departures cover, epoch ms */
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

/** What route details says under the destination station. */
sealed interface BusSummary {
    /** Nothing worth a row: the train arrived long ago */
    data object Hidden : BusSummary

    /** Asking the server; [favorites] is how many lines the rider starred, the rows the answer will likely fill */
    data class Loading(val favorites: Int) : BusSummary

    /** The server couldn't be asked */
    data object Unavailable : BusSummary

    /** The train is further ahead than the server has bus times for */
    data object Later : BusSummary

    /** The server has times then, and no bus leaves in the hour */
    data object None : BusSummary

    /**
     * What the rider's lines do in the hour. [next] is the next catchable departure of each line the rider starred that
     * leaves, by time; [quiet] the starred lines that don't, in the order starred, so every starred line keeps its row.
     * [favorites] is how many lines they starred, so none starred tells apart from none leaving.
     */
    data class Departures(val next: List<BoardRow>, val favorites: Int, val quiet: List<FavoriteBusLine> = emptyList()) : BusSummary
}

/** The departure board from the server's departures, and route details' summary of it: iOS's `BusLines`. */
object BusLines {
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
            if (catchable.isNotEmpty()) rows += row(catchable, catchable = true) to order
        }
        // Two leaving the same minute keep the server's order
        return rows.sortedWith(compareBy({ it.first.departure.time }, { it.second })).map { it.first }
    }

    /**
     * Route details' row for the destination station, given the train's [arrival] and [now] (epoch ms). [buses] is null
     * until the answer is in, and after it failed.
     */
    fun summary(
        buses: StationBuses?,
        arrival: Long,
        now: Long,
        favorites: List<FavoriteBusLine> = emptyList(),
        failed: Boolean = false,
    ): BusSummary {
        val ahead = arrival - now
        if (ahead > HORIZON_MS) return BusSummary.Later
        if (ahead < -PAST_LIMIT_MS) return BusSummary.Hidden
        if (buses == null) return if (failed) BusSummary.Unavailable else BusSummary.Loading(favorites.size)
        val rows = board(buses)
        // No bus at all from the station says more than a row per starred line without one
        if (rows.isEmpty()) return if (ahead > LIVE_HORIZON_MS) BusSummary.Later else BusSummary.None
        val starred = favorites.map { it.id }.toSet()
        // Each starred line's next departure the rider makes; one they can't make still shows, rather than nothing
        val next = rows.filter { it.line.id in starred }.groupBy { it.line.id }.values
            .map { line -> line.firstOrNull { it.isCatchable } ?: line.first() }
            .sortedBy { it.departure.time }
        val leaving = next.map { it.line.id }.toSet()
        return BusSummary.Departures(next, favorites.size, favorites.filter { it.id !in leaving })
    }

    /** Adds the line to the station's starred ones, last, or removes it when it's there. */
    fun toggle(favorites: List<FavoriteBusLine>, line: BusLine): List<FavoriteBusLine> =
        if (favorites.any { it.id == line.id }) {
            favorites.filter { it.id != line.id }
        } else {
            favorites + FavoriteBusLine(line.id, line.line, line.destination, line.color)
        }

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
     * A terminal's drop-off-only stop, which the MOT names after the terminal with "/הורדה" ("/Alight", "/Drop-Off", …):
     * where a line ends, but noise for a rider reading where it goes. "/Metronit Alight" says more, and stays.
     */
    private val DROP_OFF_SUFFIX = Regex("""\s*/\s*(?:alight|disembark|drop[\s-]?off|הורדה|إنزال|نزول|تنزيل|высадка)\s*$""", RegexOption.IGNORE_CASE)

    /**
     * A destination without its drop-off suffix; the name as it was when that's all it is. The server cleans them too
     * (apps/api `busDestination`); this keeps the names short against a server that doesn't yet.
     */
    fun destination(name: String): String = name.replace(DROP_OFF_SUFFIX, "").ifEmpty { name }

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
            BusLine(first.lineId, first.line, first.operator, destination(first.destination), first.stopCode, sorted, first.color)
        }
    }
}

/** A line badge's fill from the server's "#RRGGBB", and the text that reads on it. */
object BusBadge {
    /** 0xRRGGBB; null for a missing colour or anything that isn't "#RRGGBB" */
    fun rgb(hex: String?): Int? {
        if (hex == null || hex.length != 7 || hex[0] != '#') return null
        val digits = hex.substring(1)
        if (!digits.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) return null
        return digits.toInt(16)
    }

    /** The fill, 0xRRGGBB, and whether its text is black (else white) */
    data class Fill(val rgb: Int, val darkText: Boolean)

    /** A pale colour (yellow) keeps black text; any other gets white, deepened until it reads at 4.5:1 (WCAG AA) */
    fun fill(rgb: Int): Fill {
        val red = ((rgb shr 16) and 0xFF) / 255.0
        val green = ((rgb shr 8) and 0xFF) / 255.0
        val blue = (rgb and 0xFF) / 255.0
        if (luminance(red, green, blue) >= 0.4) return Fill(rgb, darkText = true)
        var scale = 1.0
        while (luminance(red * scale, green * scale, blue * scale) > 0.183) scale -= 0.02
        fun channel(c: Double) = (c * scale * 255).roundToInt().coerceIn(0, 255)
        return Fill((channel(red) shl 16) or (channel(green) shl 8) or channel(blue), darkText = false)
    }

    /** WCAG relative luminance of an sRGB colour */
    private fun luminance(red: Double, green: Double, blue: Double): Double {
        fun linear(c: Double) = if (c <= 0.04045) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

/** A station's bus departures and the lines the rider starred there. */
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

    /** The lines the rider starred at this train station, in the order starred. */
    fun favorites(stationId: Int): Flow<List<FavoriteBusLine>> =
        stores.busFavorites.data.catch { emit(BusFavoritesData()) }.map { it.stations[stationId.toString()].orEmpty() }

    /** Stars the line at this station, or unstars it. Returns whether it's starred now. */
    suspend fun toggle(stationId: Int, line: BusLine): Boolean {
        val key = stationId.toString()
        val updated = stores.busFavorites.updateData { current ->
            val lines = BusLines.toggle(current.stations[key].orEmpty(), line)
            current.copy(stations = if (lines.isEmpty()) current.stations - key else current.stations + (key to lines))
        }
        return updated.stations[key].orEmpty().any { it.id == line.id }
    }

    private companion object {
        val OPTIONS = QueryOptions(staleTime = 30_000L, refetchInterval = 60_000L, retry = { failures, _ -> failures < 2 })
    }
}
