package com.betterrail.data.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertPushesTest {
    @Test
    fun aNoticeAboutTomorrowsWorksStandsBesideTheStationsLiveAlert() {
        val live = AlertNotifications.stationTag("3700", mapOf("type" to "station-alert", "stationId" to "3700"))
        val upcoming = AlertNotifications.stationTag("3700", mapOf("type" to "station-alert", "stationId" to "3700", "stage" to "upcoming"))
        assertEquals("station-alert-3700", live)
        assertEquals("station-alert-3700-upcoming", upcoming)
        // "Delete all data" takes both down by the prefix
        assertTrue(upcoming.startsWith(AlertNotifications.STATION_TAG_PREFIX))
    }
}
