package com.betterrail.data.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

// The data the server's alerts carry (apps/api/src/station-alerts/notify.ts, delay-guards/watcher.ts)
class AlertPushesTest {
    @Test
    fun aStationAlertOpensItsStation() {
        assertEquals(AlertTarget.Station("3700"), AlertTarget.parse(mapOf("type" to "station-alert", "stationId" to "3700")))
        assertNull(AlertTarget.parse(mapOf("type" to "station-alert")))
    }

    @Test
    fun aDelayNotificationOpensItsTrainsRoute() {
        val data = mapOf("type" to "delay-guard", "trainNumber" to "230", "originStationId" to "3500", "destinationStationId" to "5900")
        assertEquals(AlertTarget.DelayGuard("230", "3500", "5900"), AlertTarget.parse(data))
        assertNull(AlertTarget.parse(data - "originStationId"))
        assertNull(AlertTarget.parse(mapOf("type" to "live-ride")))
    }

    @Test
    fun theWordsComeFromTheNotifeeField() {
        assertEquals(AlertWords("Savidor", "Delays"), AlertWords.parse("""{"title":"Savidor","body":"Delays"}"""))
        assertEquals(AlertWords("Savidor", ""), AlertWords.parse("""{"title":"Savidor"}"""))
        assertNull(AlertWords.parse("""{"body":"Delays"}"""))
        assertNull(AlertWords.parse("not json"))
        assertNull(AlertWords.parse(null))
    }
}
