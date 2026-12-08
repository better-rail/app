package com.betterrail.data.recurring

import com.betterrail.data.cache.QueryClient
import com.betterrail.data.cache.QueryKey
import com.betterrail.data.cache.QueryOptions
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.RecurringRide
import com.betterrail.data.prefs.RecurringRidesData
import com.betterrail.data.routes.RouteApi
import com.betterrail.data.time.IsraelTime
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.math.abs

/** The tag of a recurring ride's reminder notification */
fun reminderTag(recurringRideId: String) = "recurring-ride-$recurringRideId"

/** The most rides the server keeps per device (`MAX_RECURRING_RIDES`). */
const val MAX_RECURRING_RIDES = 10

/** A route, via station and departure time: what a weekly ride and a one-time ride can share. */
data class Trip(val originId: Int, val destinationId: Int, val viaStationId: Int?, val departureTime: String)

private fun RecurringRide.isTrip(trip: Trip) =
    originId == trip.originId && destinationId == trip.destinationId && viaStationId == trip.viaStationId && departureTime == trip.departureTime

/** The saved ride a save for `trip` replaces: the one-time ride on `date`, or without a date, the weekly ride. */
fun rideToSaveOver(rides: List<RecurringRide>, trip: Trip, date: String? = null): RecurringRide? =
    rides.find { it.isTrip(trip) && if (date != null) it.date == date else it.date.isNullOrEmpty() }

/** The saved ride for this trip's train on `date`: its one-time ride if there is one, else the weekly ride. */
fun findRecurringRide(rides: List<RecurringRide>, trip: Trip, date: String? = null): RecurringRide? =
    date?.let { rideToSaveOver(rides, trip, it) } ?: rideToSaveOver(rides, trip)

private val MINUTE_KEY: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm")

/** Whether a one-time ride's train already left, on Israel's clock. */
fun isPastOneTimeRide(ride: RecurringRide, now: LocalDateTime = IsraelTime.now()): Boolean =
    !ride.date.isNullOrEmpty() && "${ride.date}T${ride.departureTime}" <= now.format(MINUTE_KEY)

/** How long a one-time ride stays saved after its train left: its auto-start and reminder may still be on their way */
const val ONE_TIME_RIDE_KEEP_HOURS = 6L

/** A one-time ride that can be deleted: well past its departure, so nothing in flight still refers to it. */
fun isExpiredOneTimeRide(ride: RecurringRide, now: LocalDateTime = IsraelTime.now()): Boolean =
    isPastOneTimeRide(ride, now.minusHours(ONE_TIME_RIDE_KEEP_HOURS))

/**
 * The rides after adding `ride`, or replacing the one with its id. At the limit, one-time rides whose train left make
 * room, earliest first, as the sheet doesn't count them; a ride that still doesn't fit is left out.
 */
fun ridesAfterSave(rides: List<RecurringRide>, ride: RecurringRide, now: LocalDateTime = IsraelTime.now()): List<RecurringRide> {
    val kept = rides.filterNot { isExpiredOneTimeRide(it, now) }
    if (kept.any { it.id == ride.id }) return kept.map { if (it.id == ride.id) ride else it }
    val departed = kept.filter { isPastOneTimeRide(it, now) }.sortedBy { "${it.date}T${it.departureTime}" }
    val evicted = departed.take((kept.size + 1 - MAX_RECURRING_RIDES).coerceAtLeast(0)).map { it.id }.toSet()
    return (kept.filterNot { it.id in evicted } + ride).take(MAX_RECURRING_RIDES)
}

/**
 * Whether a push's occurrence (its departure, Israel time) is one the saved ride still runs on: its one date, or one of
 * its weekdays and not a date the rider skipped. A push queued before a pause, removal or edit fails this.
 */
fun isScheduledOccurrence(ride: RecurringRide, departure: LocalDateTime): Boolean {
    if (!ride.enabled) return false
    val date = departure.toLocalDate()
    return if (!ride.date.isNullOrEmpty()) ride.date == date.toString() else date.weekdayIndex() in ride.days && date.toString() !in ride.skipDates
}

// -- Which weekdays have a train at the ride's time (day-availability.ts) ----

/** The server starts the train leaving within this of the saved time (findTravel in apps/api) */
private const val DEPARTURE_TOLERANCE_MINUTES = 5L
/** Searching from a little before the departure keeps a train a few minutes early in the results */
private const val SEARCH_LEAD_MINUTES = 30L

/** Whether one of the departures is within the tolerance of `departureAt` (both Israel wall-clock times). */
fun hasTrainAround(departures: List<LocalDateTime>, departureAt: LocalDateTime): Boolean =
    departures.any { abs(IsraelTime.between(departureAt, it).toMillis()) <= DEPARTURE_TOLERANCE_MINUTES * 60_000 }

/** Sunday is 0, as the RN app and the server count weekdays. */
fun LocalDate.weekdayIndex(): Int = dayOfWeek.value % 7

/** The ride's departure on each weekday (index = weekday), from `now` on, `weeksAhead` weeks later. */
fun weekdayDepartures(now: LocalDateTime, departureTime: String, weeksAhead: Int = 0): List<LocalDateTime> {
    val time = LocalTime.parse(departureTime)
    val today = now.toLocalDate()
    return (0..6).map { day -> today.plusDays(((day - today.weekdayIndex() + 7) % 7 + weeksAhead * 7).toLong()).atTime(time) }
}

data class DayAvailabilityKey(val originId: String, val destinationId: String, val departureTime: String, val viaStationId: Int?) : QueryKey {
    override val queryName get() = "dayAvailability"
}

data class DateHasTrainKey(val originId: String, val destinationId: String, val departureAt: LocalDateTime, val viaStationId: Int?) : QueryKey {
    override val queryName get() = "dateHasTrain"
}

/** The device's recurring rides (RN `useRecurringRidesStore`), and the timetable checks their sheet makes. */
@Singleton
class RecurringRidesRepository @Inject constructor(
    @dagger.hilt.android.qualifiers.ApplicationContext private val context: android.content.Context,
    private val stores: AppStores,
    private val routeApi: RouteApi,
    private val client: QueryClient,
) {
    val rides: Flow<List<RecurringRide>> = stores.recurringRides.data.map { it.rides }.catch { emit(emptyList()) }

    /**
     * Whether the ride still runs on this occurrence, read as saved: a one-time ride whose train just left still counts
     * (its reminder or auto-start is for this very train), where [ridesForSync] would already have dropped it.
     */
    suspend fun runsOn(recurringRideId: String?, departure: LocalDateTime): Boolean =
        stores.recurringRides.data.first().rides.any { it.id == recurringRideId && isScheduledOccurrence(it, departure) }

    /**
     * The rides to sync, read so a failure throws instead of reading as "no rides" (which would delete the device),
     * with one-time rides whose train left dropped first, as the RN app does when it loads them.
     */
    suspend fun ridesForSync(): List<RecurringRide> {
        pruneExpired()
        return stores.recurringRides.data.first().rides
    }

    /** Adds the ride, or replaces the one with its id. */
    suspend fun save(ride: RecurringRide) = stores.recurringRides.updateData { data -> RecurringRidesData(ridesAfterSave(data.rides, ride)) }

    suspend fun setEnabled(id: String, enabled: Boolean) {
        stores.recurringRides.updateData { data -> data.copy(rides = data.rides.map { if (it.id == id) it.copy(enabled = enabled) else it }) }
        if (!enabled) cancelReminder(id)
    }

    suspend fun remove(id: String) {
        stores.recurringRides.updateData { data -> data.copy(rides = data.rides.filterNot { it.id == id }) }
        cancelReminder(id)
    }

    /** A reminder already in the shade for a ride that was paused or removed */
    private fun cancelReminder(id: String) {
        runCatching { androidx.core.app.NotificationManagerCompat.from(context).cancel(reminderTag(id), 0) }
    }

    /** Drops one-time rides whose train left; unchanged when there are none, so nothing re-syncs. */
    suspend fun pruneExpired() = stores.recurringRides.updateData { data ->
        val kept = data.rides.filterNot { isExpiredOneTimeRide(it) }
        if (kept.size == data.rides.size) data else RecurringRidesData(kept)
    }

    private suspend fun hasTrain(originId: String, destinationId: String, departureAt: LocalDateTime, viaStationId: Int?): Boolean {
        val searchFrom = departureAt.minusMinutes(SEARCH_LEAD_MINUTES)
        // Past midnight the search starts at the day's beginning instead
        val search = if (searchFrom.toLocalDate() == departureAt.toLocalDate()) searchFrom else departureAt.toLocalDate().atStartOfDay()
        val routes = routeApi.getRoutes(originId, destinationId, search, viaStationId?.toString())
        return hasTrainAround(routes.map { it.departureTime }, departureAt)
    }

    /**
     * For each weekday: true with a train at the departure time, false without one in this week nor the next (one
     * week can be a holiday), null while loading or when the timetable couldn't be read.
     */
    fun dayAvailability(originId: String, destinationId: String, departureTime: String, viaStationId: Int?): Flow<QueryState<List<Boolean?>>> =
        client.observe(DayAvailabilityKey(originId, destinationId, departureTime, viaStationId), OPTIONS) {
            val now = IsraelTime.now()
            val thisWeek = weekdayDepartures(now, departureTime)
            val nextWeek = weekdayDepartures(now, departureTime, 1)
            coroutineScope {
                (0..6).map { day ->
                    async {
                        runCatching {
                            hasTrain(originId, destinationId, thisWeek[day], viaStationId) || hasTrain(originId, destinationId, nextWeek[day], viaStationId)
                        }.getOrNull()
                    }
                }.awaitAll()
            }
        }

    fun dateHasTrain(originId: String, destinationId: String, departureAt: LocalDateTime, viaStationId: Int?): Flow<QueryState<Boolean>> =
        client.observe(DateHasTrainKey(originId, destinationId, departureAt, viaStationId), OPTIONS) {
            hasTrain(originId, destinationId, departureAt, viaStationId)
        }

    private companion object {
        val OPTIONS = QueryOptions(staleTime = 60 * 60 * 1000L, retry = { failures, _ -> failures < 2 })
    }
}
