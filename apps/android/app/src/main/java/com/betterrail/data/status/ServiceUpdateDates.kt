package com.betterrail.data.status

import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime

/** A day, with the time on it where the time says something. */
data class UpdateMoment(val day: LocalDate, val time: LocalTime? = null)

/** When an announced change is in force, as short as it can be said (iOS ServiceStatusText.updateDates). */
sealed interface ServiceUpdateDates {
    /** In force with no end in sight: "Since Sat, 26 Dec" */
    data class Since(val day: LocalDate) : ServiceUpdateDates

    /** In force: "Until Fri, 8 Jan" */
    data class Until(val end: UpdateMoment) : ServiceUpdateDates

    /** To come, with no end: "From Sun, 10 Jan" */
    data class From(val start: UpdateMoment) : ServiceUpdateDates

    /** To come, one day of service: "Fri, 8 Jan" */
    data class Day(val day: LocalDate) : ServiceUpdateDates

    /** To come, some hours of one day: "Thu, 7 Jan 20:00–23:30" */
    data class Hours(val day: LocalDate, val from: LocalTime, val to: LocalTime) : ServiceUpdateDates

    /** To come: "Fri, 8 Jan – Sat, 9 Jan 18:00" */
    data class Range(val start: UpdateMoment, val end: UpdateMoment) : ServiceUpdateDates
}

/** Up to this hour an end is the end of the day before: a day's service runs into the small hours of the next. */
private val SERVICE_DAY_END: LocalTime = LocalTime.of(4, 0)

/** The change's dates, or null when its start doesn't read as a time, or when it is in force and says neither start nor end. */
val ServiceUpdate.dates: ServiceUpdateDates?
    get() {
        // One in force that doesn't say since when has been for long
        val from = if (validity.from == null) LocalDateTime.MIN else parseNaiveTime(validity.from) ?: return null
        val startsWithDay = !from.toLocalTime().isAfter(LocalTime.of(0, 1, 59))
        val start = UpdateMoment(from.toLocalDate(), from.toLocalTime().takeUnless { startsWithDay })
        val isCurrent = status == ServiceUpdateStatus.Current

        val to: LocalDateTime = validity.to?.let(::parseNaiveTime)
            ?: return when {
                validity.from == null -> null
                isCurrent -> ServiceUpdateDates.Since(start.day)
                else -> ServiceUpdateDates.From(start)
            }
        val lastDay = to.toLocalDate().minusDays(1)
        val isOneDay = lastDay == start.day
        val endsWithDay = to.toLocalTime().withSecond(0) <= SERVICE_DAY_END && lastDay >= start.day && (startsWithDay || !isOneDay)
        val end = if (endsWithDay) UpdateMoment(lastDay) else UpdateMoment(to.toLocalDate(), to.toLocalTime())
        return when {
            isCurrent -> ServiceUpdateDates.Until(end)
            endsWithDay && isOneDay -> ServiceUpdateDates.Day(start.day)
            to.toLocalDate() == start.day -> ServiceUpdateDates.Hours(start.day, from.toLocalTime(), to.toLocalTime())
            else -> ServiceUpdateDates.Range(start, end)
        }
    }
