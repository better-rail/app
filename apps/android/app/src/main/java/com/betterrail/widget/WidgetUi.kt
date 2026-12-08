package com.betterrail.widget

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import com.betterrail.R
import com.betterrail.data.ride.AppLanguages
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.time.DateFormatting
import com.betterrail.data.time.IsraelTime
import com.betterrail.data.time.locale

enum class LabelTone { Next, Later }

/** What tapping the widget does. */
sealed interface WidgetTap {
    data object Configure : WidgetTap
    data object Retry : WidgetTap
    data class Open(val uri: String) : WidgetTap
}

data class WidgetRow(val departure: String, val arrival: String, val duration: String, val platform: String, val train: String)

/** The column and section titles. */
data class WidgetHeaders(
    val upcoming: String,
    val arrival: String,
    val platform: String,
    val trainNumber: String,
    val depart: String,
    val arrive: String,
    val duration: String,
    val train: String,
)

/** A widget's texts in the app language, ready to lay out. */
data class WidgetUi(
    val title: String,
    val subtitle: String,
    val label: String?,
    val labelTone: LabelTone,
    val time: String,
    val arrival: String,
    /** The bottom line: "Platform 3", or an error */
    val platform: String,
    val train: String,
    /** The large widget's metric columns */
    val platformValue: String,
    val trainValue: String,
    /** The trains after the headline one; the wide widget only lists the same day's */
    val rows: List<WidgetRow>,
    val sameDayRows: Int,
    val photo: Bitmap?,
    val tap: WidgetTap,
    val reversible: Boolean,
    val rtl: Boolean,
    /** 12-hour times are wider, so the headline shrinks */
    val twelveHour: Boolean,
    val headers: WidgetHeaders,
)

/** Puts a [WidgetStatus] into words, as the RN WidgetStateRenderer did. */
class WidgetUiFactory(context: Context, private val stations: StationsRepository) {
    private val language: AppLanguage = AppLanguages.current(context)
    private val res = AppLanguages.localized(context).resources
    private val twelveHour = AppLanguages.use12HourClock(context)

    private val headers = WidgetHeaders(
        upcoming = res.getString(R.string.widget_upcoming),
        arrival = res.getString(R.string.widget_arrival_caps),
        platform = res.getString(R.string.widget_platform_caps),
        trainNumber = res.getString(R.string.widget_train_no_caps),
        depart = res.getString(R.string.widget_depart_caps),
        arrive = res.getString(R.string.widget_arrive_caps),
        duration = res.getString(R.string.widget_duration_caps),
        train = res.getString(R.string.widget_train_caps),
    )

    private fun name(id: String, fallback: String) = stations[id]?.name(language) ?: fallback

    private fun time(train: WidgetTrain, arrival: Boolean = false) =
        DateFormatting.time(if (arrival) train.arrivalTime else train.departureTime, twelveHour)

    private fun duration(train: WidgetTrain): String {
        val minutes = IsraelTime.between(train.departureTime, train.arrivalTime).toMinutes().toInt()
        return if (minutes >= 60) {
            res.getString(R.string.widget_duration_hours_minutes, minutes / 60, minutes % 60)
        } else {
            res.getString(R.string.widget_duration_minutes, minutes)
        }
    }

    private fun upper(text: String) = text.uppercase(language.locale())

    fun build(status: WidgetStatus, family: WidgetFamily, config: WidgetConfig?, photo: Bitmap?): WidgetUi {
        val blank = WidgetUi(
            title = "", subtitle = "", label = null, labelTone = LabelTone.Next, time = PLACEHOLDER_TIME, arrival = PLACEHOLDER_TIME,
            platform = "", train = "", platformValue = "--", trainValue = NO_TRAIN, rows = emptyList(), sameDayRows = 0, photo = photo,
            tap = WidgetTap.Configure, reversible = false, rtl = language.isRtl, twelveHour = twelveHour, headers = headers,
        )
        if (status !is WidgetStatus.Routed) {
            return blank.copy(title = res.getString(R.string.widget_tap_to_configure), subtitle = res.getString(R.string.widget_select_your_route))
        }
        val routed = blank.copy(
            title = name(status.originId, config?.originName.orEmpty()),
            subtitle = name(status.destinationId, config?.destinationName.orEmpty()),
            tap = WidgetTap.Open(deepLink(family, status.originId, status.destinationId)),
            reversible = config?.allowRouteReversal == true,
        )
        return when (status) {
            is WidgetStatus.Loading -> routed.copy(label = upper(res.getString(R.string.widget_loading)))
            is WidgetStatus.Failed -> routed.copy(
                label = res.getString(R.string.widget_next_train),
                platform = res.getString(R.string.widget_connection_error) + " ⋅ " + res.getString(R.string.widget_tap_to_retry),
                tap = WidgetTap.Retry,
            )
            is WidgetStatus.NoTrains -> routed.copy(label = upper(res.getString(R.string.widget_no_trains)), platform = res.getString(R.string.widget_check_schedule))
            is WidgetStatus.Trains -> {
                val next = status.next
                val label = when (status.daysAway) {
                    0 -> res.getString(R.string.widget_next_train)
                    1 -> res.getString(R.string.widget_tomorrow)
                    else -> res.getQuantityString(R.plurals.widget_upcoming_in_days, status.daysAway, status.daysAway)
                }
                val day = next.departureTime.toLocalDate()
                routed.copy(
                    label = label,
                    labelTone = if (status.daysAway == 0) LabelTone.Next else LabelTone.Later,
                    time = time(next),
                    arrival = time(next, arrival = true),
                    platform = if (next.platform > 0) res.getString(R.string.widget_platform_number, next.platform.toString()) else "",
                    train = res.getString(R.string.widget_train_number, next.trainNumber.toString()),
                    platformValue = if (next.platform > 0) next.platform.toString() else "-",
                    trainValue = next.trainNumber.toString(),
                    rows = status.later.take(WidgetLayouts.MAX_LARGE_ROWS).map { train ->
                        WidgetRow(
                            departure = time(train),
                            arrival = time(train, arrival = true),
                            duration = duration(train),
                            platform = if (train.platform > 0) train.platform.toString() else "-",
                            train = train.trainNumber.toString(),
                        )
                    },
                    // The service day runs until 02:00 the next morning
                    sameDayRows = status.later.takeWhile { it.departureTime < day.plusDays(1).atTime(2, 0) }.size,
                )
            }
        }
    }

    /** Sample trains for the widget picker and the pin dialog (RN widget-previews). */
    fun sample(family: WidgetFamily, originId: String, destinationId: String, photo: Bitmap?): WidgetUi {
        val base = java.time.LocalDate.now(IsraelTime.zone).atStartOfDay()
        fun at(clock: String) = base.plusMinutes(clock.substringBefore(':').toLong() * 60 + clock.substringAfter(':').toLong()).toString()
        val (next, later) = if (family == WidgetFamily.Large) {
            WidgetTrain(at("06:32"), at("06:58"), 1, 261, 0) to listOf(
                WidgetTrain(at("06:55"), at("07:29"), 2, 257, 0),
                WidgetTrain(at("07:18"), at("07:44"), 3, 521, 0),
                WidgetTrain(at("07:41"), at("08:22"), 2, 259, 0),
                WidgetTrain(at("08:05"), at("08:31"), 3, 971, 0),
            )
        } else {
            WidgetTrain(at("08:15"), at("08:52"), 2, 124, 0) to listOf(
                WidgetTrain(at("08:45"), at("09:22"), 2, 126, 0),
                WidgetTrain(at("09:15"), at("09:52"), 2, 128, 0),
                WidgetTrain(at("09:45"), at("10:22"), 2, 130, 0),
                WidgetTrain(at("10:15"), at("10:52"), 2, 132, 0),
            )
        }
        val status = WidgetStatus.Trains(originId, destinationId, next, later, daysAway = 0)
        return build(status, family, null, photo).copy(tap = WidgetTap.Open(deepLink(family, originId, destinationId)))
    }

    companion object {
        const val PLACEHOLDER_TIME = "--:--"
        const val NO_TRAIN = "---"

        /** The RN widget's link, which the app (and RN builds) open as that route's list. */
        fun deepLink(family: WidgetFamily, originId: String, destinationId: String): String =
            Uri.Builder().scheme("betterrail").authority(family.linkHost)
                .appendQueryParameter("originId", originId)
                .appendQueryParameter("destinationId", destinationId)
                .build().toString()
    }
}
