package com.betterrail.data.telemetry

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

class FeatureFlagsTest {
    @Test
    fun `vouchers stay on until flags load, then a missing flag turns them off as in posthog-react-native`() {
        assertTrue(FeatureFlags.vouchersEnabled(FlagSnapshot()))
        assertFalse(FeatureFlags.vouchersEnabled(FlagSnapshot(loaded = true, values = mapOf("force-app-update" to true))))
        assertFalse(FeatureFlags.vouchersEnabled(FlagSnapshot(loaded = true, values = mapOf("jerusalem-vouchers" to false))))
        assertTrue(FeatureFlags.vouchersEnabled(FlagSnapshot(loaded = true, values = mapOf("jerusalem-vouchers" to true))))
        assertTrue(FeatureFlags.vouchersEnabled(FlagSnapshot(loaded = true, values = mapOf("jerusalem-vouchers" to "test"))))
    }

    @Test
    fun `an update is required only below the payload's version`() {
        fun flags(payload: Any?) = FlagSnapshot(true, mapOf("force-app-update" to true), payload?.let { mapOf("force-app-update" to it) }.orEmpty())
        assertTrue(FeatureFlags.isUpdateRequired(flags("\"4.1.0\""), "4.0.0-compose"))
        assertTrue(FeatureFlags.isUpdateRequired(flags("4.0.1"), "4.0.0"))
        assertFalse(FeatureFlags.isUpdateRequired(flags("4.0.0"), "4.0.0-compose"))
        assertFalse(FeatureFlags.isUpdateRequired(flags("3.9"), "4.0.0"))
        assertFalse(FeatureFlags.isUpdateRequired(flags(null), "1.0.0"))
        assertFalse(FeatureFlags.isUpdateRequired(flags(""), "1.0.0"))
    }

    @Test
    fun `a failed flag load keeps the flags known before, an answered one replaces them`() {
        val known = FlagSnapshot(loaded = true, values = mapOf("jerusalem-vouchers" to true))
        val empty = FlagSnapshot(loaded = true)
        assertTrue(FeatureFlags.afterLoad(known, empty, errorsLoading = true) === known)
        // Offline on the first launch: still nothing known, so vouchers stay on
        assertTrue(FeatureFlags.vouchersEnabled(FeatureFlags.afterLoad(FlagSnapshot(), empty, errorsLoading = true)))
        val answered = FlagSnapshot(loaded = true, values = mapOf("force-app-update" to true))
        assertFalse(FeatureFlags.vouchersEnabled(FeatureFlags.afterLoad(known, answered, errorsLoading = false)))
        assertEquals(known, FeatureFlags.decode(FeatureFlags.encode(known)))
    }

    @Test
    fun `the user store's choice wins, the legacy key decides only when it's unset`() {
        fun disabled(user: Boolean?, legacy: Boolean?) =
            TelemetryConsent.disabled(com.betterrail.data.prefs.UserData(user), com.betterrail.data.prefs.AppFlags(telemetryDisabled = legacy))
        assertTrue(disabled(null, true))
        assertFalse(disabled(false, true))
        assertTrue(disabled(true, null))
        assertFalse(disabled(null, null))
    }

    @Test
    fun `the RN app's PostHog id carries over, preferring the distinct id`() {
        val anon = UUID.randomUUID()
        val distinct = UUID.randomUUID()
        fun state(content: String) = Json.parseToJsonElement("""{"version":"v1","content":$content}""") as JsonObject
        assertEquals(anon, Telemetry.legacyDistinctId(state("""{"anonymous_id":"$anon"}""")))
        assertEquals(distinct, Telemetry.legacyDistinctId(state("""{"anonymous_id":"$anon","distinct_id":"$distinct"}""")))
        assertNull(Telemetry.legacyDistinctId(state("""{"anonymous_id":"not-a-uuid"}""")))
        assertNull(Telemetry.legacyDistinctId(null))
    }
}
