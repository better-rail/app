package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.Train
import com.betterrail.data.routes.hasPassedStation
import com.betterrail.data.routes.stationDelay
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * A live ride as the ride history keeps it, for the statistics screen (`RideRecord.swift`). Only what can't be worked
 * out later: distances, durations and station names come from the stations and times. An unknown value is null, never a
 * default, so a ride without live data doesn't count as punctual. Times are epoch ms.
 */
@Serializable
data class RideRecord(
    /** The server's ride id */
    val id: String,
    /** Null for a ride first seen when it ended, e.g. one the RN app started */
    val source: Source? = null,
    val startedAt: Long? = null,
    /** Null while it runs, and for good when the app never saw how it ended */
    val end: End? = null,
    val stoppedAt: Long? = null,
    /**
     * The delay the server reported the arrival with, over any forecast. The server also says 0 when it had no live
     * data, so a 0 alone doesn't prove the train was on time.
     */
    val reportedArrivalDelay: Int? = null,
    val legs: List<Leg> = emptyList(),
) {
    @Serializable
    enum class Source {
        /** The rider started it */
        @SerialName("manual") Manual,

        /** The server started it for a recurring ride */
        @SerialName("automatic") Automatic,
    }

    @Serializable
    enum class End {
        /** Seen reaching the destination */
        @SerialName("arrived") Arrived,

        /** The rider ended it, at `stoppedAt`: possibly long before the destination, or a while after it */
        @SerialName("stopped") Stopped,
    }

    @Serializable
    data class Leg(
        val trainNumber: Int,
        val originStationId: Int,
        val destinationStationId: Int,
        /** Scheduled */
        val departureTime: Long,
        val arrivalTime: Long,
        /** The stops between the two stations, in order */
        val stopStationIds: List<Int> = emptyList(),
        /**
         * Minutes late where the rider boards and gets off, as last forecast; null when never known. Each with when it
         * was forecast, so one from before the trip isn't taken for how it went.
         */
        val departureDelay: Int? = null,
        val departureDelayAt: Long? = null,
        val arrivalDelay: Int? = null,
        val arrivalDelayAt: Long? = null,
        val isCancelled: Boolean = false,
        /** The train skipped the boarding / alighting station */
        val originCancelled: Boolean = false,
        val destinationCancelled: Boolean = false,
    ) {
        /** The newer known delays win, whichever arrives first; the schedule stays the one the ride started with */
        fun merge(other: Leg): Leg {
            fun replaces(delay: Int?, at: Long?, known: Int?, knownAt: Long?) =
                delay != null && (known == null || (at ?: Long.MIN_VALUE) >= (knownAt ?: Long.MIN_VALUE))
            val departure = if (replaces(other.departureDelay, other.departureDelayAt, departureDelay, departureDelayAt)) other else this
            val arrival = if (replaces(other.arrivalDelay, other.arrivalDelayAt, arrivalDelay, arrivalDelayAt)) other else this
            return copy(
                departureDelay = departure.departureDelay,
                departureDelayAt = departure.departureDelayAt,
                arrivalDelay = arrival.arrivalDelay,
                arrivalDelayAt = arrival.arrivalDelayAt,
                isCancelled = isCancelled || other.isCancelled,
                originCancelled = originCancelled || other.originCancelled,
                destinationCancelled = destinationCancelled || other.destinationCancelled,
            )
        }
    }

    /**
     * Adds what another sighting of the same ride knows. The order doesn't matter: a late start fills in a ride that
     * already ended, and never reopens it.
     */
    fun merge(other: RideRecord): RideRecord = copy(
        source = if (source == Source.Manual || other.source == Source.Manual) Source.Manual else source ?: other.source,
        startedAt = startedAt ?: other.startedAt,
        end = end ?: other.end,
        stoppedAt = if (end == null || end == other.end) stoppedAt ?: other.stoppedAt else stoppedAt,
        reportedArrivalDelay = reportedArrivalDelay ?: other.reportedArrivalDelay,
        legs = if (legs.map { it.trainNumber } == other.legs.map { it.trainNumber }) legs.zip(other.legs, Leg::merge) else legs,
    )

    /** The server's last word on the ride: it arrived, this late */
    fun arrived(delay: Int): RideRecord = copy(end = end ?: End.Arrived, reportedArrivalDelay = reportedArrivalDelay ?: maxOf(0, delay))

    /**
     * Whether a newer sighting still says all this one does. When it doesn't, e.g. a station's forecast is gone once
     * the train left it, this one must be recorded before it's replaced.
     */
    fun isCoveredBy(newer: RideRecord): Boolean = merge(newer).legs == newer.legs

    companion object {
        /** @param delaysAt when the route's live delays were read */
        fun of(
            id: String,
            route: RouteItem,
            delaysAt: Long?,
            source: Source? = null,
            startedAt: Long? = null,
            end: End? = null,
            stoppedAt: Long? = null,
        ) = RideRecord(id, source, startedAt, end, stoppedAt, legs = route.trains.map { leg(it, delaysAt) })

        private fun leg(train: Train, delaysAt: Long?): Leg {
            val departureDelay = knownDelay(train, train.originStationId, train.departureTime.epochMs(), delaysAt)
            val arrivalDelay = knownDelay(train, train.destinationStationId, train.arrivalTime.epochMs(), delaysAt)
            return Leg(
                trainNumber = train.trainNumber,
                originStationId = train.originStationId,
                destinationStationId = train.destinationStationId,
                departureTime = train.departureTime.epochMs(),
                arrivalTime = train.arrivalTime.epochMs(),
                stopStationIds = train.stopStations.map { it.stationId },
                departureDelay = departureDelay,
                departureDelayAt = delaysAt.takeIf { departureDelay != null },
                arrivalDelay = arrivalDelay,
                arrivalDelayAt = delaysAt.takeIf { arrivalDelay != null },
                isCancelled = train.isCancelled,
                originCancelled = train.originCancelled,
                destinationCancelled = train.destinationCancelled,
            )
        }

        /**
         * [stationDelay], but null when the API didn't know the delay at this station, which [stationDelay] reads as the
         * train's current delay or as on time. The train's own delay only counts without any station forecasts and until
         * the train is through the station: later on it says how late the train is somewhere else.
         */
        private fun knownDelay(train: Train, stationId: Int, scheduled: Long, seenAt: Long?): Int? {
            val delay = stationDelay(train, stationId)
            if (stationId in train.stationDelays) return delay
            if (train.stationDelays.isNotEmpty() || train.position?.delayMinutes == null || hasPassedStation(train, stationId)) return null
            return delay.takeIf { seenAt != null && seenAt <= scheduled + (delay + 2) * MINUTE_MS }
        }
    }
}

/** Every ride, in the order they were first recorded */
@Serializable
data class RideHistoryData(val version: Int = 1, val rides: List<RideRecord> = emptyList()) {
    fun record(ride: RideRecord): RideHistoryData {
        // The ride is nearly always the newest
        val index = rides.indexOfLast { it.id == ride.id }
        return when {
            index >= 0 -> copy(rides = rides.toMutableList().also { it[index] = it[index].merge(ride) })
            ride.legs.isEmpty() -> this
            else -> copy(rides = rides + ride)
        }
    }
}
