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
// the hour from a time, from the Ministry of Transport's live data (SIRI) and stops (GTFS). iOS: `Buses/` in BetterRailKit.

@Serializable
data class BusStop(
    /** The stop's public code, as printed on its sign */
    val code: String,
    val name: String = "",
    /** Metres from the train station in a straight line; null when the stop has no coordinates */
    val distance: Int? = null,
    val lat: Double = 0.0,
    val lon: Double = 0.0,
    /** Light rail calls here */
    val lightRail: Boolean = false,
    /** As on its sign, which a search finds in every language; null from a server that doesn't send it */
    val hebrewName: String? = null,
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
    /** Where the bus ends; empty when the server doesn't name it */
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

/** A line's departures from one stop, by time. The sheet's rows open it in other apps. */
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

/** One row of the buses sheet and route details: a line's next departure, and its later ones from the same stop. */
data class BoardRow(
    /** The row's departure first */
    val line: BusLine,
    /** Null when the server didn't list the stop */
    val stop: BusStop?,
    /** Whole minutes from the hour's start (the train's arrival, or now once it arrived) to the departure */
    val minutes: Int,
    /** The walk to the stop is shorter than the wait, so the rider makes it */
    val isCatchable: Boolean,
) {
    /** The same as its departures move or pass, so an opened row stays open through a refresh */
    val id: String get() = "${line.id}|${line.stopCode}"
    val departure: BusDeparture get() = line.departures.first()

    /** The same line's next departures from the stop */
    val later: List<BusDeparture> get() = line.departures.drop(1)
}

/** A stop on the buses sheet, with the lines that leave it. */
data class BusStopSection(
    val stop: BusStop,
    /** A row per line, by departure */
    val rows: List<BoardRow>,
)

/** The buses sheet's stops: the ones it lists right away, and the farther ones it keeps behind a button. */
data class BusStopList(val near: List<BusStopSection>, val more: List<BusStopSection>) {
    val all: List<BusStopSection> get() = near + more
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

/** The buses sheet's stops and lines from the server's departures, and route details' summary of them: iOS's `BusLines`. */
object BusLines {
    /** A train that arrived longer ago than this has no buses worth showing */
    private const val PAST_LIMIT_MS = 30 * 60_000L

    /** The server has nothing further ahead than this (apps/api `BUSES_HORIZON_MS`) */
    private const val HORIZON_MS = 6 * 60 * 60_000L

    /**
     * SIRI, the live feed behind the times, sees a few hours ahead: an empty answer for an arrival further than this says
     * the times aren't out yet, not that no bus runs
     */
    private const val LIVE_HORIZON_MS = 90 * 60_000L

    /**
     * The stops nearest first, each with every line that leaves it: a line that calls at several of the station's stops
     * is listed at each. [query] narrows them to the stops whose name, here or in Hebrew, has it or whose code it is, with
     * all their lines, and to the lines whose number starts with it, or whose destination or operator has it.
     */
    fun stopSections(buses: StationBuses, query: String = ""): List<BusStopSection> {
        val trimmed = query.trim()
        val byStop = buses.departures.groupBy { it.stopCode }
        // One the server didn't list comes last, known by its code
        val unlisted = (byStop.keys - buses.stops.map { it.code }.toSet()).sorted().map { BusStop(it) }
        return (buses.stops + unlisted).mapNotNull { stop ->
            val isStop = matches(stop, trimmed)
            val rows = rows(byStop[stop.code].orEmpty(), buses).filter { isStop || matches(it.line, trimmed) }
            if (rows.isEmpty()) null else BusStopSection(stop, rows)
        }
    }

    /** Metres from the station within which the sheet lists a stop right away */
    private const val NEAR_DISTANCE = 300

    /**
     * The sheet's stops: up front the near ones, and light rail however far, since a rider picks it over a closer bus. The
     * rest wait behind a button, unless there's nothing near, or a search, which looks through all of them.
     */
    fun stopList(buses: StationBuses, query: String = ""): BusStopList {
        val sections = stopSections(buses, query)
        val (near, more) = sections.partition { it.stop.lightRail || (it.stop.distance ?: 0) <= NEAR_DISTANCE }
        return if (query.isNotBlank() || near.isEmpty()) BusStopList(sections, emptyList()) else BusStopList(near, more)
    }

    /** A number alone is a line's or a whole stop code: stop names have numbers of their own (a floor, a street) */
    private fun matches(stop: BusStop, query: String): Boolean =
        query.isEmpty() || query == stop.code ||
            (!query.all { it.isDigit() } && listOfNotNull(stop.name, stop.hebrewName).any { it.contains(query, ignoreCase = true) })

    private fun matches(line: BusLine, query: String): Boolean =
        line.line.startsWith(query, ignoreCase = true) ||
            line.destination.contains(query, ignoreCase = true) ||
            line.operator?.contains(query, ignoreCase = true) == true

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
        // No bus at all from the station says more than a row per starred line without one
        if (buses.departures.isEmpty()) return if (ahead > LIVE_HORIZON_MS) BusSummary.Later else BusSummary.None
        val starred = followed(favorites, buses)
        val ids = starred.map { it.rowId }.toSet()
        val next = rows(buses.departures.filter { it.rowId in ids }, buses)
        val leaving = next.map { it.id }.toSet()
        return BusSummary.Departures(next, favorites.size, starred.filter { it.rowId !in leaving })
    }

    /** The ids of the sheet's rows the rider starred. */
    fun starredRows(favorites: List<FavoriteBusLine>, buses: StationBuses): Set<String> =
        followed(favorites, buses).map { it.rowId }.toSet()

    /**
     * The lines among route details' rows that are starred at more than one stop: their rows name the stop, being otherwise
     * the same but for the time.
     */
    fun linesAtSeveralStops(next: List<BoardRow>, quiet: List<FavoriteBusLine>): Set<String> =
        (next.map { it.line.id } + quiet.map { it.id }).groupingBy { it }.eachCount().filterValues { it > 1 }.keys

    /**
     * Adds the row's line at its stop to the station's starred ones, last, or removes it when it's there. The line's star at
     * another stop stays.
     */
    fun toggle(favorites: List<FavoriteBusLine>, row: BoardRow, buses: StationBuses): List<FavoriteBusLine> {
        val line = row.line
        // A star without a stop keeps the one it's followed at now, rather than moving onto the new one's later
        val starred = favorites.zip(followed(favorites, buses)) { stored, followed -> if (stored.id == line.id) followed else stored }
        val others = starred.filter { it.rowId != row.id }
        if (others.size < starred.size) return others
        return starred + FavoriteBusLine(line.id, line.line, line.destination, line.color, line.stopCode, row.stop?.name)
    }

    /**
     * The time to ask the server for, given the train's arrival (both epoch ms): null when the train arrived more than
     * half an hour ago or arrives more than six hours from now, when there's nothing worth showing.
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

    /**
     * The starred lines, each with the stop it's followed at: one starred before the stop was kept gets the nearest it leaves
     * from, and none while it doesn't leave.
     */
    private fun followed(favorites: List<FavoriteBusLine>, buses: StationBuses): List<FavoriteBusLine> {
        if (favorites.none { it.stopCode == null }) return favorites
        val stopOrder = HashMap<String, Int>()
        buses.stops.forEachIndexed { index, stop -> stopOrder.putIfAbsent(stop.code, index) }
        return favorites.map { favorite ->
            if (favorite.stopCode != null) return@map favorite
            // The stops come nearest first; one the server didn't list counts as the farthest
            val nearest = buses.departures.filter { it.lineId == favorite.id }.minByOrNull { stopOrder[it.stopCode] ?: Int.MAX_VALUE }
            favorite.copy(stopCode = nearest?.stopCode, stopName = buses.stops.firstOrNull { it.code == nearest?.stopCode }?.name)
        }
    }

    /** The [BoardRow.id] of the row this departure is on */
    private val BusDeparture.rowId: String get() = "$lineId|$stopCode"

    /**
     * A row per line and stop, by departure. A row starts at the first departure the rider can walk to in time; a line they
     * can't make at all still shows, rather than nothing.
     */
    private fun rows(departures: List<BusDeparture>, buses: StationBuses): List<BoardRow> =
        // groupBy keeps the order lines first appear in, and the sort keeps it for two leaving the same minute
        departures.groupBy { it.rowId }.values.map { unsorted ->
            val all = unsorted.sortedBy { it.time }
            val stop = buses.stops.firstOrNull { it.code == all.first().stopCode }
            val walk = (stop?.walkMinutes ?: 0) * 60_000L
            val catchable = all.filter { it.time - buses.time >= walk }
            val shown = catchable.ifEmpty { all }
            // Named for the departure it shows: a line's short trips end elsewhere
            val first = shown.first()
            val line = BusLine(first.lineId, first.line, first.operator, destination(first.destination), first.stopCode, shown, first.color)
            val minutes = maxOf(0, Math.floorDiv(first.time - buses.time, 60_000L).toInt())
            BoardRow(line, stop, minutes, isCatchable = catchable.isNotEmpty())
        }.sortedBy { it.departure.time }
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

    /** Stars the row's line at its stop, or unstars it; [buses] are the ones the row is from. Returns whether it's starred now. */
    suspend fun toggle(row: BoardRow, buses: StationBuses): Boolean {
        val key = buses.stationId.toString()
        val updated = stores.busFavorites.updateData { current ->
            val lines = BusLines.toggle(current.stations[key].orEmpty(), row, buses)
            current.copy(stations = if (lines.isEmpty()) current.stations - key else current.stations + (key to lines))
        }
        return updated.stations[key].orEmpty().any { it.rowId == row.id }
    }

    private companion object {
        val OPTIONS = QueryOptions(staleTime = 30_000L, refetchInterval = 60_000L, retry = { failures, _ -> failures < 2 })
    }
}
