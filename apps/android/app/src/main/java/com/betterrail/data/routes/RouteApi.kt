package com.betterrail.data.routes

import com.betterrail.PerfTrace
import com.betterrail.data.api.ApiAlternativeTravels
import com.betterrail.data.api.ApiTrain
import com.betterrail.data.api.ApiTravel
import com.betterrail.data.api.ApiWagonData
import com.betterrail.data.api.RailApiService
import com.betterrail.data.api.SearchTrainsRequest
import com.betterrail.data.api.SearchTrainsResult
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.IsraelTime
import java.time.LocalDate
import java.time.LocalDateTime
import javax.inject.Inject
import javax.inject.Singleton

/** Fetches a service day's routes and shapes them for the UI, as `route-api.ts` does. */
@Singleton
class RouteApi @Inject constructor(
    private val service: RailApiService,
    private val stations: StationsRepository,
) {
    suspend fun getRoutes(
        originId: String,
        destinationId: String,
        time: LocalDateTime,
        viaStationId: String? = null,
        /** Also the open stations' trains the server adds for hours the asked stations have none (the route list's search) */
        withAlternative: Boolean = false,
    ): List<RouteItem> = getDay(originId, destinationId, time, viaStationId).routes(withAlternative)

    /** The timetable API's answer for `time`, mapped once for every screen that reads it ([DayTimetables]). */
    suspend fun getDay(originId: String, destinationId: String, time: LocalDateTime, viaStationId: String? = null): DayTimetable {
        val (date, hour) = IsraelTime.formatForApi(time)
        val response = PerfTrace.async("BR:searchTrains") {
            service.searchTrains(
                SearchTrainsRequest(
                    fromStation = originId.toInt(),
                    toStation = destinationId.toInt(),
                    date = date,
                    hour = hour,
                    viaStation = viaStationId?.toInt(),
                ),
            )
        }
        val result = response.result ?: error("Error fetching results")
        return PerfTrace.section("BR:mapTravels") {
            mapDay(result, time.toLocalDate()) { stations[it.toString()] != null }
        }
    }

    companion object {
        /** The asked travels and, when wanted, the alternative ones, in one list by departure. */
        fun mapResult(result: SearchTrainsResult, requestDate: LocalDate, withAlternative: Boolean, isKnownStation: (Int) -> Boolean): List<RouteItem> =
            mapDay(result, requestDate, isKnownStation).routes(withAlternative)

        /** The answer's asked and alternative travels, each mapped once, with what the answer covers ([DayTimetable]). */
        fun mapDay(result: SearchTrainsResult, requestDate: LocalDate, isKnownStation: (Int) -> Boolean): DayTimetable {
            val isFallback = result.source == "gtfs"
            fun marked(routes: List<RouteItem>) = if (isFallback) routes.map { it.copy(isFallback = true) } else routes
            // Every travel of the rail API's own counts, also one the app doesn't list: the server judges them all. The
            // changes it adds afterwards don't (`isAdded`): one leaving after the last listed train isn't a train the
            // server saw when it decided. A server that marks none is read as before.
            val departures = result.travels.filter { it.isAdded != true }.map { runCatching { LocalDateTime.parse(it.departureTime) }.getOrNull() }
            val readable = departures.filterNotNull().takeIf { it.size == departures.size }
            return DayTimetable(
                routes = marked(mapTravels(result.travels, requestDate, isKnownStation)),
                alternative = result.alternative?.let { marked(mapAlternativeTravels(it, requestDate, isKnownStation)) }.orEmpty(),
                lastDeparture = readable?.maxOrNull(),
                lastDepartureOnDay = readable?.filter { it.toLocalDate() == requestDate }?.maxOrNull(),
            )
        }

        /**
         * The open station's travels, marked with their stations. They get no duration flags: comparing them with the
         * asked trains, which leave from another station, would mislead.
         */
        fun mapAlternativeTravels(alternative: ApiAlternativeTravels, requestDate: LocalDate, isKnownStation: (Int) -> Boolean): List<RouteItem> {
            val stations = AlternativeStations(alternative.fromStation.toString(), alternative.toStation.toString())
            return mapRoutes(alternative.travels, requestDate, isKnownStation).map { it.copy(alternative = stations) }
        }

        /**
         * Maps a timetable response; `isKnownStation` drops "ghost" last stops the station list doesn't have. A travel
         * without trains or with unreadable times is skipped, not the whole day.
         */
        fun mapTravels(travels: List<ApiTravel>, requestDate: LocalDate, isKnownStation: (Int) -> Boolean): List<RouteItem> =
            withDurationFlags(mapRoutes(travels, requestDate, isKnownStation))

        private fun mapRoutes(travels: List<ApiTravel>, requestDate: LocalDate, isKnownStation: (Int) -> Boolean): List<RouteItem> =
            travels.mapNotNull { travel ->
                runCatching {
                    travel.takeIf { it.trains.isNotEmpty() && isOnServiceDay(LocalDateTime.parse(it.departureTime), requestDate) }
                        ?.let { mapTravel(it, isKnownStation) }
                }.getOrNull()
            }

        // The API can return the next day's departures: keep only those between midnight and 02:00
        fun isOnServiceDay(departure: LocalDateTime, requestDate: LocalDate): Boolean {
            val day = departure.toLocalDate()
            return day == requestDate || (day == requestDate.plusDays(1) && departure.hour < 2)
        }

        private fun mapTravel(travel: ApiTravel, isKnownStation: (Int) -> Boolean): RouteItem {
            val trains = travel.trains.map { mapTrain(it, isKnownStation) }
            return RouteItem(
                departureTime = LocalDateTime.parse(travel.departureTime),
                arrivalTime = LocalDateTime.parse(travel.arrivalTime),
                trains = trains,
                delay = trains.firstOrNull()?.delay ?: 0,
                isCancelled = trains.any { it.isCancelled || it.originCancelled || it.destinationCancelled },
            )
        }

        private fun mapTrain(train: ApiTrain, isKnownStation: (Int) -> Boolean): Train {
            val scheduledLast = train.routeStations.lastOrNull()?.stationId
            val actualLast = train.actualLastStationId
            val lastStop = if (actualLast != null && isKnownStation(actualLast)) actualLast else scheduledLast
            fun cancelledAt(id: Int) = train.routeStations.firstOrNull { it.stationId == id }?.cancelled ?: false
            return Train(
                trainNumber = train.trainNumber,
                originStationId = train.orignStation,
                destinationStationId = train.destinationStation,
                departureTime = LocalDateTime.parse(train.departureTime),
                arrivalTime = LocalDateTime.parse(train.arrivalTime),
                originPlatform = train.originPlatform,
                destinationPlatform = train.destPlatform,
                stopStations = train.stopStations.map {
                    StopStation(
                        stationId = it.stationId,
                        arrivalTime = LocalDateTime.parse(it.arrivalTime),
                        departureTime = LocalDateTime.parse(it.departureTime),
                        platform = it.platform,
                        platformChanged = it.platformChanged ?: false,
                        cancelled = it.cancelled ?: false,
                    )
                },
                routeStations = train.routeStations.map {
                    RouteStation(it.stationId, it.arrivalTime, it.platform, it.platformChanged ?: false, it.cancelled ?: false)
                },
                lastStopStationId = lastStop,
                isLastStopChanged = lastStop != scheduledLast,
                isCancelled = train.isCancelled ?: false,
                originCancelled = cancelledAt(train.orignStation),
                destinationCancelled = cancelledAt(train.destinationStation),
                originPlatformChanged = train.originPlatformChanged ?: false,
                destinationPlatformChanged = train.destPlatformChanged ?: false,
                delay = train.trainPosition?.calcDiffMinutes ?: 0,
                position = train.trainPosition?.let { TrainPosition(it.calcDiffMinutes, it.currentLastStation, it.nextStation) },
                stationDelays = stationDelays(train.etaDiffTimes),
                carType = train.visaWagonData?.wagons?.firstOrNull()?.krsG3,
                composition = train.visaWagonData?.composition(),
            )
        }
    }
}

internal fun ApiWagonData.composition() = TrainComposition(
    wagons = wagons.map { Wagon(it.krsid, it.shurA2, it.handicapped, it.bicycle, it.driving) },
    cars = totkr,
    seats = seatplaces,
    locomotive = listOfNotNull(frontClass, backClass).firstOrNull { it.startsWith("KT") },
)
