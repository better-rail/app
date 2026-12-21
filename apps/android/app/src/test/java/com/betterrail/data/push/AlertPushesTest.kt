package com.betterrail.data.push

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

// The data the server's alerts carry (apps/api/src/station-alerts/notify.ts)
class AlertPushesTest {
    @Test
    fun aStationAlertOpensItsStation() {
        assertEquals(AlertTarget.Station("3700"), AlertTarget.parse(mapOf("type" to "station-alert", "stationId" to "3700")))
        assertNull(AlertTarget.parse(mapOf("type" to "station-alert")))
    }

    @Test
    fun otherPushesOpenNothing() {
        // Delay Notifications aren't in the native apps (as on iOS): a push of one left on the server is ignored
        val delayGuard = mapOf("type" to "delay-guard", "trainNumber" to "230", "originStationId" to "3500", "destinationStationId" to "5900")
        assertNull(AlertTarget.parse(delayGuard))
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
