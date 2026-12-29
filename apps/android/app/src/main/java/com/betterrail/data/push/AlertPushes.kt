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
 * What a tapped station alert opens (RN open-station-alert.ts). The data comes from
 * apps/api/src/station-alerts/notify.ts. Delay Notifications aren't in the native apps, so their pushes are ignored.
 */
sealed interface AlertTarget {
    /** The station's card, over the Service Status screen */
    data class Station(val stationId: String) : AlertTarget

    companion object {
        const val STATION_ALERT = "station-alert"

        fun parse(data: Map<String, String?>): AlertTarget? = when (data["type"]) {
            STATION_ALERT -> data["stationId"]?.takeIf { it.isNotEmpty() }?.let(::Station)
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

/** Shows a station alert the server sent as a data message (RN `handleAlertNotification`). */
object AlertNotifications {
    /** Each station alert's notification tag starts with this, so "delete all data" can take them all down */
    const val STATION_TAG_PREFIX = "station-alert-"

    /**
     * One notification per station, which a newer alert replaces; the evening-before notice about planned works
     * (`stage: upcoming`) has its own, so tonight's delays don't take tomorrow's works off the shade, and so do the
     * trains an alert names (`stage: train-616`), as one being cancelled holds after the next is late too.
     */
    fun stationTag(stationId: String, data: Map<String, String>): String =
        "$STATION_TAG_PREFIX$stationId" + data["stage"]?.let { "-$it" }.orEmpty()

    fun post(context: Context, data: Map<String, String>) {
        val target = AlertTarget.parse(data) ?: return
        val words = AlertWords.parse(data["notifee"]) ?: return
        val (channel, tag) = when (target) {
            is AlertTarget.Station -> Channels.STATION_ALERTS to stationTag(target.stationId, data)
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
        runCatching { NotificationManagerCompat.from(context).notify(tag, 0, notification) }
            .onFailure { Log.w("Push", "Couldn't post an alert", it) }
    }
}
