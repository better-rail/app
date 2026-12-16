package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import retrofit2.Response
import retrofit2.http.Body
import retrofit2.http.HTTP
import retrofit2.http.PATCH
import retrofit2.http.POST
import retrofit2.http.PUT
import java.time.format.DateTimeFormatter
import javax.inject.Inject
import javax.inject.Singleton

@Serializable
data class StartRideRequest(
    val token: String,
    val provider: String = "android",
    val locale: String,
    val departureDate: String,
    val originId: Int,
    val destinationId: Int,
    val trains: List<Int>,
    val viaStationId: Int? = null,
    /** Asks the server for per-station forecasts, which this app counts down with (StationDelay.kt) */
    val stationForecasts: Boolean = true,
)

@Serializable
data class RideResponse(val success: Boolean = false, val rideId: String? = null, val reason: String? = null)

@Serializable
data class RideIdRequest(val rideId: String)

@Serializable
data class UpdateTokenRequest(val rideId: String, val token: String)

@Serializable
data class RideAlarmRequest(val rideId: String, val token: String, val alarmId: String, val leadMinutes: Int, val stops: List<Int>, val locale: String)

@Serializable
data class RideAlarmResponse(val success: Boolean = false, val stops: List<AlarmStop>? = null)

/** The Better Rail server's live ride endpoints (RN ride-api.ts). */
interface RideApiService {
    @POST("ride")
    suspend fun startRide(@Body body: StartRideRequest): Response<RideResponse>

    @HTTP(method = "DELETE", path = "ride", hasBody = true)
    suspend fun endRide(@Body body: RideIdRequest): RideResponse

    @PATCH("ride/updateToken")
    suspend fun updateToken(@Body body: UpdateTokenRequest): RideResponse

    @PUT("ride/alarm")
    suspend fun setAlarm(@Body body: RideAlarmRequest): RideAlarmResponse

    @HTTP(method = "DELETE", path = "ride/alarm", hasBody = true)
    suspend fun removeAlarm(@Body body: RideIdRequest): RideResponse
}

/** Why a ride couldn't start: the stage that failed, and the server's status and reason when it answered. */
class RideStartError(val stage: String, message: String, val status: Int? = null, val serverReason: String? = null, cause: Throwable? = null) :
    Exception(message, cause)

/** What the ride needs from the server; debug builds can swap in a local one that never calls it. */
interface RideBackend {
    /** Starts the ride on the server, which pushes its updates to `token`. Throws [RideStartError]. */
    suspend fun startRide(route: RouteItem, token: String?, locale: String): String
    suspend fun endRide(rideId: String): Boolean
    suspend fun updateToken(rideId: String, token: String): Boolean
    /** The fire dates (ms) the server will keep the alarm at, or null when it couldn't take it */
    suspend fun setAlarm(rideId: String, token: String, alarmId: String, leadMinutes: Int, stops: List<Int>, locale: String): List<AlarmStop>?
    suspend fun removeAlarm(rideId: String): Boolean
    /** Whether rides need a push token: a local debug ride doesn't */
    val needsPushToken: Boolean get() = true
}

@Singleton
class ServerRideBackend @Inject constructor(private val api: RideApiService) : RideBackend {
    override suspend fun startRide(route: RouteItem, token: String?, locale: String): String {
        token ?: throw RideStartError("push_token", "Couldn't get a device push token")
        val response = try {
            api.startRide(
                StartRideRequest(
                    token = token,
                    locale = locale,
                    departureDate = route.departureTime.format(DEPARTURE_FORMAT),
                    originId = route.trains.first().originStationId,
                    destinationId = route.trains.last().destinationStationId,
                    trains = route.trainNumbers,
                    viaStationId = route.viaStationId?.toIntOrNull(),
                ),
            )
        } catch (e: Exception) {
            if (e is kotlinx.coroutines.CancellationException) throw e
            throw RideStartError("api", "Couldn't start ride: network error", cause = e)
        }
        val body = response.body() ?: response.errorBody()?.string()?.let { runCatching { errorJson.decodeFromString(RideResponse.serializer(), it) }.getOrNull() }
        val rideId = body?.rideId
        if (!response.isSuccessful || body?.success != true || rideId == null) {
            throw RideStartError("api", "Couldn't start ride: ${body?.reason ?: "HTTP ${response.code()}"}", response.code(), body?.reason)
        }
        return rideId
    }

    override suspend fun endRide(rideId: String) = runCatching { api.endRide(RideIdRequest(rideId)).success }.getOrDefault(false)

    override suspend fun updateToken(rideId: String, token: String) = runCatching { api.updateToken(UpdateTokenRequest(rideId, token)).success }.getOrDefault(false)

    override suspend fun setAlarm(rideId: String, token: String, alarmId: String, leadMinutes: Int, stops: List<Int>, locale: String) = runCatching {
        api.setAlarm(RideAlarmRequest(rideId, token, alarmId, leadMinutes, stops, locale)).takeIf { it.success }?.stops
    }.getOrNull()

    override suspend fun removeAlarm(rideId: String) = runCatching { api.removeAlarm(RideIdRequest(rideId)).success }.getOrDefault(false)

    private companion object {
        val DEPARTURE_FORMAT: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss")
        val errorJson = Json { ignoreUnknownKeys = true }
    }
}
