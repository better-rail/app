package com.betterrail.data.status

import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime

/**
 * A part of the day, as riders speak of it: for an hour Israel Railways didn't give, which is only how our server writes
 * "Saturday night".
 */
enum class DayPart { Morning, Noon, Afternoon, Evening, Night }

/** A day of service, with the part of it where that says something, or a day with the hour Israel Railways gave. */
data class ServiceMoment(val day: LocalDate, val part: DayPart? = null, val time: LocalTime? = null)

/**
 * When an announced change is in force, as short as it can be said (iOS ServiceDates). A day's service runs into the
 * small hours of the next, which are the night of the day before.
 */
sealed interface ServiceDates {
    /** In force with no end in sight: "Since Sat, 26 Dec" */
    data class Since(val start: ServiceMoment) : ServiceDates

    /** In force: "Until Fri, 8 Jan", "Until Fri, 8 Jan 14:30" */
    data class Until(val end: ServiceMoment) : ServiceDates

    /** To come, with no end: "From Sun, 10 Jan" */
    data class From(val start: ServiceMoment) : ServiceDates

    /** To come, on one day of service: "Fri, 8 Jan", "Sat evening, 2 Jan" */
    data class On(val moment: ServiceMoment) : ServiceDates

    /** To come, through some of one day: "Fri, 8 Jan, morning–noon" */
    data class Within(val day: LocalDate, val first: DayPart, val last: DayPart) : ServiceDates

    /** To come, between two hours given of one day: "Thu, 7 Jan 20:00–23:30" */
    data class Hours(val day: LocalDate, val from: LocalTime, val to: LocalTime) : ServiceDates

    /** To come, from the hour given through that day's service: "Thu, 7 Jan from 22:00" */
    data class After(val day: LocalDate, val time: LocalTime) : ServiceDates

    /** To come, until the hour given that day: "Fri, 8 Jan until 12:00" */
    data class Before(val start: ServiceMoment, val time: LocalTime) : ServiceDates

    /** To come: "Fri, 8 Jan – Sat evening, 9 Jan" */
    data class Range(val start: ServiceMoment, val end: ServiceMoment) : ServiceDates
}

/** The change's dates, or null when its start doesn't read as a time, or when it says neither start nor end. */
val ServiceUpdate.dates: ServiceDates?
    get() {
        if (validity.from != null && parseNaiveTime(validity.from) == null) return null
        return serviceDates(validity, isCurrent = status == ServiceUpdateStatus.Current)
    }

/** When the disruption ends, or null when it is open-ended. */
val Disruption.until: ServiceDates.Until?
    get() {
        val period = validity ?: return null
        return serviceDates(period, isCurrent = true) as? ServiceDates.Until
    }

private fun serviceDates(validity: DisruptionValidity, isCurrent: Boolean): ServiceDates? {
    val from = validity.from?.let(::parseNaiveTime)
    val to = validity.to?.let(::parseNaiveTime)
    val givenStart = from?.takeIf { validity.fromTimeGiven }
    val givenEnd = to?.takeIf { validity.toTimeGiven }
    if (to == null) {
        return when {
            from == null -> null
            isCurrent -> ServiceDates.Since(givenStart?.let(::givenMoment) ?: ServiceMoment(from.toLocalDate()))
            else -> ServiceDates.From(givenStart?.let(::givenMoment) ?: startMoment(from))
        }
    }
    val end = endMoment(to)
    if (from == null) return ServiceDates.Until(givenEnd?.let(::givenMoment) ?: end)
    // From midnight into the small hours: all of it is the night before
    val start = startMoment(from).let { if (end.day < it.day) ServiceMoment(end.day, DayPart.Night) else it }
    val isOneDay = start.day == end.day
    return when {
        isCurrent && givenEnd != null -> ServiceDates.Until(givenMoment(givenEnd))
        // "Until Saturday" says little on that Saturday's evening
        isCurrent -> ServiceDates.Until(if (isOneDay && start.part != null && end.part == null) end.copy(part = DayPart.Night) else end)
        givenStart != null && givenEnd != null && givenStart.toLocalDate() == givenEnd.toLocalDate() ->
            ServiceDates.Hours(givenStart.toLocalDate(), givenStart.toLocalTime(), givenEnd.toLocalTime())
        givenStart != null && givenEnd == null && isOneDay -> ServiceDates.After(givenStart.toLocalDate(), givenStart.toLocalTime())
        givenStart == null && givenEnd != null && givenEnd.toLocalDate() == start.day -> ServiceDates.Before(start, givenEnd.toLocalTime())
        givenStart != null || givenEnd != null || !isOneDay ->
            ServiceDates.Range(givenStart?.let(::givenMoment) ?: start, givenEnd?.let(::givenMoment) ?: end)
        start.part == null && end.part == null -> ServiceDates.On(start)
        else -> {
            val first = start.part ?: DayPart.Morning
            val last = end.part ?: DayPart.Night
            // An evening goes on into the night
            if (first >= last || first == DayPart.Evening) ServiceDates.On(ServiceMoment(start.day, first))
            else ServiceDates.Within(start.day, first, last)
        }
    }
}

private val NIGHT_END: LocalTime = LocalTime.of(4, 0)

private fun givenMoment(at: LocalDateTime) = ServiceMoment(at.toLocalDate(), time = at.toLocalTime())

private fun startMoment(from: LocalDateTime): ServiceMoment {
    val day = from.toLocalDate()
    val time = from.toLocalTime().withSecond(0)
    // Midnight, or the first trains: the whole day
    if (time <= LocalTime.of(0, 1) || (time >= NIGHT_END && time < LocalTime.of(6, 0))) return ServiceMoment(day)
    return ServiceMoment(if (time < NIGHT_END) day.minusDays(1) else day, partOf(day, time))
}

private fun endMoment(to: LocalDateTime): ServiceMoment {
    val day = to.toLocalDate()
    val time = to.toLocalTime().withSecond(0)
    if (time <= NIGHT_END) return ServiceMoment(day.minusDays(1))
    // "Until 23:59" is the whole day
    return ServiceMoment(day, if (time >= LocalTime.of(23, 30)) null else partOf(day, time))
}

private fun partOf(day: LocalDate, time: LocalTime): DayPart = when {
    time < NIGHT_END || time.hour >= 22 -> DayPart.Night
    time.hour < 12 -> DayPart.Morning
    time.hour < 14 -> DayPart.Noon
    // Saturday's trains start in the evening, which our server has begin at 16:00
    time.hour < (if (day.dayOfWeek == DayOfWeek.SATURDAY) 16 else 18) -> DayPart.Afternoon
    else -> DayPart.Evening
}
