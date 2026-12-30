package com.betterrail.data.status

import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import com.betterrail.data.ride.DebugProps
import com.betterrail.data.time.IsraelTime
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.launch
import retrofit2.HttpException
import retrofit2.Response
import retrofit2.http.GET
import retrofit2.http.Path
import retrofit2.http.Query
import javax.inject.Inject
import javax.inject.Singleton

/** The server's status routes (RN service-status-api.ts, station-info-api.ts). */
interface ServiceStatusService {
    /** The network's health per line, derived on the server from the GTFS timetable and the SIRI realtime snapshot */
    @GET("service-status")
    suspend fun serviceStatus(): ServiceStatusSnapshot

    /** A station's page from Israel Railways, cleaned up and cached by the server */
    @GET("stations/{id}/info")
    suspend fun stationInfo(@Path("id") stationId: String, @Query("locale") locale: String): Response<StationInfo>

    /** The next trains calling at the station */
    @GET("stations/{id}/departures")
    suspend fun departures(@Path("id") stationId: String): Response<StationDepartures>
}

/** The server answered with something this app can't read (a newer schema, a broken payload). */
class UnexpectedPayloadException(what: String) : Exception("Unexpected $what payload")

data object ServiceStatusQueryKey : QueryKey {
    override val queryName get() = "serviceStatus"
}

data class StationInfoKey(val stationId: String, val locale: String) : QueryKey {
    override val queryName get() = "stationInfo"
}

data class StationDeparturesKey(val stationId: String) : QueryKey {
    override val queryName get() = "stationDepartures"
}

/** A station's page; null when there is none to show (the server has no source for it, or doesn't know the station). */
data class StationInfoLookup(val info: StationInfo?)

/** The next trains; null when the server has no timetable to answer from. */
data class DeparturesLookup(val departures: StationDepartures?)

/** The status screens' queries (RN use-service-status.ts, use-station-info.ts). */
@Singleton
class ServiceStatusRepository @Inject constructor(
    private val service: ServiceStatusService,
    private val client: QueryClient,
    private val railLines: RailLinesRepository,
) {
    private val simulate get() = DebugProps.simulateServiceStatus

    private suspend fun fetchServiceStatus(): ServiceStatusSnapshot {
        if (simulate) return simulatedServiceStatus(railLines.catalog, IsraelTime.now())
        val snapshot = service.serviceStatus()
        if (snapshot.schemaVersion != 1) throw UnexpectedPayloadException("service status")
        return snapshot
    }

    /**
     * The live status. [background] is for the home screen's banner and icon, which only glance at it: refreshed every
     * few minutes rather than every half minute. A status screen open at the same time refreshes the shared data at its
     * own pace: the query client polls at its first collector's interval, so the live collector ticks on its own.
     */
    fun serviceStatus(background: Boolean = false): Flow<QueryState<ServiceStatusSnapshot>> {
        if (background) return client.observe(ServiceStatusQueryKey, BACKGROUND, ::fetchServiceStatus)
        return channelFlow {
            launch {
                while (true) {
                    delay(LIVE_INTERVAL_MS)
                    client.invalidate { it == ServiceStatusQueryKey }
                }
            }
            client.observe(ServiceStatusQueryKey, LIVE, ::fetchServiceStatus).collect { send(it) }
        }
    }

    /** The last fetched snapshot already in memory, if any (e.g. from the planner's glance). */
    fun cachedServiceStatus(): ServiceStatusSnapshot? = client.getData(ServiceStatusQueryKey)

    /** A retry after an error. */
    fun refreshServiceStatus() = client.invalidate { it == ServiceStatusQueryKey }

    fun stationInfo(stationId: String, locale: String): Flow<QueryState<StationInfoLookup>> =
        client.observe(StationInfoKey(stationId, locale), STATION_INFO) {
            val info = orNull(service.stationInfo(stationId, locale), "station info")
            if (info != null && info.schemaVersion != 1) throw UnexpectedPayloadException("station info")
            StationInfoLookup(info)
        }

    fun departures(stationId: String): Flow<QueryState<DeparturesLookup>> =
        client.observe(StationDeparturesKey(stationId), DEPARTURES) {
            if (simulate) {
                DeparturesLookup(simulatedStationDepartures(railLines.catalog, stationId, IsraelTime.now()))
            } else {
                val departures = orNull(service.departures(stationId), "station departures")
                if (departures != null && departures.schemaVersion != 1) throw UnexpectedPayloadException("station departures")
                DeparturesLookup(departures)
            }
        }

    fun retryStationInfo(stationId: String) = client.invalidate { it is StationInfoKey && it.stationId == stationId }

    /** The body; null for the server's 404 (unknown station) and 503 (no source for it); anything else unexpected throws. */
    private fun <T> orNull(response: Response<T>, what: String): T? = when {
        response.isSuccessful -> response.body() ?: throw UnexpectedPayloadException(what)
        response.code() == 404 || response.code() == 503 -> null
        else -> throw HttpException(response)
    }

    companion object {
        const val LIVE_INTERVAL_MS = 30_000L
        private val retryOnce: (Int, Throwable) -> Boolean = { failures, _ -> failures < 2 }
        private val LIVE = QueryOptions(staleTime = 10_000, retry = retryOnce)
        private val BACKGROUND = QueryOptions(staleTime = 60_000, refetchInterval = 5 * 60_000L, retry = retryOnce)
        // A station's page changes rarely: an hour before it's asked for again, and a day in the cache
        private val STATION_INFO = QueryOptions(staleTime = 60 * 60_000L, cacheTime = 24 * 60 * 60_000L, retry = retryOnce)
        private val DEPARTURES = QueryOptions(staleTime = 10_000, refetchInterval = 30_000L, retry = retryOnce)
    }
}
