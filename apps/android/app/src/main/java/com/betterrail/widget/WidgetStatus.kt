package com.betterrail.widget

import java.time.LocalDateTime
import java.time.temporal.ChronoUnit

/** What a widget shows, before it's put into words (RN WidgetState). */
sealed interface WidgetStatus {
    data object Unconfigured : WidgetStatus

    sealed interface Routed : WidgetStatus {
        val originId: String
        val destinationId: String
    }

    data class Loading(override val originId: String, override val destinationId: String) : Routed
    data class Failed(override val originId: String, override val destinationId: String) : Routed
    data class NoTrains(override val originId: String, override val destinationId: String) : Routed

    /** `daysAway` 0 is "next train", 1 "tomorrow", more "upcoming in N days", by the departure's calendar date. */
    data class Trains(
        override val originId: String,
        override val destinationId: String,
        val next: WidgetTrain,
        val later: List<WidgetTrain>,
        val daysAway: Int,
    ) : Routed

    companion object {
        fun of(route: Pair<String, String>?, schedule: WidgetRouteSchedule?, now: LocalDateTime): WidgetStatus {
            val (origin, destination) = route ?: return Unconfigured
            val upcoming = schedule?.trains.orEmpty().filter { it.departureTime > now }
            if (upcoming.isNotEmpty()) {
                val next = upcoming.first()
                val days = ChronoUnit.DAYS.between(now.toLocalDate(), next.departureTime.toLocalDate()).toInt()
                return Trains(origin, destination, next, upcoming.drop(1), days)
            }
            return when {
                schedule == null || schedule.fetchedAt == 0L -> if (schedule != null && schedule.failedAt > 0) Failed(origin, destination) else Loading(origin, destination)
                schedule.failedAt > schedule.fetchedAt -> Failed(origin, destination)
                // The fetch found nothing in the next days
                schedule.trains.isEmpty() -> NoTrains(origin, destination)
                // Everything fetched has left: a refresh is due
                else -> Loading(origin, destination)
            }
        }
    }
}

enum class WidgetLayout { Compact, Wide, Large }

/** The layout for the widget's current size, by grid cells of about 70dp (RN WidgetSize.getOptimalSize). */
object WidgetLayouts {
    private const val CELL_DP = 70

    fun forSize(widthDp: Float, heightDp: Float): WidgetLayout {
        val columns = ((widthDp + CELL_DP / 2) / CELL_DP).toInt()
        // Three rows in portrait measure at least four cells
        val rows = ((heightDp + CELL_DP / 2) / CELL_DP).toInt()
        return when {
            columns >= 4 && rows >= 4 -> WidgetLayout.Large
            columns >= 4 -> WidgetLayout.Wide
            else -> WidgetLayout.Compact
        }
    }

    /** Table rows that fit under the large widget's header without clipping. */
    fun largeRows(heightDp: Float): Int = ((heightDp.toInt() - 210) / 29).coerceIn(1, MAX_LARGE_ROWS)

    /** Upcoming rows that fit beside the wide widget's headline train. */
    fun wideRows(heightDp: Float): Int = ((heightDp.toInt() - 48) / 23).coerceIn(1, MAX_WIDE_ROWS)

    const val MAX_LARGE_ROWS = 16
    const val MAX_WIDE_ROWS = 5
}
