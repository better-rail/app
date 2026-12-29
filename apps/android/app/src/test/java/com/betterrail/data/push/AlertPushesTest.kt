package com.betterrail.data.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertPushesTest {
    @Test
    fun aNoticeAboutTomorrowsWorksOrATrainStandsBesideTheStationsLiveAlert() {
        val live = AlertNotifications.stationTag("3700", mapOf("type" to "station-alert", "stationId" to "3700"))
        val upcoming = AlertNotifications.stationTag("3700", mapOf("type" to "station-alert", "stationId" to "3700", "stage" to "upcoming"))
        assertEquals("station-alert-3700", live)
        assertEquals("station-alert-3700-upcoming", upcoming)
        val train = AlertNotifications.stationTag("3700", mapOf("type" to "station-alert", "stationId" to "3700", "stage" to "train-616"))
        assertEquals("station-alert-3700-train-616", train)
        // "Delete all data" takes them down by the prefix
        assertTrue(upcoming.startsWith(AlertNotifications.STATION_TAG_PREFIX))
    }
}
