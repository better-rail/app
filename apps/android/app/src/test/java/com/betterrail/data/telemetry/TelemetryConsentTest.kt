package com.betterrail.data.telemetry

import com.betterrail.data.prefs.AppFlags
import com.betterrail.data.prefs.UserData
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TelemetryConsentTest {
    // The first launch couldn't read the RN data: the stores hold defaults, which must not read as consent
    @Test
    fun pendingImportLeavesTheChoiceUnknown() {
        assertNull(TelemetryConsent.decide(recorded = null, user = UserData(), flags = AppFlags(), imported = false))
        assertEquals(true, TelemetryConsent.decide(recorded = null, user = UserData(), flags = AppFlags(telemetryDisabled = true), imported = true))
        assertEquals(false, TelemetryConsent.decide(recorded = null, user = UserData(), flags = AppFlags(), imported = true))
    }

    // An opt-out recorded before the process died ahead of the store writes stays an opt-out
    @Test
    fun theRecordWinsOverStoresThatLagBehindIt() {
        assertEquals(true, TelemetryConsent.decide(recorded = true, user = UserData(disableTelemetry = false), flags = AppFlags(), imported = true))
        assertEquals(true, TelemetryConsent.decide(recorded = true, user = null, flags = null, imported = false))
    }
}
