package com.betterrail.data.history

import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import com.betterrail.data.ride.DebugProps
import com.betterrail.data.routes.Train
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.Serializable
import retrofit2.HttpException
import retrofit2.Response
import retrofit2.http.GET
import retrofit2.http.Query
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import javax.inject.Inject
import javax.inject.Singleton

/** Late in a train's history: this many minutes or more, as in a live ride. The service status asks more of a line, 7. */
const val LATE_MINUTES = 5

enum class DayOutcome { OnTime, Late, Cancelled, Unknown }

/** How a train did on one day where the rider gets off. A null [delayMinutes] is not known, which is not on time. */
@Serializable
data class HistoryDay(val date: String, val delayMinutes: Int? = null, val cancelled: Boolean = false) {
    val day: LocalDate get() = LocalDate.parse(date)

    val outcome: DayOutcome
        get() = when {
            cancelled -> DayOutcome.Cancelled
            delayMinutes == null -> DayOutcome.Unknown
            delayMinutes < LATE_MINUTES -> DayOutcome.OnTime
            else -> DayOutcome.Late
        }
}

/** A train's last days of the same timetable, the oldest first (the server's `/train-history`). */
@Serializable
data class TrainHistory(
    val schemaVersion: Int,
    /** When it is due by its usual timetable, "08:51", which today's may differ from; null without a day */
    val arrivalTime: String? = null,
    val days: List<HistoryDay> = emptyList(),
) {
    /** The days that tell something */
    val counted: Int get() = days.count { it.outcome != DayOutcome.Unknown }

    /** It ran on no day that tells something, so it has no usual delay */
    val onlyCancelled: Boolean get() = counted > 0 && days.none { it.delayMinutes != null }

    /** The middle day's delay */
    val usualDelay: Int? get() = days.mapNotNull { it.delayMinutes }.sorted().let { it.getOrNull((it.size - 1) / 2) }

    val arrival: LocalTime? get() = arrivalTime?.let(LocalTime::parse)
}

fun interface TrainHistoryService {
    @GET("train-history")
    suspend fun history(
        @Query("from") from: Int,
        @Query("to") to: Int,
        @Query("departure") departure: String,
        @Query("arrival") arrival: String,
    ): Response<TrainHistory>
}

/** The train by its times between the rider's two stations, as its number changes between days */
data class TrainHistoryKey(val from: Int, val to: Int, val departure: LocalDateTime, val arrival: LocalDateTime) : QueryKey {
    override val queryName get() = "trainHistory"

    constructor(train: Train) : this(train.originStationId, train.destinationStationId, train.departureTime, train.arrivalTime)
}

@Singleton
class TrainHistoryRepository @Inject constructor(private val service: TrainHistoryService, private val client: QueryClient) {
    /** Without a day when nothing is recorded of the train */
    fun history(key: TrainHistoryKey): Flow<QueryState<TrainHistory>> = client.observe(key, OPTIONS) {
        if (DebugProps.simulateTrainHistory) return@observe simulatedTrainHistory(key)
        val response = service.history(key.from, key.to, key.departure.toString(), key.arrival.toString())
        val history = when {
            response.isSuccessful -> response.body()
            // A server that doesn't have it yet
            response.code() == 404 -> null
            else -> throw HttpException(response)
        }
        // A newer schema is nothing this version can show
        history?.takeIf { it.schemaVersion == 1 } ?: TrainHistory(schemaVersion = 1)
    }

    private companion object {
        val OPTIONS = QueryOptions(staleTime = 5 * 60_000L, retry = { failures, _ -> failures < 2 })
    }
}

/**
 * Made-up days, one of five kinds by the time the train leaves: mixed, all on time, all late, with a cancelled one, and
 * all cancelled.
 */
internal fun simulatedTrainHistory(key: TrainHistoryKey): TrainHistory {
    val cancelled = -1
    val delays = listOf(
        listOf(null, null, 0, 3, 12, 0, 1, 5, 2, 18),
        listOf(null, null, null, null, null, null, null, 0, 0, 4),
        listOf(null, null, null, null, null, null, null, 11, 18, 7),
        listOf(0, 2, 0, cancelled, 0, 31, 1, 0, 6, 0),
        listOf(null, null, null, null, null, null, null, cancelled, cancelled, cancelled),
    ).let { it[(key.departure.hour + key.departure.minute) % it.size] }
    val last = key.departure.toLocalDate()
    return TrainHistory(
        schemaVersion = 1,
        arrivalTime = key.arrival.toLocalTime().toString(),
        days = delays.mapIndexed { index, delay ->
            HistoryDay(last.minusDays((delays.lastIndex - index).toLong()).toString(), delay.takeIf { it != cancelled }, delay == cancelled)
        },
    )
}
