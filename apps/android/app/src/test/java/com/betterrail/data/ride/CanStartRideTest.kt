package com.betterrail.data.ride

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CanStartRideTest {
    @Test
    fun aManualStartNeedsNotificationsAndExactAlarms() {
        assertTrue(canStartRide(NotificationPermissionState(granted = true, canScheduleExactAlarms = true)))
        // The live ride's channel off (granted is false), exact alarms off, or nothing checked yet: no start
        assertFalse(canStartRide(NotificationPermissionState(granted = false, canScheduleExactAlarms = true)))
        assertFalse(canStartRide(NotificationPermissionState(granted = true, canScheduleExactAlarms = false)))
        assertFalse(canStartRide(null))
    }

    @Test
    fun liveUpdatesRowIsHiddenOnlyWhenItCannotBeTurnedOn() {
        assertEquals(true, liveUpdatesState(allowed = true, hasSettingsPage = false))
        assertEquals(false, liveUpdatesState(allowed = false, hasSettingsPage = true))
        assertNull(liveUpdatesState(allowed = false, hasSettingsPage = false))
    }
}
