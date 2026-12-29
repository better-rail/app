package com.betterrail.data.ride

import com.betterrail.data.api.ApiEtaDiffTime
import com.betterrail.data.api.ApiWagon
import com.betterrail.data.api.ApiWagonData
import com.betterrail.data.prefs.storeJson
import com.betterrail.data.routes.TrainComposition
import com.betterrail.data.routes.Wagon
import com.betterrail.data.routes.OvertakingRoute
import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.RouteStation
import com.betterrail.data.routes.StopStation
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.TrainPosition
import com.betterrail.data.routes.stationDelays
import com.betterrail.data.time.IsraelTime
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.time.LocalDateTime

/**
 * The ride's route as kept in the `rideRoute` preference, in the RN app's RouteItem JSON: a ride started by the RN app
 * keeps working after the upgrade. Times are read from the ISO `*String` fields, falling back to the RN millis.
 */
object StoredRoute {
    fun encode(route: RouteItem): String = storeJson.encodeToString(RouteDto.serializer(), route.toDto())

    fun decode(json: String?): RouteItem? = json?.let {
        runCatching { storeJson.decodeFromString(RouteDto.serializer(), it).toRoute() }.getOrNull()
    }

    @Serializable
    internal data class RouteDto(
        val departureTime: Double? = null,
        val departureTimeString: String? = null,
        val arrivalTime: Double? = null,
        val arrivalTimeString: String? = null,
        val delay: Int = 0,
        val isExchange: Boolean = false,
        val isCancelled: Boolean = false,
        val isMuchLonger: Boolean = false,
        val isMuchShorter: Boolean = false,
        val overtakenBy: OvertakingDto? = null,
        val viaStationId: JsonElement? = null,
        val trains: List<TrainDto> = emptyList(),
    )

    @Serializable
    internal data class OvertakingDto(val departureTime: Double, val arrivalTime: Double, val trainNumbers: List<Int>)

    @Serializable
    internal data class TrainDto(
        val trainNumber: Int,
        val originStationId: Int,
        val destinationStationId: Int,
        val departureTime: Double? = null,
        val departureTimeString: String? = null,
        val arrivalTime: Double? = null,
        val arrivalTimeString: String? = null,
        val originPlatform: Int = 0,
        val destinationPlatform: Int = 0,
        val stopStations: List<StopDto> = emptyList(),
        val routeStations: List<RouteStationDto> = emptyList(),
        /** Native only: the RN app kept the last stop's name, not its id */
        val lastStopStationId: Int? = null,
        val isLastStopChanged: Boolean = false,
        val isCancelled: Boolean = false,
        val originCancelled: Boolean = false,
        val destinationCancelled: Boolean = false,
        val originPlatformChanged: Boolean = false,
        val destinationPlatformChanged: Boolean = false,
        val delay: Int = 0,
        val trainPosition: PositionDto? = null,
        val etaDiffTimes: List<ApiEtaDiffTime>? = null,
        val carType: String? = null,
        /** The RN shape, so the train info sheet works for a ride started either side of the upgrade */
        val visaWagonData: ApiWagonData? = null,
    )

    @Serializable
    internal data class StopDto(
        val stationId: Int,
        val departureTime: Double? = null,
        val departureTimeString: String? = null,
        val arrivalTime: Double? = null,
        val arrivalTimeString: String? = null,
        val platform: Int = 0,
        val platformChanged: Boolean = false,
        val cancelled: Boolean = false,
    )

    @Serializable
    internal data class RouteStationDto(
        val stationId: Int,
        val arrivalTime: String = "",
        val platform: Int = 0,
        val platformChanged: Boolean = false,
        val cancelled: Boolean = false,
    )

    @Serializable
    internal data class PositionDto(val calcDiffMinutes: Int? = null, val currentLastStation: Int? = null, val nextStation: Int? = null)

    private fun time(text: String?, millis: Double?): LocalDateTime =
        text?.let { runCatching { LocalDateTime.parse(it) }.getOrNull() }
            ?: millis?.let { IsraelTime.fromLegacyMillis(it.toLong()) }
            ?: error("A stored time is missing")

    private fun LocalDateTime.millis() = IsraelTime.legacyMillis(this).toDouble()

    private fun RouteDto.toRoute(): RouteItem {
        val mapped = trains.map { it.toTrain() }
        require(mapped.isNotEmpty())
        return RouteItem(
            departureTime = time(departureTimeString, departureTime),
            arrivalTime = time(arrivalTimeString, arrivalTime),
            trains = mapped,
            delay = delay,
            isCancelled = isCancelled,
            isMuchLonger = isMuchLonger,
            isMuchShorter = isMuchShorter,
            overtakenBy = overtakenBy?.let {
                OvertakingRoute(IsraelTime.fromLegacyMillis(it.departureTime.toLong()), IsraelTime.fromLegacyMillis(it.arrivalTime.toLong()), it.trainNumbers)
            },
            viaStationId = (viaStationId as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotEmpty() },
        )
    }

    private fun TrainDto.toTrain() = Train(
        trainNumber = trainNumber,
        originStationId = originStationId,
        destinationStationId = destinationStationId,
        departureTime = time(departureTimeString, departureTime),
        arrivalTime = time(arrivalTimeString, arrivalTime),
        originPlatform = originPlatform,
        destinationPlatform = destinationPlatform,
        stopStations = stopStations.map {
            val departure = time(it.departureTimeString, it.departureTime)
            StopStation(it.stationId, runCatching { time(it.arrivalTimeString, it.arrivalTime) }.getOrDefault(departure), departure, it.platform, it.platformChanged, it.cancelled)
        },
        routeStations = routeStations.map { RouteStation(it.stationId, it.arrivalTime, it.platform, it.platformChanged, it.cancelled) },
        lastStopStationId = lastStopStationId ?: routeStations.lastOrNull()?.stationId,
        isLastStopChanged = isLastStopChanged,
        isCancelled = isCancelled,
        originCancelled = originCancelled,
        destinationCancelled = destinationCancelled,
        originPlatformChanged = originPlatformChanged,
        destinationPlatformChanged = destinationPlatformChanged,
        delay = delay,
        position = trainPosition?.let { TrainPosition(it.calcDiffMinutes, it.currentLastStation, it.nextStation) },
        stationDelays = stationDelays(etaDiffTimes),
        carType = carType,
        composition = visaWagonData?.let { data ->
            TrainComposition(data.wagons.map { Wagon(it.krsid, it.shurA2, it.handicapped, it.bicycle, it.driving) }, data.totkr, data.seatplaces)
        },
    )

    private fun RouteItem.toDto() = RouteDto(
        departureTime = departureTime.millis(),
        departureTimeString = departureTime.toString(),
        arrivalTime = arrivalTime.millis(),
        arrivalTimeString = arrivalTime.toString(),
        delay = delay,
        isExchange = isExchange,
        isCancelled = isCancelled,
        isMuchLonger = isMuchLonger,
        isMuchShorter = isMuchShorter,
        overtakenBy = overtakenBy?.let { OvertakingDto(it.departureTime.millis(), it.arrivalTime.millis(), it.trainNumbers) },
        viaStationId = viaStationId?.let(::JsonPrimitive),
        trains = trains.map { train ->
            TrainDto(
                trainNumber = train.trainNumber,
                originStationId = train.originStationId,
                destinationStationId = train.destinationStationId,
                departureTime = train.departureTime.millis(),
                departureTimeString = train.departureTime.toString(),
                arrivalTime = train.arrivalTime.millis(),
                arrivalTimeString = train.arrivalTime.toString(),
                originPlatform = train.originPlatform,
                destinationPlatform = train.destinationPlatform,
                stopStations = train.stopStations.map {
                    StopDto(it.stationId, it.departureTime.millis(), it.departureTime.toString(), it.arrivalTime.millis(), it.arrivalTime.toString(), it.platform, it.platformChanged, it.cancelled)
                },
                routeStations = train.routeStations.map { RouteStationDto(it.stationId, it.arrivalTime, it.platform, it.platformChanged, it.cancelled) },
                lastStopStationId = train.lastStopStationId,
                isLastStopChanged = train.isLastStopChanged,
                isCancelled = train.isCancelled,
                originCancelled = train.originCancelled,
                destinationCancelled = train.destinationCancelled,
                originPlatformChanged = train.originPlatformChanged,
                destinationPlatformChanged = train.destinationPlatformChanged,
                delay = train.delay,
                trainPosition = train.position?.let { PositionDto(it.delayMinutes, it.currentLastStation, it.nextStation) },
                etaDiffTimes = train.stationDelays.map { (stationId, minutes) -> ApiEtaDiffTime(stationId, minutes.toDouble()) },
                carType = train.carType,
                visaWagonData = train.composition?.let { c ->
                    ApiWagonData(c.cars, c.seats, c.wagons.map { ApiWagon(krsid = it.id, shurA2 = it.position, handicapped = it.accessible, bicycle = it.bicycle, driving = it.driving) })
                },
            )
        },
    )
}
