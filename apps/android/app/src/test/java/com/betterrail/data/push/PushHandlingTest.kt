package com.betterrail.data.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PushHandlingTest {
    // recurring-ride-notifications.test.ts, Android's data message
    @Test
    fun findsTheReminderInARecurringRidePush() {
        val data = mapOf("type" to "recurring-ride", "recurringRideId" to "r1", "originId" to "3700", "destinationId" to "3500", "departureAt" to "1700000000000", "title" to "Your 07:45 train")
        assertEquals(RecurringRideReminder("r1", 3700, 3500, 1_700_000_000_000), RecurringRideReminder.parse(data))
        assertNull(RecurringRideReminder.parse(mapOf("type" to "live-ride")))
        assertNull(RecurringRideReminder.parse(data - "originId"))
    }

    @Test
    fun aMessageDeliveredTwiceIsHandledOnce() {
        var now = 0L
        val dedupe = PushDeduplicator { now }
        val push = mapOf("type" to "live-ride", "messageId" to "m1")
        assertFalse(dedupe.isDuplicate(push))
        assertTrue(dedupe.isDuplicate(push))
        // Without an id, the same payload counts as the same message
        assertFalse(dedupe.isDuplicate(mapOf("type" to "live-ride", "status" to "inTransit")))
        assertTrue(dedupe.isDuplicate(mapOf("status" to "inTransit", "type" to "live-ride")))
        now = 6_000
        assertFalse(dedupe.isDuplicate(push))
    }
}
