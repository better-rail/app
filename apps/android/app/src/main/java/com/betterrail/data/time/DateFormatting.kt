package com.betterrail.data.time

import com.betterrail.data.stations.AppLanguage
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit
import java.util.Locale

/** Timetable times are Israel wall-clock times; every comparison happens on Israel's clock. */
object IsraelTime {
    val zone: ZoneId = ZoneId.of("Asia/Jerusalem")

    fun now(): LocalDateTime = LocalDateTime.now(zone)

    /** Elapsed time between two Israel wall-clock times, so a DST change doesn't add or lose an hour. */
    fun between(from: LocalDateTime, to: LocalDateTime): java.time.Duration =
        java.time.Duration.between(from.atZone(zone), to.atZone(zone))

    /** The `[date, hour]` pair the timetable API takes. */
    fun formatForApi(time: LocalDateTime): Pair<String, String> =
        time.format(DateTimeFormatter.ofPattern("yyyy-MM-dd")) to time.format(DateTimeFormatter.ofPattern("HH:mm"))

    /** Epoch millis of an Israel wall-clock time read in the device zone — the convention the RN stores used. */
    fun legacyMillis(time: LocalDateTime): Long = time.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()

    fun fromLegacyMillis(millis: Long): LocalDateTime =
        LocalDateTime.ofInstant(java.time.Instant.ofEpochMilli(millis), ZoneId.systemDefault())
}

fun AppLanguage.locale(): Locale = when (this) {
    AppLanguage.Hebrew -> Locale.forLanguageTag("he")
    AppLanguage.English -> Locale.US
    AppLanguage.Arabic -> Locale.forLanguageTag("ar")
    AppLanguage.Russian -> Locale.forLanguageTag("ru")
}

/** Ports of the date-fns formatting the RN screens use, with the same per-locale wording. */
object DateFormatting {

    private val clock12 = DateTimeFormatter.ofPattern("h:mm a", Locale.US)
    private val clock24 = DateTimeFormatter.ofPattern("HH:mm", Locale.US)

    fun time(time: LocalDateTime, use12Hour: Boolean = false): String =
        time.format(if (use12Hour) clock12 else clock24)

    /** A bare "HH:mm" string from the API's full-route stations, or a full ISO date-time. */
    fun clockTime(text: String, use12Hour: Boolean = false): String {
        val clock = Regex("^(\\d{1,2}):(\\d{2})$").find(text)
        val time = if (clock != null) {
            LocalDateTime.of(2000, 1, 1, clock.groupValues[1].toInt(), clock.groupValues[2].toInt())
        } else {
            runCatching { LocalDateTime.parse(text) }.getOrNull() ?: return text
        }
        return time(time, use12Hour)
    }

    /** `calculateDelayedTime`: the stop time pushed by the delay, or null without a delay. */
    fun delayedClockTime(text: String, delayMinutes: Int, use12Hour: Boolean = false): String? {
        if (delayMinutes <= 0) return null
        val clock = Regex("^(\\d{1,2}):(\\d{2})$").find(text)
        val base = if (clock != null) {
            LocalDateTime.of(2000, 1, 1, clock.groupValues[1].toInt(), clock.groupValues[2].toInt())
        } else {
            runCatching { LocalDateTime.parse(text) }.getOrNull() ?: return null
        }
        return time(base.plusMinutes(delayMinutes.toLong()), use12Hour)
    }

    fun delayedTime(time: LocalDateTime, delayMinutes: Int, use12Hour: Boolean = false): String? =
        if (delayMinutes <= 0) null else time(time.plusMinutes(delayMinutes.toLong()), use12Hour)

    /** date-fns `formatDuration` of hours and minutes, joined with the locale's delimiter. */
    fun duration(totalMinutes: Long, language: AppLanguage): String {
        val days = totalMinutes / (24 * 60)
        val hours = (totalMinutes % (24 * 60)) / 60
        val minutes = totalMinutes % 60
        val parts = buildList {
            if (days > 0) add(unit(days, Unit.Day, language))
            if (hours > 0) add(unit(hours, Unit.Hour, language))
            if (minutes > 0) add(unit(minutes, Unit.Minute, language))
        }
        val delimiter = when (language) {
            AppLanguage.Hebrew -> " ו- "
            AppLanguage.Arabic -> " و- "
            else -> " "
        }
        return parts.joinToString(delimiter)
    }

    /** date-fns `formatDuration` with the default space delimiter (exchange waiting time). */
    fun plainDuration(totalMinutes: Long, language: AppLanguage): String {
        val hours = totalMinutes / 60
        val minutes = totalMinutes % 60
        return buildList {
            if (hours > 0) add(unit(hours, Unit.Hour, language))
            if (minutes > 0) add(unit(minutes, Unit.Minute, language))
        }.joinToString(" ")
    }

    private enum class Unit { Day, Hour, Minute }

    private fun unit(count: Long, unit: Unit, language: AppLanguage): String = when (language) {
        AppLanguage.English -> {
            val word = when (unit) { Unit.Day -> "day"; Unit.Hour -> "hour"; Unit.Minute -> "minute" }
            if (count == 1L) "1 $word" else "$count ${word}s"
        }
        AppLanguage.Hebrew -> when (unit) {
            Unit.Day -> when (count) { 1L -> "יום"; 2L -> "יומיים"; else -> "$count ימים" }
            Unit.Hour -> when (count) { 1L -> "שעה"; 2L -> "שעתיים"; else -> "$count שעות" }
            Unit.Minute -> when (count) { 1L -> "דקה"; 2L -> "שתי דקות"; else -> "$count דקות" }
        }
        AppLanguage.Arabic -> {
            val forms = when (unit) {
                Unit.Day -> listOf("يوم واحد", "يومين", "%d أيام", "%d يوم")
                Unit.Hour -> listOf("ساعة واحدة", "ساعتين", "%d ساعات", "%d ساعة")
                Unit.Minute -> listOf("دقيقة واحدة", "دقيقتين", "%d دقائق", "%d دقيقة")
            }
            when {
                count == 1L -> forms[0]
                count == 2L -> forms[1]
                // Western digits, as the times beside them (the device locale may write Arabic-Indic ones)
                count in 3..10 -> forms[2].format(java.util.Locale.US, count)
                else -> forms[3].format(java.util.Locale.US, count)
            }
        }
        AppLanguage.Russian -> {
            val forms = when (unit) {
                Unit.Day -> listOf("день", "дня", "дней")
                Unit.Hour -> listOf("час", "часа", "часов")
                Unit.Minute -> listOf("минута", "минуты", "минут")
            }
            val rem10 = count % 10
            val rem100 = count % 100
            val form = when {
                rem10 == 1L && rem100 != 11L -> forms[0]
                rem10 in 2..4 && (rem100 < 10 || rem100 > 20) -> forms[1]
                else -> forms[2]
            }
            "$count $form"
        }
    }

    /** "E, PP": the abbreviated weekday and medium date, as the route list's day headers. */
    fun dayHeader(date: LocalDate, language: AppLanguage): String {
        val locale = language.locale()
        val weekday = date.format(DateTimeFormatter.ofPattern("EEE", locale))
        val medium = date.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale))
        return "$weekday, $medium"
    }

    /** "eeee, dd/MM/yyyy" as the route list warning shows dates. */
    fun weekdayDate(date: LocalDate, language: AppLanguage): String =
        date.format(DateTimeFormatter.ofPattern("EEEE, dd/MM/yyyy", language.locale()))

    /** date-fns `formatRelative(date, now)` in the app's locales: "today at 14:30", "Thursday at 09:00", or a date. */
    fun relative(date: LocalDateTime, now: LocalDateTime, language: AppLanguage, use12Hour: Boolean = false): String {
        val days = ChronoUnit.DAYS.between(now.toLocalDate(), date.toLocalDate())
        val p = time(date, use12Hour && language == AppLanguage.English)
        val weekday = date.format(DateTimeFormatter.ofPattern("EEEE", language.locale()))
        val token = when {
            days < -6 -> "other"
            days < -1 -> "lastWeek"
            days < 0 -> "yesterday"
            days < 1 -> "today"
            days < 2 -> "tomorrow"
            days < 7 -> "nextWeek"
            else -> "other"
        }
        val shortDate = when (language) {
            AppLanguage.Hebrew -> date.format(DateTimeFormatter.ofPattern("d.M.yyyy"))
            AppLanguage.Russian -> date.format(DateTimeFormatter.ofPattern("dd.MM.yyyy"))
            else -> date.format(DateTimeFormatter.ofPattern("MM/dd/yyyy"))
        }
        return when (language) {
            AppLanguage.English -> when (token) {
                "lastWeek" -> "last $weekday at $p"
                "yesterday" -> "yesterday at $p"
                "today" -> "today at $p"
                "tomorrow" -> "tomorrow at $p"
                "nextWeek" -> "$weekday at $p"
                else -> shortDate
            }
            AppLanguage.Hebrew -> when (token) {
                "lastWeek" -> "$weekday שעבר בשעה $p"
                "yesterday" -> "אתמול בשעה $p"
                "today" -> "היום בשעה $p"
                "tomorrow" -> "מחר בשעה $p"
                "nextWeek" -> "$weekday בשעה $p"
                else -> shortDate
            }
            AppLanguage.Arabic -> when (token) {
                "lastWeek" -> "أخر $weekday عند $p"
                "yesterday" -> "أمس عند $p"
                "today" -> "اليوم عند $p"
                "tomorrow" -> "غداً عند $p"
                "nextWeek" -> "$weekday عند $p"
                else -> shortDate
            }
            AppLanguage.Russian -> {
                val accusative = listOf("воскресенье", "понедельник", "вторник", "среду", "четверг", "пятницу", "субботу")
                val day = date.dayOfWeek.value % 7
                when (token) {
                    "lastWeek", "nextWeek" -> {
                        // date-fns' Russian locale starts weeks on Monday
                        val weekStart = java.time.temporal.TemporalAdjusters.previousOrSame(java.time.DayOfWeek.MONDAY)
                        val sameWeek = now.toLocalDate().with(weekStart) == date.toLocalDate().with(weekStart)
                        val prefix = when {
                            sameWeek -> if (day == 2) "во" else "в"
                            token == "lastWeek" -> when (day) { 0 -> "в прошлое"; 1, 2, 4 -> "в прошлый"; else -> "в прошлую" }
                            else -> when (day) { 0 -> "в следующее"; 1, 2, 4 -> "в следующий"; else -> "в следующую" }
                        }
                        "$prefix ${accusative[day]} в $p"
                    }
                    "yesterday" -> "вчера в $p"
                    "today" -> "сегодня в $p"
                    "tomorrow" -> "завтра в $p"
                    else -> shortDate
                }
            }
        }
    }
}
