package com.betterrail.data.status

import java.time.LocalDateTime

// Whether a station is open right now, from the opening hours of its entrances, and the labels for those hours (RN
// screens/service-status/station-hours.ts). Pure: the clock comes in as Israel's wall-clock day and minute.

/** Israel's wall clock: the day of the week (1 = Sunday … 7 = Saturday) and minutes past midnight. */
data class WallClock(val day: Int, val minutes: Int)

sealed interface OpenState {
    /** Open now; [until] is "HH:mm", or null when open around the clock */
    data class Open(val until: String?) : OpenState

    /** Closed now; [opensAt] is the next opening, with its day; null when no opening is listed */
    data class Closed(val opensAt: Opening?) : OpenState

    /** No entrance hours to go by */
    data object Unknown : OpenState
}

data class Opening(val day: Int, val time: String)

/** The wall clock of an Israel local time. */
fun wallClockOf(time: LocalDateTime): WallClock = WallClock(time.dayOfWeek.value % 7 + 1, time.hour * 60 + time.minute)

private fun minutesOf(clock: String): Int {
    val (h, m) = clock.split(":").map { it.trim().toInt() }
    return h * 60 + m
}

/** The day [ahead] days after [day] (1 = Sunday … 7 = Saturday); [ahead] may be negative. */
private fun dayAfter(day: Int, ahead: Int): Int = ((day - 1 + ahead + 7 * 7) % 7) + 1

/** Whether a row of the table has the entrance open at [clock], and until when (null inside: around the clock). */
private fun openUnder(hours: StationHours, clock: WallClock): OpenState.Open? {
    if (hours.closed) return null
    if (hours.allDay) return if (clock.day in hours.days) OpenState.Open(null) else null
    val opensAt = hours.opens ?: return null
    val closesAt = hours.closes ?: return null
    val opens = minutesOf(opensAt)
    val closes = minutesOf(closesAt)
    val spansMidnight = closes <= opens
    if (clock.day in hours.days) {
        val open = if (spansMidnight) clock.minutes >= opens else clock.minutes in opens until closes
        if (open) return OpenState.Open(closesAt)
    }
    // The small hours of a span that started the day before
    if (spansMidnight && dayAfter(clock.day, -1) in hours.days && clock.minutes < closes) return OpenState.Open(closesAt)
    return null
}

/** The next time any of [rows] opens after [clock], looking a week ahead. */
private fun nextOpening(rows: List<StationHours>, clock: WallClock): Opening? {
    for (ahead in 0 until 7) {
        val day = dayAfter(clock.day, ahead)
        val first = rows.asSequence()
            .filter { !it.closed && day in it.days }
            .mapNotNull { if (it.allDay) "00:00" else it.opens }
            .filter { ahead > 0 || minutesOf(it) > clock.minutes }
            .minByOrNull(::minutesOf)
        if (first != null) return Opening(day, first)
    }
    return null
}

/** The rows of the table that are the entrances' own hours. */
private fun entranceHours(entrances: List<StationEntrance>) = entrances.flatMap { e -> e.hours.filter { it.kind == StationHoursKind.Entrance } }

/** Minutes from [clock] to a closing time, counting one past midnight as tomorrow's. */
private fun lateness(closes: String, clock: WallClock): Int {
    val minutes = minutesOf(closes)
    return if (minutes <= clock.minutes) minutes + 24 * 60 - clock.minutes else minutes - clock.minutes
}

/** Whether the station is open at [clock]: it is while any entrance is. */
fun stationOpenState(entrances: List<StationEntrance>, clock: WallClock): OpenState {
    val rows = entranceHours(entrances)
    if (rows.isEmpty()) return OpenState.Unknown
    val open = rows.mapNotNull { openUnder(it, clock) }
    if (open.isNotEmpty()) {
        // The latest closing wins; around the clock beats them all
        if (open.any { it.until == null }) return OpenState.Open(null)
        val closings = open.map { it.until!! }
        return OpenState.Open(closings.reduce { a, b -> if (lateness(b, clock) > lateness(a, clock)) b else a })
    }
    return OpenState.Closed(nextOpening(rows, clock))
}

/** An entrance closing within this many minutes is "closing soon". */
const val CLOSING_SOON_MINUTES = 30

enum class OpenBadge { Open, ClosingSoon, Closed }

/** How an entrance's badge reads for its open state at [clock]; null when it lists no hours. */
fun openBadgeOf(state: OpenState, clock: WallClock): OpenBadge? = when (state) {
    OpenState.Unknown -> null
    is OpenState.Closed -> OpenBadge.Closed
    is OpenState.Open -> if (state.until != null && lateness(state.until, clock) <= CLOSING_SOON_MINUTES) OpenBadge.ClosingSoon else OpenBadge.Open
}

/**
 * The days a row applies to as ranges: [1,2,3,4,5] → "Sun–Thu", [6] → "Fri", [1,3] → "Sun, Tue". [dayName] names a
 * day (1 = Sunday) in the user's language.
 */
fun dayRangeLabel(days: List<Int>, dayName: (Int) -> String): String {
    val sorted = days.toSortedSet().toList()
    if (sorted.isEmpty()) return ""
    val ranges = ArrayList<String>()
    var start = sorted[0]
    var end = sorted[0]
    fun flush() {
        ranges += if (start == end) dayName(start) else "${dayName(start)}–${dayName(end)}"
    }
    for (day in sorted.drop(1)) {
        if (day == end + 1) {
            end = day
        } else {
            flush()
            start = day
            end = day
        }
    }
    flush()
    return ranges.joinToString(", ")
}

/** The rows of one kind, in the order of their first day, for a table. */
fun hoursOfKind(entrance: StationEntrance, kind: StationHoursKind): List<StationHours> =
    entrance.hours.filter { it.kind == kind }.sortedBy { it.days.minOrNull() ?: Int.MAX_VALUE }
