package com.betterrail.data.time

import com.betterrail.data.stations.AppLanguage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDateTime

// Vectors from apps/mobile/src/utils/helpers/date-helpers.test.ts plus the date-fns locale strings the screens show
class DateFormattingTest {
    private val afternoon = LocalDateTime.of(2026, 1, 1, 15, 5)

    @Test
    fun formatsEitherClockStyle() {
        assertEquals("15:05", DateFormatting.time(afternoon))
        assertEquals("3:05 PM", DateFormatting.time(afternoon, use12Hour = true))
        assertEquals("12:30 AM", DateFormatting.time(LocalDateTime.of(2026, 1, 1, 0, 30), use12Hour = true))
        assertEquals("15:15", DateFormatting.delayedTime(afternoon, 10))
        assertEquals("15:05", DateFormatting.clockTime("15:05"))
        assertEquals("3:05 PM", DateFormatting.clockTime("15:05", use12Hour = true))
        assertEquals("15:05", DateFormatting.clockTime("2026-01-01T15:05:00"))
        assertNull(DateFormatting.delayedTime(afternoon, 0))
        assertEquals("09:05", DateFormatting.delayedClockTime("08:58", 7))
    }

    @Test
    fun formatsDurationsLikeDateFns() {
        assertEquals("20 דקות", DateFormatting.duration(20, AppLanguage.Hebrew))
        assertEquals("שעה ו- 5 דקות", DateFormatting.duration(65, AppLanguage.Hebrew))
        assertEquals("שעתיים ו- שתי דקות", DateFormatting.duration(122, AppLanguage.Hebrew))
        assertEquals("1 hour 1 minute", DateFormatting.duration(61, AppLanguage.English))
        assertEquals("21 минута", DateFormatting.duration(21, AppLanguage.Russian))
        assertEquals("1 час 12 минут", DateFormatting.duration(72, AppLanguage.Russian))
        assertEquals("ساعة واحدة و- 3 دقائق", DateFormatting.duration(63, AppLanguage.Arabic))
    }

    @Test
    fun formatsRelativeDates() {
        val now = LocalDateTime.of(2026, 12, 3, 9, 0)
        assertEquals("today at 14:30", DateFormatting.relative(now.withHour(14).withMinute(30), now, AppLanguage.English))
        assertEquals("מחר בשעה 08:00", DateFormatting.relative(now.plusDays(1).withHour(8), now, AppLanguage.Hebrew))
        assertEquals("12/10/2026", DateFormatting.relative(now.plusDays(7), now, AppLanguage.English))
        // date-fns ru weeks start on Monday: from Thursday, Sunday is this week and Monday is next
        assertEquals("в воскресенье в 09:00", DateFormatting.relative(now.plusDays(3), now, AppLanguage.Russian))
        assertEquals("в следующий понедельник в 09:00", DateFormatting.relative(now.plusDays(4), now, AppLanguage.Russian))
    }
}
