package com.betterrail.widget

import com.betterrail.data.routes.RouteItem
import com.betterrail.data.routes.withoutSlowerAlternatives
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import java.time.LocalDateTime

/** A departure as the widget shows it: the route's first train, and how many changes the route takes. */
@Serializable
data class WidgetTrain(
    /** Israel wall-clock ISO date-times */
    val departure: String,
    val arrival: String,
    val platform: Int,
    val trainNumber: Int,
    val changes: Int,
) {
    val departureTime: LocalDateTime get() = LocalDateTime.parse(departure)
    val arrivalTime: LocalDateTime get() = LocalDateTime.parse(arrival)
}

/** One route's upcoming departures, already filtered by the widget's change limit. */
@Serializable
data class WidgetRouteSchedule(
    val fetchedAt: Long = 0,
    val trains: List<WidgetTrain> = emptyList(),
    /** The last fetch failed at this time (a later success clears it) */
    val failedAt: Long = 0,
)

/** Every placed widget's schedule, by [WidgetSchedules.key]; replaces the RN widget's Room cache. */
@Serializable
data class WidgetSchedules(val routes: Map<String, WidgetRouteSchedule> = emptyMap()) {
    companion object {
        fun key(originId: String, destinationId: String, maxChanges: Int?) = "$originId-$destinationId-${maxChanges ?: "any"}"
    }
}

/** How the widget fetches and ages its schedule. */
object WidgetScheduleLogic {
    /** The large widget's longest table plus its headline train */
    const val ENOUGH_UPCOMING = 17
    const val REFRESH_AFTER_MS = 60 * 60_000L
    const val RETRY_EMPTY_AFTER_MS = 30 * 60_000L

    fun toTrain(route: RouteItem) = WidgetTrain(
        departure = route.departureTime.toString(),
        arrival = route.arrivalTime.toString(),
        platform = route.trains.first().originPlatform,
        trainNumber = route.trains.first().trainNumber,
        changes = route.trains.size - 1,
    )

    /**
     * Today's departures, then the next days' until there are enough to fill the large widget. Days with nothing left
     * (Shabbat, holidays) are skipped for up to three days, as the route list's search does. A later day that fails
     * keeps what was already found, as the RN widget showed today's trains before extending them; cancelled journeys
     * are left out.
     */
    suspend fun fetch(getDay: suspend (LocalDateTime) -> List<RouteItem>, now: LocalDateTime, maxChanges: Int?): List<WidgetTrain> {
        // By itinerary: two journeys can board the same train and change differently
        val trains = LinkedHashMap<String, WidgetTrain>()
        fun upcoming() = trains.values.count { it.departureTime > now }
        suspend fun load(day: LocalDateTime, required: Boolean, extra: Boolean = false): Boolean {
            val routes = try {
                getDay(day)
            } catch (e: Exception) {
                if (e is CancellationException || required || (!extra && upcoming() == 0)) throw e
                return false
            }
            withoutSlowerAlternatives(
                routes.filter { !it.isCancelled && it.trains.isNotEmpty() && (maxChanges == null || it.trains.size - 1 <= maxChanges) },
            ).forEach { trains[it.id] = toTrain(it) }
            return true
        }

        // Before 02:00 the night's last trains belong to yesterday's service day
        if (now.hour < 2) load(now.toLocalDate().minusDays(1).atStartOfDay(), required = false, extra = true)
        for (offset in 0L..3L) {
            if (!load(now.toLocalDate().plusDays(offset).atStartOfDay(), required = offset == 0L)) break
            val upcoming = upcoming()
            if (upcoming >= ENOUGH_UPCOMING || (offset >= 1 && upcoming > 0)) break
        }
        return trains.values.filter { it.departureTime > now }.sortedBy { it.departureTime }
    }

    fun needsRefresh(schedule: WidgetRouteSchedule?, now: LocalDateTime, nowMillis: Long): Boolean {
        if (schedule == null || schedule.fetchedAt == 0L) return true
        val age = nowMillis - schedule.fetchedAt
        // Fetched "in the future": the clock was set back, and trains in between may be missing
        if (age < 0) return true
        if (age >= REFRESH_AFTER_MS) return true
        if (schedule.trains.none { it.departureTime > now }) {
            // Everything fetched has left: fetch now. Nothing in the next days (a holiday) is checked again now and then
            return schedule.trains.isNotEmpty() || age >= RETRY_EMPTY_AFTER_MS
        }
        return false
    }

    /** The next time a shown departure leaves, when the widget has to move on to the next train. */
    fun nextDeparture(schedules: Collection<WidgetRouteSchedule>, now: LocalDateTime): LocalDateTime? =
        schedules.flatMap { it.trains }.map { it.departureTime }.filter { it > now }.minOrNull()
}
