package com.betterrail.widget

import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.mutablePreferencesOf
import androidx.datastore.preferences.core.stringPreferencesKey
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime

class WidgetConfigTest {
    private val zone = ZoneId.of("Asia/Jerusalem")

    /** Exactly what the RN widget's ModernWidgetPreferencesRepository wrote for widget 42. */
    private fun legacyPreferences() = mutablePreferencesOf(
        stringPreferencesKey("origin_id_42") to "3700",
        stringPreferencesKey("destination_id_42") to "680",
        stringPreferencesKey("origin_name_42") to "",
        stringPreferencesKey("destination_name_42") to "",
        stringPreferencesKey("label_42") to "",
        booleanPreferencesKey("allow_route_reversal_42") to true,
        booleanPreferencesKey("auto_reverse_route_42") to true,
        longPreferencesKey("manual_override_until_42") to 1_800_000_000_000L,
        intPreferencesKey("max_changes_42") to 0,
        // Another widget's keys don't leak in
        stringPreferencesKey("origin_id_7") to "4600",
        stringPreferencesKey("destination_id_7") to "5000",
    )

    @Test
    fun `reads the RN widget's per-widget keys`() {
        assertEquals(
            WidgetConfig(
                originId = "3700",
                destinationId = "680",
                allowRouteReversal = true,
                autoReverseRoute = true,
                manualOverrideUntil = 1_800_000_000_000L,
                maxChanges = 0,
            ),
            legacyPreferences().widgetConfig(42),
        )
    }

    @Test
    fun `missing options read as RN's defaults`() {
        val config = legacyPreferences().widgetConfig(7)!!
        assertEquals(false, config.allowRouteReversal)
        assertEquals(false, config.autoReverseRoute)
        assertEquals(0L, config.manualOverrideUntil)
        assertNull(config.maxChanges)
    }

    @Test
    fun `a widget without both stations is unconfigured`() {
        val prefs = mutablePreferencesOf(stringPreferencesKey("origin_id_5") to "3700", stringPreferencesKey("destination_id_5") to "")
        assertNull(prefs.widgetConfig(5))
        assertNull(prefs.widgetConfig(6))
    }

    @Test
    fun `a value of the wrong type reads as missing instead of failing`() {
        val prefs = legacyPreferences().apply { set(stringPreferencesKey("max_changes_42"), "1") }
        assertNull(prefs.widgetConfig(42)?.maxChanges)
    }

    @Test
    fun `writes back under the same keys, and no limit removes the key`() {
        val prefs = mutablePreferencesOf()
        prefs.putWidgetConfig(9, WidgetConfig("1", "2", maxChanges = 1))
        assertEquals(1, prefs[intPreferencesKey("max_changes_9")])
        assertEquals("1", prefs[stringPreferencesKey("origin_id_9")])
        prefs.putWidgetConfig(9, WidgetConfig("1", "2", maxChanges = null))
        assertNull(prefs[intPreferencesKey("max_changes_9")])
        prefs.removeWidgetConfig(9)
        assertEquals(0, prefs.asMap().size)
    }

    @Test
    fun `auto-reverse flips the route from 13 until 01`() {
        val config = WidgetConfig("A", "B", autoReverseRoute = true)
        fun at(hour: Int) = WidgetDirection.effectiveRoute(config, ZonedDateTime.of(2026, 12, 3, hour, 30, 0, 0, zone))
        assertEquals("A" to "B", at(8))
        assertEquals("B" to "A", at(13))
        assertEquals("B" to "A", at(0))
        assertEquals("A" to "B", at(1))
        assertEquals("A" to "B", WidgetDirection.effectiveRoute(config.copy(autoReverseRoute = false), ZonedDateTime.of(2026, 12, 3, 18, 0, 0, 0, zone)))
    }

    @Test
    fun `a tap with auto-reverse overrides until the window ends, and a second tap clears it`() {
        val morning = ZonedDateTime.of(2026, 12, 3, 9, 0, 0, 0, zone)
        val config = WidgetConfig("A", "B", autoReverseRoute = true)
        val overridden = WidgetDirection.reversed(config, morning)
        assertEquals(ZonedDateTime.of(2026, 12, 3, 13, 0, 0, 0, zone).toInstant().toEpochMilli(), overridden.manualOverrideUntil)
        assertEquals("B" to "A", WidgetDirection.effectiveRoute(overridden, morning))
        assertEquals(0L, WidgetDirection.reversed(overridden, morning).manualOverrideUntil)

        val evening = ZonedDateTime.of(2026, 12, 3, 20, 0, 0, 0, zone)
        assertEquals(ZonedDateTime.of(2026, 12, 4, 1, 0, 0, 0, zone).toInstant().toEpochMilli(), WidgetDirection.nextWindowStart(evening))
    }

    @Test
    fun `a tap without auto-reverse swaps the stored route`() {
        val config = WidgetConfig("A", "B", originName = "a", destinationName = "b")
        assertEquals(WidgetConfig("B", "A", originName = "b", destinationName = "a"), WidgetDirection.reversed(config, ZonedDateTime.now(zone)))
    }
}
