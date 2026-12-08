package com.betterrail.data.ride

import com.betterrail.data.routes.RouteItem
import kotlinx.serialization.Serializable
import java.util.concurrent.CopyOnWriteArraySet

/** One stop the alarm rings before: the train the rider gets off, by its index in the route, and when it rings (ms). */
@Serializable
data class AlarmStop(val train: Int, val fireDate: Long)

/** The ride's arrival alarm as the app keeps it (RN `ArrivalAlarm`). */
@Serializable
data class ArrivalAlarm(
    val rideId: String,
    val alarmId: String,
    val leadMinutes: Int,
    val stops: List<AlarmStop>,
    /** Missing on alarms set before the rider could choose, which ring with the system's sound */
    val sound: String? = null,
)

@Serializable
data class NotificationPermissionState(
    val granted: Boolean,
    /** Live Updates (Android 16+); null where the rider can't turn it on (see [liveUpdatesState]) */
    val canPromoteOngoing: Boolean? = null,
    val canScheduleExactAlarms: Boolean,
)

/** Live Updates as the permission sheet shows it: null (no row) when it's off and the phone has no page to turn it on. */
fun liveUpdatesState(allowed: Boolean, hasSettingsPage: Boolean): Boolean? = if (allowed || hasSettingsPage) allowed else null

/** A manual ride start needs the live ride's notifications and exact alarms; unknown counts as not allowed. */
fun canStartRide(permissions: NotificationPermissionState?): Boolean = permissions?.granted == true && permissions.canScheduleExactAlarms

/** Everything about the live ride the UI reads. */
data class RideState(
    val loading: Boolean = false,
    val id: String? = null,
    val route: RouteItem? = null,
    val permissions: NotificationPermissionState? = null,
    val rideCount: Int = 0,
    val arrivalAlarm: ArrivalAlarm? = null,
    /** The stops the rider chose to ring before, by train; null for the next stop */
    val arrivalAlarmStops: List<Int>? = null,
    /** The stops whose alarm already rang this ride, so a changed alarm doesn't ring them again */
    val arrivalAlarmRangStops: List<Int> = emptyList(),
    /** A ride whose server-side alarm couldn't be removed yet */
    val pendingArrivalAlarmRemoval: String? = null,
    /** The rider was already asked to let the alarm take over the lock screen */
    val arrivalAlarmFullScreenPrompted: Boolean = false,
)

/** In-process signals between the notification's receivers and the ride repository. */
object RideEvents {
    private val stopListeners = CopyOnWriteArraySet<() -> Unit>()

    /** Debug builds start rides without the server; their ids carry this prefix. */
    const val LOCAL_RIDE_PREFIX = "debug-local-"

    fun isLocalRide(rideId: String) = rideId.startsWith(LOCAL_RIDE_PREFIX)

    fun addStopListener(listener: () -> Unit): () -> Unit {
        stopListeners.add(listener)
        return { stopListeners.remove(listener) }
    }

    /** The rider stopped the ride from the notification. */
    fun notifyStopRequested() = stopListeners.forEach { it() }
}
