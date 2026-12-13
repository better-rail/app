package com.betterrail.data.push

import android.app.PendingIntent
import android.content.Context
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.betterrail.AlertActivity
import com.betterrail.R
import com.betterrail.liveride.SemanticColorCompat
import com.betterrail.notifications.Channels
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/**
 * What a tapped station alert or Delay Notification opens (RN open-station-alert.ts, open-delay-guard.ts). The data
 * comes from apps/api/src/station-alerts/notify.ts and apps/api/src/delay-guards/watcher.ts.
 */
sealed interface AlertTarget {
    /** The station's card, over the Service Status screen */
    data class Station(val stationId: String) : AlertTarget

    /** The trains from the boarding station to the destination, now */
    data class DelayGuard(val trainNumber: String, val originStationId: String, val destinationStationId: String) : AlertTarget

    companion object {
        const val STATION_ALERT = "station-alert"
        const val DELAY_GUARD = "delay-guard"

        fun parse(data: Map<String, String?>): AlertTarget? = when (data["type"]) {
            STATION_ALERT -> data["stationId"]?.takeIf { it.isNotEmpty() }?.let(::Station)
            DELAY_GUARD -> {
                val origin = data["originStationId"]
                val destination = data["destinationStationId"]
                if (origin.isNullOrEmpty() || destination.isNullOrEmpty()) null else DelayGuard(data["trainNumber"].orEmpty(), origin, destination)
            }
            else -> null
        }
    }
}

/** An alert's words, from the `notifee` field the server puts them in for Android. */
data class AlertWords(val title: String, val body: String) {
    companion object {
        fun parse(json: String?): AlertWords? {
            val obj = json?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() } ?: return null
            val title = (obj["title"] as? JsonPrimitive)?.contentOrNull ?: return null
            return AlertWords(title, (obj["body"] as? JsonPrimitive)?.contentOrNull.orEmpty())
        }
    }
}

/** Shows a station alert or Delay Notification the server sent as a data message (RN `handleAlertNotification`). */
object AlertNotifications {
    fun post(context: Context, data: Map<String, String>) {
        val target = AlertTarget.parse(data) ?: return
        val words = AlertWords.parse(data["notifee"]) ?: return
        val (channel, tag) = when (target) {
            is AlertTarget.Station -> Channels.STATION_ALERTS to "station-alert-${target.stationId}"
            is AlertTarget.DelayGuard -> Channels.DELAY_GUARD to "delay-guard-${target.trainNumber}@${target.originStationId}"
        }
        val open = PendingIntent.getActivity(
            context,
            tag.hashCode(),
            AlertActivity.intent(context, data - "notifee"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(context, Channels.resolve(context, channel))
            .setSmallIcon(R.drawable.notification_icon)
            .setColor(SemanticColorCompat.BRAND_COLOR)
            .setContentTitle(words.title)
            .setContentText(words.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(words.body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        // One per station or train: a newer alert about it replaces the older
        runCatching { NotificationManagerCompat.from(context).notify(tag, 0, notification) }
            .onFailure { Log.w("Push", "Couldn't post an alert", it) }
    }
}
