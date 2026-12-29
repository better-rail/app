package com.betterrail.data.routes

import com.betterrail.data.time.IsraelTime
import java.time.LocalDateTime

data class TrainPosition(
    /** Null when the API sends the position without a delay; `Train.delay` reads it as 0 */
    val delayMinutes: Int?,
    /** The last station the train reached, when there's a live position */
    val currentLastStation: Int?,
    /** 0 while the train stands at currentLastStation; otherwise the station it's heading to */
    val nextStation: Int?,
)

data class StopStation(
    val stationId: Int,
    val arrivalTime: LocalDateTime,
    val departureTime: LocalDateTime,
    val platform: Int,
    val platformChanged: Boolean,
    val cancelled: Boolean,
)

/** A station on the train's whole run; the API sends a bare "HH:mm" time here. */
data class RouteStation(
    val stationId: Int,
    val arrivalTime: String,
    val platform: Int,
    val platformChanged: Boolean,
    val cancelled: Boolean,
)

data class Train(
    val trainNumber: Int,
    val originStationId: Int,
    val destinationStationId: Int,
    val departureTime: LocalDateTime,
    val arrivalTime: LocalDateTime,
    val originPlatform: Int,
    val destinationPlatform: Int,
    val stopStations: List<StopStation>,
    val routeStations: List<RouteStation>,
    /** The train's last stop, live when the realtime feed changed it */
    val lastStopStationId: Int?,
    val isLastStopChanged: Boolean,
    val isCancelled: Boolean,
    /** The train skips this leg's boarding / alighting station */
    val originCancelled: Boolean,
    val destinationCancelled: Boolean,
    val originPlatformChanged: Boolean,
    val destinationPlatformChanged: Boolean,
    val delay: Int,
    val position: TrainPosition?,
    /** Live delay forecasts (minutes) by station id, for the stations the rail API lists (`etaDiffTimes`) */
    val stationDelays: Map<Int, Int> = emptyMap(),
    /** The first wagon's type code (DD, EMU, SIM), when the API knows it */
    val carType: String?,
    val composition: TrainComposition? = null,
)

data class Wagon(
    val id: Long,
    val position: Int,
    val accessible: Boolean,
    val bicycle: Boolean,
    /** Has a driver's cab */
    val driving: Boolean = false,
)

/** The train's cars (Israel Rail's `visaWagonData`), for the train info sheet. */
data class TrainComposition(
    val wagons: List<Wagon>,
    val cars: Int?,
    val seats: Int?,
    /** Its class, e.g. KT09; null for a train without one, and when the rail API doesn't say */
    val locomotive: String? = null,
)

data class OvertakingRoute(
    val departureTime: LocalDateTime,
    val arrivalTime: LocalDateTime,
    val trainNumbers: List<Int>,
)

/**
 * The stations an open station's trains run between when a picked station is closed at these hours (the night line),
 * e.g. Tel Aviv Savidor for Tel Aviv HaShalom. One or both differ from the picked ones.
 */
data class AlternativeStations(val originId: String, val destinationId: String)

data class RouteItem(
    val departureTime: LocalDateTime,
    val arrivalTime: LocalDateTime,
    val trains: List<Train>,
    val delay: Int,
    val isCancelled: Boolean,
    val isMuchLonger: Boolean = false,
    val isMuchShorter: Boolean = false,
    /** A later train that arrives sooner with no more changes: the rider is better off waiting for it */
    val overtakenBy: OvertakingRoute? = null,
    /** Change station the rider picked */
    val viaStationId: String? = null,
    /** Set on another station's trains the search added for hours the picked stations have none */
    val alternative: AlternativeStations? = null,
    /** From the Ministry of Transport's timetable, as Israel Railways' API didn't answer */
    val isFallback: Boolean = false,
) {
    val isExchange: Boolean get() = trains.size > 1
    val durationMinutes: Long get() = IsraelTime.between(departureTime, arrivalTime).toMinutes()
    val durationMillis: Long get() = IsraelTime.between(departureTime, arrivalTime).toMillis()
    val trainNumbers: List<Int> get() = trains.map { it.trainNumber }

    /** Train numbers repeat daily, so the departure time tells days apart. */
    val id: String get() = "$departureTime-${trainNumbers.joinToString(",")}"
}

enum class ResultType { Normal, DifferentDate, DifferentHour }

data class RouteSearchResult(
    val routes: List<RouteItem>,
    val requestedTime: LocalDateTime,
    /** The timetable's service day can also include departures before 02:00 the following day. */
    val resolvedTime: LocalDateTime,
    val resultType: ResultType,
)

enum class DateType(val value: String) { Departure("departure"), Arrival("arrival") }
