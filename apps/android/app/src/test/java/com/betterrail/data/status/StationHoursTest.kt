package com.betterrail.data.status

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDateTime

// Ported from RN screens/service-status/station-hours.test.ts
class StationHoursTest {
    private fun hours(
        days: List<Int>,
        opens: String?,
        closes: String?,
        kind: StationHoursKind = StationHoursKind.Entrance,
        allDay: Boolean = false,
        closed: Boolean = false,
    ) = StationHours(kind, days, opens, closes, allDay, closed, null)

    private fun entrance(rows: List<StationHours>, id: Long = 1) = StationEntrance(id, "Entrance $id", null, null, rows, emptyList(), null)

    /** Tel Aviv HaShalom's northern entrance: weekdays to past midnight, Friday afternoon, Saturday night. */
    private val hashalom = entrance(
        listOf(
            hours(listOf(1, 2, 3, 4, 5), "04:45", "00:15"),
            hours(listOf(6), "04:30", "16:00"),
            hours(listOf(7), "20:15", "01:30"),
            // The ticket office doesn't count towards the station being open
            hours(listOf(1, 2, 3, 4, 5), "06:00", "22:00", kind = StationHoursKind.TicketOffice),
        ),
    )

    private fun at(day: Int, clock: String): WallClock {
        val (h, m) = clock.split(":").map(String::toInt)
        return WallClock(day, h * 60 + m)
    }

    private fun badgeAt(entrance: StationEntrance, clock: WallClock) = openBadgeOf(stationOpenState(listOf(entrance), clock), clock)

    @Test
    fun openDuringTheDayUntilTheEntranceCloses() {
        assertEquals(OpenState.Open("00:15"), stationOpenState(listOf(hashalom), at(2, "12:00")))
        assertEquals(OpenState.Open("16:00"), stationOpenState(listOf(hashalom), at(6, "10:00")))
    }

    @Test
    fun aSpanPastMidnightIsStillOpenInTheSmallHoursOfTheNextDay() {
        assertEquals(OpenState.Open("00:15"), stationOpenState(listOf(hashalom), at(3, "00:10")))
        // Saturday night's trains, early Sunday
        assertEquals(OpenState.Open("01:30"), stationOpenState(listOf(hashalom), at(1, "01:00")))
        assertEquals(OpenState.Closed(Opening(3, "04:45")), stationOpenState(listOf(hashalom), at(3, "00:20")))
    }

    @Test
    fun closedOnShabbatUntilSaturdayNight() {
        assertEquals(OpenState.Closed(Opening(7, "20:15")), stationOpenState(listOf(hashalom), at(7, "12:00")))
        assertEquals(OpenState.Closed(Opening(7, "20:15")), stationOpenState(listOf(hashalom), at(6, "18:00")))
    }

    @Test
    fun aroundTheClockClosedAllDayAndTheLatestOfSeveralEntrances() {
        val allDay = entrance(listOf(hours(listOf(1, 2, 3, 4, 5), null, null, allDay = true), hours(listOf(6, 7), null, null, closed = true)), 2)
        assertEquals(OpenState.Open(null), stationOpenState(listOf(allDay), at(1, "03:00")))
        assertEquals(OpenState.Closed(Opening(1, "00:00")), stationOpenState(listOf(allDay), at(6, "03:00")))

        val early = entrance(listOf(hours(listOf(1, 2, 3, 4, 5), "05:00", "20:00")), 3)
        val late = entrance(listOf(hours(listOf(1, 2, 3, 4, 5), "07:00", "23:00")), 4)
        assertEquals(OpenState.Open("20:00"), stationOpenState(listOf(early, late), at(1, "06:00")))
        assertEquals(OpenState.Open("23:00"), stationOpenState(listOf(early, late), at(1, "12:00")))
        assertEquals(OpenState.Open("23:00"), stationOpenState(listOf(early, late), at(1, "22:00")))
        assertEquals(OpenState.Closed(Opening(2, "05:00")), stationOpenState(listOf(early, late), at(1, "23:30")))
    }

    @Test
    fun noEntranceHoursAtAllIsUnknown() {
        assertEquals(OpenState.Unknown, stationOpenState(emptyList(), at(1, "12:00")))
        assertEquals(OpenState.Unknown, stationOpenState(listOf(entrance(listOf(hours(listOf(1), "06:00", "22:00", kind = StationHoursKind.TicketOffice)))), at(1, "12:00")))
    }

    @Test
    fun aWallClockFromIsraelsLocalTime() {
        // Sunday 13 Sep 2026
        assertEquals(WallClock(1, 545), wallClockOf(LocalDateTime.of(2026, 9, 13, 9, 5)))
        assertEquals(WallClock(7, 0), wallClockOf(LocalDateTime.of(2026, 9, 19, 0, 0)))
    }

    private val names = listOf("", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat")
    private val dayName = { day: Int -> names[day] }

    @Test
    fun daysFoldIntoRanges() {
        assertEquals("Sun–Thu", dayRangeLabel(listOf(1, 2, 3, 4, 5), dayName))
        assertEquals("Fri", dayRangeLabel(listOf(6), dayName))
        assertEquals("Fri–Sat", dayRangeLabel(listOf(6, 7), dayName))
        assertEquals("Sun, Tue–Thu, Sat", dayRangeLabel(listOf(1, 3, 4, 5, 7), dayName))
        assertEquals("", dayRangeLabel(emptyList(), dayName))
    }

    @Test
    fun theRowsOfOneKindComeInTheOrderOfTheWeek() {
        val rows = hoursOfKind(
            entrance(listOf(hours(listOf(7), "20:15", "01:30"), hours(listOf(1, 2, 3, 4, 5), "04:45", "00:15"), hours(listOf(6), "04:30", "16:00"))),
            StationHoursKind.Entrance,
        )
        assertEquals(listOf(1, 6, 7), rows.map { it.days[0] })
        assertEquals(1, hoursOfKind(hashalom, StationHoursKind.TicketOffice).size)
        assertEquals(0, hoursOfKind(hashalom, StationHoursKind.CustomerService).size)
    }

    @Test
    fun theOpenBadge() {
        // Open well before closing
        assertEquals(OpenBadge.Open, badgeAt(hashalom, WallClock(2, 12 * 60)))
        // Closing soon within half an hour of closing, across midnight too
        assertEquals(OpenBadge.ClosingSoon, badgeAt(hashalom, WallClock(6, 15 * 60 + 31)))
        assertEquals(OpenBadge.ClosingSoon, badgeAt(hashalom, WallClock(6, 15 * 60 + 30)))
        assertEquals(OpenBadge.Open, badgeAt(hashalom, WallClock(6, 15 * 60 + 29)))
        assertEquals(OpenBadge.ClosingSoon, badgeAt(hashalom, WallClock(2, 23 * 60 + 50)))
        assertEquals(OpenBadge.ClosingSoon, badgeAt(hashalom, WallClock(3, 5)))
        // Closed outside the hours
        assertEquals(OpenBadge.Closed, badgeAt(hashalom, WallClock(7, 12 * 60)))
        assertEquals(OpenBadge.Closed, badgeAt(hashalom, WallClock(6, 16 * 60)))
        // Around the clock never closes soon; no hours, no badge
        assertEquals(OpenBadge.Open, badgeAt(entrance(listOf(hours((1..7).toList(), null, null, allDay = true))), WallClock(1, 23 * 60 + 59)))
        assertNull(badgeAt(entrance(emptyList()), WallClock(1, 600)))
    }
}
