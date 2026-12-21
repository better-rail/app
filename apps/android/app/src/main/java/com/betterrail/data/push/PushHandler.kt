package com.betterrail.data.push

import android.app.PendingIntent
import android.content.Context
import com.betterrail.ReminderActivity
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.betterrail.R
import com.betterrail.data.prefs.AppStores
import com.betterrail.data.prefs.ResetMarkers
import com.betterrail.data.recurring.RecurringRidesRepository
import com.betterrail.data.recurring.reminderTag
import com.betterrail.data.ride.ArrivalAlarms
import com.betterrail.data.ride.RideRepository
import com.betterrail.data.ride.epochToIsrael
import com.betterrail.data.routes.RouteApi
import com.betterrail.liveride.LiveRideNotifier
import com.betterrail.liveride.SemanticColorCompat
import com.betterrail.notifications.Channels
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.first
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import javax.inject.Inject
import javax.inject.Singleton

/** What a recurring ride's reminder carries for opening the route list at its departure. */
data class RecurringRideReminder(val recurringRideId: String, val originId: Int, val destinationId: Int, val departureAt: Long) {
    companion object {
        const val TYPE = "recurring-ride"

        fun parse(data: Map<String, String>): RecurringRideReminder? {
            if (data["type"] != TYPE) return null
            val id = data["recurringRideId"].orEmpty()
            val origin = data["originId"]?.toIntOrNull()
            val destination = data["destinationId"]?.toIntOrNull()
            val departure = data["departureAt"]?.toDoubleOrNull()?.toLong()
            if (id.isEmpty() || origin == null || destination == null || departure == null) return null
            return RecurringRideReminder(id, origin, destination, departure)
        }
    }
}

/** Remembers message ids for a few seconds, as FCM can deliver a data message twice. */
class PushDeduplicator(private val windowMs: Long = 5_000, private val now: () -> Long = System::currentTimeMillis) {
    private val recent = LinkedHashMap<String, Long>()

    @Synchronized
    fun isDuplicate(data: Map<String, String>): Boolean {
        val id = data["messageId"] ?: data["google.message_id"] ?: data["id"] ?: "${data["type"]}:${data.toSortedMap()}"
        val time = now()
        recent.entries.removeAll { time - it.value > windowMs }
        if (id in recent) return true
        recent[id] = time
        return false
    }
}

/**
 * Handles the server's data messages (RN notification-helpers.ts `handleFcmData`): live ride updates, arrival alarm
 * moves, recurring ride reminders and starts, station alerts. The messaging service and the
 * debug push receiver both come through here.
 */
@Singleton
class PushHandler @Inject constructor(
    @ApplicationContext private val context: Context,
    private val rides: RideRepository,
    private val alarms: ArrivalAlarms,
    private val routeApi: RouteApi,
    private val recurring: RecurringRidesRepository,
    private val stores: AppStores,
) {
    private val deduplicator = PushDeduplicator()

    /** Handles a data message the server sent at `sentAt` (FCM's send time), quickly: slow work goes to WorkManager. */
    suspend fun handle(data: Map<String, String>, sentAt: Long) {
        if (deduplicator.isDuplicate(data)) return
        Log.i(TAG, "Push ${data["type"]}")
        when (data["type"]) {
            "live-ride" -> rides.controller.processIncomingPush(data, sentAt)
            "arrival-alarm" -> moveArrivalAlarm(data, sentAt)
            RecurringRideReminder.TYPE -> postReminder(data)
            "auto-start-ride" -> AutoStartWorker.enqueue(context, data)
            // Station alerts, only for a station still followed: the server can go on pushing after the rider stopped
            // following it, or after "delete all data" forgot the stations while the unsubscribe couldn't reach it
            AlertTarget.STATION_ALERT -> if (!ResetMarkers.isInProgress(context) && followsStation(data)) AlertNotifications.post(context, data)
        }
    }

    /** Whether the alert is about a station the rider follows; an unreadable settings store doesn't drop the alert. */
    private suspend fun followsStation(data: Map<String, String>): Boolean {
        val target = AlertTarget.parse(data) as? AlertTarget.Station ?: return false
        val alerts = runCatching { stores.settings.data.first().stationAlerts }.getOrElse { return true }
        return alerts.any { it.stationId == target.stationId }
    }

    /** The server moved the arrival time: move the alarm, then tell the rider quietly. */
    private suspend fun moveArrivalAlarm(data: Map<String, String>, sentAt: Long) {
        val rideId = data["rideId"] ?: return
        val alarmId = data["alarmId"] ?: return
        val stops = parseStops(data["stops"]) ?: return
        if (stops.isEmpty()) return
        val moved = alarms.movePush(rideId, alarmId, stops, sentAt) ?: return
        val title = data["title"] ?: return
        LiveRideNotifier.postAlert(
            context,
            tag = com.betterrail.alarm.ArrivalAlarmScheduler.ALERT_TAG_PREFIX + rideId,
            channelId = Channels.ALARM_UPDATES,
            title = title,
            body = (if (moved) data["body"] else data["failedBody"]).orEmpty(),
            // Pointless once the last alarm rang
            timeoutMs = maxOf((stops.values.max() * 1000).toLong() - System.currentTimeMillis(), 60_000L),
        )
    }

    private fun parseStops(json: String?): Map<Int, Double>? {
        val array = json?.let { runCatching { Json.parseToJsonElement(it) as? JsonArray }.getOrNull() } ?: return null
        return array.associate { stop ->
            val obj = stop as? JsonObject ?: return null
            val train = (obj["train"] as? JsonPrimitive)?.intOrNull ?: return null
            val fireDate = (obj["fireDate"] as? JsonPrimitive)?.doubleOrNull ?: return null
            train to fireDate
        }
    }

    private suspend fun postReminder(data: Map<String, String>) {
        val reminder = RecurringRideReminder.parse(data) ?: return
        val title = data["title"] ?: return
        // Queued before the rider paused, removed or edited the ride (or deleted all data)
        if (ResetMarkers.isInProgress(context) || !recurring.runsOn(reminder.recurringRideId, reminder.departureTime())) return
        val open = PendingIntent.getActivity(
            context,
            reminder.recurringRideId.hashCode(),
            ReminderActivity.intent(context, reminder),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(context, Channels.resolve(context, Channels.REMINDERS))
            .setSmallIcon(R.drawable.notification_icon)
            .setColor(SemanticColorCompat.BRAND_COLOR)
            .setContentTitle(title)
            .setContentText(data["body"])
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        runCatching { NotificationManagerCompat.from(context).notify(reminderTag(reminder.recurringRideId), 0, notification) }
            .onFailure { Log.w(TAG, "Couldn't post the reminder", it) }
    }

    private companion object {
        const val TAG = "Push"
    }
}

/** Opens the route list at a tapped reminder's departure, on Israel's clock. */
fun RecurringRideReminder.departureTime() = epochToIsrael(departureAt)
