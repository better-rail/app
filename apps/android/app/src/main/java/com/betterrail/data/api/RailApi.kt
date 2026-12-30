package com.betterrail.data.api

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import retrofit2.http.Body
import retrofit2.http.POST

const val SERVER_BASE_URL = "https://api.better-rail.co.il/api/v1/"

@Serializable
data class SearchTrainsRequest(
    val fromStation: Int,
    val toStation: Int,
    val date: String,
    val hour: String,
    val viaStation: Int? = null,
    val methodName: String = "searchTrainLuzForDateTime",
    val systemType: String = "1",
    val scheduleType: String = "ByDeparture",
    val languageId: String = "Hebrew",
)

@Serializable
data class SearchTrainsResponse(val result: SearchTrainsResult? = null)

@Serializable
data class SearchTrainsResult(
    val travels: List<ApiTravel> = emptyList(),
    /** An open station's trains for hours the asked stations have none (the night line); absent when there are none */
    val alternative: ApiAlternativeTravels? = null,
    /** "gtfs" when the Ministry of Transport's timetable stands in for a failing rail API; absent otherwise */
    val source: String? = null,
)

/** The server already kept only the travels that fill a gap in `travels`: the app shows them as they come. */
@Serializable
data class ApiAlternativeTravels(
    /** The asked origin, or the open station that replaces it */
    val fromStation: Int,
    /** The asked destination, or the open station that replaces it */
    val toStation: Int,
    val travels: List<ApiTravel> = emptyList(),
)

@Serializable
data class ApiTravel(
    val departureTime: String,
    val arrivalTime: String,
    val trains: List<ApiTrain> = emptyList(),
    /**
     * True on a change the server added to the rail API's own travels (apps/api `rail-shortcuts.ts`); absent on the
     * rail API's, and on every travel of a server that doesn't mark them yet
     */
    val isAdded: Boolean? = null,
)

@Serializable
data class ApiTrain(
    val trainNumber: Int,
    val orignStation: Int,
    val destinationStation: Int,
    val originPlatform: Int = 0,
    val destPlatform: Int = 0,
    val arrivalTime: String,
    val departureTime: String,
    val stopStations: List<ApiStopStation> = emptyList(),
    val routeStations: List<ApiRouteStation> = emptyList(),
    val trainPosition: ApiTrainPosition? = null,
    val etaDiffTimes: List<ApiEtaDiffTime>? = null,
    val visaWagonData: ApiWagonData? = null,
    // Realtime (SIRI) fields, absent when there's no live data
    val isCancelled: Boolean? = null,
    val actualLastStationId: Int? = null,
    val originPlatformChanged: Boolean? = null,
    val destPlatformChanged: Boolean? = null,
)

@Serializable
data class ApiTrainPosition(
    /** Null when the API sends the position without a delay */
    val calcDiffMinutes: Int? = null,
    val currentLastStation: Int? = null,
    val nextStation: Int? = null,
)

/** The live delay forecast (minutes) at one station ahead of the train. The rail API lists only some stations. */
@Serializable
data class ApiEtaDiffTime(val stationId: Int, val difMin: Double? = null)

@Serializable
data class ApiStopStation(
    val stationId: Int,
    val arrivalTime: String,
    val departureTime: String,
    val platform: Int = 0,
    val platformChanged: Boolean? = null,
    val cancelled: Boolean? = null,
)

@Serializable
data class ApiRouteStation(
    val stationId: Int,
    val arrivalTime: String,
    val platform: Int = 0,
    val platformChanged: Boolean? = null,
    val cancelled: Boolean? = null,
)

@Serializable
data class ApiWagonData(
    /** Cars in the train */
    val totkr: Int? = null,
    val seatplaces: Int? = null,
    val wagons: List<ApiWagon> = emptyList(),
    /** The classes of the vehicles at the front and the back: a locomotive, which isn't in [wagons], or one of its cars */
    @SerialName("kvsgkR_MOVIL") val frontClass: String? = null,
    @SerialName("kvsgkR_LAST") val backClass: String? = null,
)

@Serializable
data class ApiWagon(
    val krsid: Long = 0,
    /** The car's place in the train; 1 is the front */
    val shurA2: Int = 0,
    val krsG3: String? = null,
    val handicapped: Boolean = false,
    val bicycle: Boolean = false,
    /** Has a driver's cab */
    val driving: Boolean = false,
    val extra: JsonElement? = null,
)

/** The Better Rail server's proxy for Israel Railways' timetable API. */
interface RailApiService {
    @POST("rail-api/rjpa/api/v1/timetable/searchTrainForMobile")
    suspend fun searchTrains(@Body request: SearchTrainsRequest): SearchTrainsResponse
}
