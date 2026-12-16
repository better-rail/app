package com.betterrail.data.recurring

import com.betterrail.data.prefs.RecurringRide
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime

// recurring-rides.test.ts and day-availability.test.ts
class RecurringRidesTest {
    private fun ride(id: String, via: Int? = null) =
        RecurringRide(id, 680, 9600, via, "07:39", listOf(0, 1, 2, 3, 4), null, 15, "auto", true, emptyList())

    private fun once(id: String, date: String) = ride(id).copy(days = emptyList(), date = date)

    private val trip = Trip(680, 9600, null, "07:39")

    @Test
    fun aRouteThroughAViaStationIsADifferentRide() {
        val rides = listOf(ride("direct"), ride("via", 3700))
        assertEquals("direct", findRecurringRide(rides, trip)?.id)
        assertEquals("via", findRecurringRide(rides, trip.copy(viaStationId = 3700))?.id)
        assertNull(findRecurringRide(rides, trip.copy(viaStationId = 4600)))
    }

    @Test
    fun theRouteMenuShowsTheOneTimeRideOnItsDate() {
        val rides = listOf(ride("weekly"), once("once", "2026-11-17"))
        assertEquals("once", findRecurringRide(rides, trip, "2026-11-17")?.id)
        assertEquals("weekly", findRecurringRide(rides, trip, "2026-11-18")?.id)
    }

    // A save that picks the wrong ride leaves two rides of a kind, and the train starts twice
    @Test
    fun aSaveReplacesTheRideOfTheKindAndDatePicked() {
        val rides = listOf(ride("weekly"), once("once", "2026-11-17"))
        assertEquals("once", rideToSaveOver(rides, trip, "2026-11-17")?.id)
        assertNull(rideToSaveOver(listOf(ride("weekly")), trip, "2026-11-17"))
        assertEquals("weekly", rideToSaveOver(rides, trip)?.id)
    }

    @Test
    fun aOneTimeRideIsPastOnceItsTrainLeft() {
        val oneTime = once("once", "2026-11-17")
        assertFalse(isPastOneTimeRide(oneTime, LocalDateTime.of(2026, 11, 17, 7, 38)))
        assertTrue(isPastOneTimeRide(oneTime, LocalDateTime.of(2026, 11, 17, 7, 39)))
        assertFalse(isPastOneTimeRide(ride("weekly"), LocalDateTime.of(2027, 1, 1, 0, 0)))
    }

    // The sheet lets a save through once a one-time ride's train left; the save must not then drop the new ride
    @Test
    fun aDepartedOneTimeRideMakesRoomForANewRide() {
        val at = LocalDateTime.of(2026, 11, 17, 9, 0)
        val rides = (1..8).map { ride("weekly$it") } + once("left", "2026-11-17") + once("later", "2026-11-18")
        val saved = ridesAfterSave(rides, ride("new"), at)
        assertEquals(MAX_RECURRING_RIDES, saved.size)
        assertTrue(saved.any { it.id == "new" })
        assertFalse(saved.any { it.id == "left" })
        // With room to spare, a departed ride stays for its in-flight pushes
        assertTrue(ridesAfterSave(rides.drop(1), ride("new"), at).any { it.id == "left" })
    }

    // Thursday 12 Nov 2026, 15:00
    private val now = LocalDateTime.of(2026, 11, 12, 15, 0)

    @Test
    fun landsEachWeekdayOnItsNextDateTodayIncluded() {
        val departures = weekdayDepartures(now, "10:39")
        assertEquals(listOf(0, 1, 2, 3, 4, 5, 6), departures.map { it.toLocalDate().weekdayIndex() })
        assertEquals(12, departures[4].dayOfMonth)
        assertEquals(13, departures[5].dayOfMonth)
        assertEquals(18, departures[3].dayOfMonth)
        assertEquals(10, departures[0].hour)
        assertEquals(39, departures[0].minute)
    }

    @Test
    fun aWeekAheadIsTheSameWeekdaySevenDaysLater() {
        assertEquals(weekdayDepartures(now, "07:00")[5].plusDays(7), weekdayDepartures(now, "07:00", 1)[5])
    }

    @Test
    fun matchesATrainWithinFiveMinutesEitherWay() {
        val departure = LocalDateTime.of(2026, 11, 15, 10, 39)
        assertTrue(hasTrainAround(listOf(departure.minusMinutes(5)), departure))
        assertTrue(hasTrainAround(listOf(departure.plusMinutes(4)), departure))
        assertFalse(hasTrainAround(listOf(departure.minusMinutes(6), departure.plusMinutes(20)), departure))
        assertFalse(hasTrainAround(emptyList(), departure))
    }

    // A reminder or auto-start queued before the rider paused, skipped or changed the ride
    @Test
    fun aPushIsOnlyForAnOccurrenceTheRideStillRunsOn() {
        val sunday = LocalDateTime.of(2026, 12, 6, 7, 39)
        assertTrue(isScheduledOccurrence(ride("weekly"), sunday))
        assertFalse(isScheduledOccurrence(ride("weekly").copy(enabled = false), sunday))
        assertFalse(isScheduledOccurrence(ride("weekly").copy(skipDates = listOf("2026-12-06")), sunday))
        assertFalse(isScheduledOccurrence(ride("weekly").copy(days = listOf(1, 2)), sunday))
        // A one-time ride whose train left a minute ago still runs on its own date
        assertTrue(isScheduledOccurrence(once("once", "2026-12-06"), sunday))
        assertFalse(isScheduledOccurrence(once("once", "2026-12-07"), sunday))
    }

    // A one-time ride stays saved a few hours past departure: an auto-start or reminder for it may still be on its way
    @Test
    fun aOneTimeRideIsOnlyDeletedWellAfterItsTrainLeft() {
        val ride = once("once", "2026-12-06")
        assertTrue(isPastOneTimeRide(ride, LocalDateTime.of(2026, 12, 6, 7, 40)))
        assertFalse(isExpiredOneTimeRide(ride, LocalDateTime.of(2026, 12, 6, 7, 40)))
        assertTrue(isExpiredOneTimeRide(ride, LocalDateTime.of(2026, 12, 6, 13, 40)))
    }
}
