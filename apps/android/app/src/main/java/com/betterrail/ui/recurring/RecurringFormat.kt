package com.betterrail.ui.recurring

import android.content.Context
import com.betterrail.R
import com.betterrail.data.stations.AppLanguage
import com.betterrail.data.time.locale
import java.time.LocalDate
import java.time.format.DateTimeFormatter

// recurring-ride-format.ts: weekday and date labels as date-fns writes them in each language

val WEEKDAYS = (0..6).toList()
val WORKWEEK = listOf(0, 1, 2, 3, 4)

// A Sunday, to name the weekdays in the app's language
private val A_SUNDAY = LocalDate.of(2026, 11, 15)

/** date-fns "EEEEEE": "Su", "א׳"… */
fun weekdayName(day: Int, language: AppLanguage): String = when (language) {
    AppLanguage.English -> listOf("Su", "Mo", "Tu", "We", "Th", "Fr", "Sa")
    AppLanguage.Hebrew -> listOf("א׳", "ב׳", "ג׳", "ד׳", "ה׳", "ו׳", "ש׳")
    AppLanguage.Russian -> listOf("вс", "пн", "вт", "ср", "чт", "пт", "сб")
    AppLanguage.Arabic -> listOf("أحد", "اثنين", "ثلاثاء", "أربعاء", "خميس", "جمعة", "سبت")
}[day]

/** "Sunday", for screen readers */
fun weekdayFullName(day: Int, language: AppLanguage): String =
    A_SUNDAY.plusDays(day.toLong()).format(DateTimeFormatter.ofPattern("EEEE", language.locale()))

/** A one-time ride's date, short: "Tu, 17 Nov" */
fun rideDateShort(date: String, language: AppLanguage): String {
    val day = LocalDate.parse(date)
    return "${weekdayName(day.dayOfWeek.value % 7, language)}, ${day.format(DateTimeFormatter.ofPattern("d MMM", language.locale()))}"
}

/** A one-time ride's date: "Tuesday, 17 November" */
fun rideDateLabel(date: String, language: AppLanguage): String =
    LocalDate.parse(date).format(DateTimeFormatter.ofPattern("EEEE, d MMMM", language.locale()))

/** "15 min before", "1 hour before" */
fun leadTimeLabel(context: Context, minutes: Int): String =
    if (minutes == 60) context.getString(R.string.recurringRides_hourBefore) else context.getString(R.string.recurringRides_minutesBefore, minutes)
