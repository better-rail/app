package com.betterrail.data.migration

import com.betterrail.data.prefs.StationAlert
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator

// Synthetic fixtures shaped like the RN app's AsyncStorage `root` blob and loose keys
class LegacyParserTest {
    private val now = LocalDateTime.of(2026, 12, 3, 12, 0)
    private val nowMillis = 1_796_300_000_000L

    private fun parse(root: String?, plain: Map<String, String?> = emptyMap(), native: Map<String, String?> = emptyMap()) =
        LegacyParser.parse(root, plain, native, nowMillis, now)

    @Test
    fun readsEveryStore() {
        val root = """
        {
          "routePlan": {"origin": {"id": "3700", "name": "x"}, "destination": {"id": 4600}},
          "recentSearches": {"entries": [{"id": "3700", "updatedAt": 10}, {"id": "680", "updatedAt": 20.0}, {"updatedAt": 5}]},
          "favoriteRoutes": {"routes": [{"id": "37004600", "originId": "3700", "destinationId": "4600", "label": "Work"}, {"id": "x", "originId": "1"}]},
          "settings": {"showRouteCardHeader": true, "accentTheme": "haifa", "colorScheme": "dark", "maxChanges": 1, "someFutureKey": [1, 2]},
          "ride": {"id": "ride-1", "route": {"trains": []}, "rideCount": 3, "loading": true},
          "user": {"disableTelemetry": true},
          "trainRoutes": {}
        }
        """
        val s = parse(root)
        assertEquals("3700", s.routePlan?.origin?.id)
        assertEquals("4600", s.routePlan?.destination?.id)
        assertEquals(listOf("3700", "680"), s.recentSearches?.entries?.map { it.id })
        assertEquals(20L, s.recentSearches?.entries?.last()?.updatedAt)
        assertEquals(1, s.favorites?.routes?.size)
        assertEquals("Work", s.favorites?.routes?.single()?.label)
        assertEquals(true, s.settings?.showRouteCardHeader)
        assertEquals("haifa", s.settings?.accentTheme)
        assertEquals("dark", s.settings?.colorScheme)
        assertEquals(1, s.settings?.maxChanges)
        assertEquals(3, s.ride?.rideCount)
        assertEquals(true, s.user?.disableTelemetry)
        assertTrue(s.unreadable.isEmpty())
    }

    /** RN `normalizeStationAlerts` and `normalizeRegisteredToken` (iOS LegacyParserTests) */
    @Test
    fun importsTheStationAlertsAndTheTokenTheServerHoldsThemUnder() {
        val current = parse(
            """{"settings": {"stationAlertsToken": "device-token-1234567890", "stationsNotifications": ["4600"],
              "stationAlerts": [{"stationId": "3700", "lineIds": ["1"], "dayTypes": ["weekday"]},
                {"stationId": "3500", "lineIds": null, "dayTypes": null}, {"stationId": "3700"}]}}""",
        ).settings!!
        assertEquals(listOf(StationAlert("3700", listOf("1"), listOf("weekday")), StationAlert("3500")), current.stationAlerts)
        assertEquals("device-token-1234567890", current.stationAlertsToken)

        // An older build kept only whether it was registered: the token is unknown ("")
        val registered = parse("""{"settings": {"stationAlertsRegistered": true}}""").settings!!
        assertEquals("", registered.stationAlertsToken)
        assertTrue(registered.stationAlerts.isEmpty())
        assertNull(parse("""{"settings": {"stationAlertsRegistered": false}}""").settings!!.stationAlertsToken)

        // The old per-station list migrates to every line, always
        assertEquals(
            listOf(StationAlert("3700"), StationAlert("3500")),
            parse("""{"settings": {"stationsNotifications": ["3700", "3500", "3700"]}}""").settings!!.stationAlerts,
        )

        // Anything malformed is dropped, and an empty set means every one
        val messy = parse(
            """{"settings": {"stationAlerts": [{"stationId": "3700", "lineIds": [], "dayTypes": ["night", "sometime"]}, {"lineIds": null}, "junk"]}}""",
        ).settings!!
        assertEquals(listOf(StationAlert("3700", dayTypes = listOf("night"))), messy.stationAlerts)
    }

    @Test
    fun importsTheArrivalAlarmTheDeviceStillHas() {
        val ride = parse(
            """{"ride": {"rideCount": 1, "arrivalAlarmStops": [1], "arrivalAlarmRangStops": [0], "arrivalAlarmFullScreenPrompted": true,
              "arrivalAlarm": {"rideId": "r", "alarmId": "a", "leadMinutes": 5, "sound": "road",
                "stops": [{"train": 0, "fireDate": 1764770000000}, {"train": 1, "fireDate": 1.7647712E12}, {"fireDate": 1}]}}}""",
        ).ride!!
        val alarm = ride.arrivalAlarm!!
        assertEquals(listOf(0, 1), alarm.stops.map { it.train })
        assertEquals(1764771200000L, alarm.stops[1].fireDate)
        assertEquals("road", alarm.sound)
        assertEquals(listOf(1), ride.arrivalAlarmStops)
        assertEquals(listOf(0), ride.arrivalAlarmRangStops)
        assertTrue(ride.arrivalAlarmFullScreenPrompted)

        // Without its ids the device's alarm can't be matched, so it isn't kept
        assertEquals(null, parse("""{"ride": {"arrivalAlarm": {"leadMinutes": 5, "stops": [{"train": 0, "fireDate": 1}]}}}""").ride?.arrivalAlarm)
    }

    @Test
    fun appliesTheSettingsHydrateRules() {
        val legacy = parse("""{"settings": {"hideCollectorTrains": true, "trainSearchCount": 7, "profileCode": 1, "colorScheme": "sepia", "accentTheme": "materialYou", "arrivalAlarmSound": "bell", "maxChanges": 4}}""").settings!!
        assertEquals(true, legacy.hideSlowTrains)
        assertEquals(2, legacy.trainSearchCount)
        assertEquals(0, legacy.profileCode)
        assertEquals("automatic", legacy.colorScheme)
        assertEquals("default", legacy.accentTheme)
        assertEquals("default", legacy.arrivalAlarmSound)
        assertNull(legacy.maxChanges)

        val current = parse("""{"settings": {"hideCollectorTrains": true, "hideSlowTrains": false, "trainSearchCount": 1.5, "profileCode": 19}}""").settings!!
        assertEquals(false, current.hideSlowTrains)
        assertEquals(0, current.trainSearchCount)
        assertEquals(19, current.profileCode)
    }

    @Test
    fun themesTheNativeAppDoesNotShipFallBackToTheClassicLook() {
        for (id in listOf("neon", "pixel", "newspaper", "retro", "beerSheva", "materialYou", "")) {
            assertEquals(id, "default", parse("""{"settings": {"accentTheme": "$id"}}""").settings?.accentTheme)
        }
        for (id in listOf("default", "telAviv", "jerusalem", "haifa")) {
            assertEquals(id, parse("""{"settings": {"accentTheme": "$id"}}""").settings?.accentTheme)
        }
        // The same rule applies at runtime to a stored id
        assertEquals("default", com.betterrail.ui.theme.AccentThemes.resolve("neon"))
        assertEquals("default", com.betterrail.ui.theme.AccentThemes.resolve(null))
    }

    @Test
    fun aBrokenStoreDoesNotBlockTheOthers() {
        val s = parse("""{"settings": {"showRouteCardHeader": "yes"}, "favoriteRoutes": "oops", "vouchers": {"vouchers": 5}, "recentSearches": {"entries": [{"id": "3700", "updatedAt": 1}]}}""")
        assertEquals(false, s.settings?.showRouteCardHeader)
        assertNull(s.favorites)
        // A ticket list that isn't a list is unreadable, not empty
        assertNull(s.vouchers)
        assertEquals(1, s.recentSearches?.entries?.size)
        // Present but not a store: pending, not empty
        assertEquals(setOf("favorites", "vouchers"), s.unreadable)
        // A null store is simply absent
        assertTrue(parse("""{"favoriteRoutes": null}""").unreadable.isEmpty())
    }

    @Test
    fun unreadableRootStillReadsLooseKeys() {
        val s = parse("{not json", plain = mapOf("appLanguage" to "\"he\"", "telemetry_disabled" to "true"))
        assertNull(s.settings)
        // Every store in it stays pending, so none of them is taken for empty (an empty ride list would delete the device)
        assertEquals(LegacyParser.ROOT_STORES.values.toSet(), s.unreadable)
        assertEquals("he", s.flags.appLanguage)
        assertEquals(true, s.flags.telemetryDisabled)
        assertNull(parse(null, plain = mapOf("appLanguage" to "\"fr\"")).flags.appLanguage)
    }

    @Test
    fun importsOnlyTheLocaleFromNativePreferences() {
        val s = parse(null, native = mapOf("userLocale" to "ar", "rideId" to "abc", "rideRoute" to "{}"))
        assertEquals("ar", s.flags.nativeUserLocale)
        // The ride stays in the preferences the native ride reads; no second copy
        assertFalse(s.flags.hasRideCopy)
    }

    @Test
    fun dropsVouchersADayAfterArrival() {
        fun voucher(code: String, arrival: Long) =
            """{"confirmationCode": "$code", "trainNumber": 1, "departureDate": "2026-12-01", "departureTime": ${arrival - 1000}, "arrivalTime": $arrival, "fromStationId": 680, "toStationId": 3700, "passengers": 1, "phone": "", "createdAt": 1}"""
        val day = 24 * 60 * 60 * 1000L
        val s = parse("""{"vouchers": {"vouchers": [${voucher("old", nowMillis - day - 1)}, ${voucher("recent", nowMillis - day + 60_000)}], "phone": "050"}}""")
        assertEquals(listOf("recent"), s.vouchers?.vouchers?.map { it.confirmationCode })
        assertEquals("050", s.vouchers?.phone)
    }

    @Test
    fun dropsOneTimeRidesWhoseTrainLeft() {
        fun ride(id: String, date: String?, time: String) =
            """{"id": "$id", "originId": 680, "destinationId": 3700, "departureTime": "$time", "days": [0], ${date?.let { "\"date\": \"$it\"," } ?: ""} "leadMinutes": 10, "mode": "notify", "enabled": true, "skipDates": []}"""
        // Kept a few hours past departure, so an auto-start still on its way finds its ride
        val s = parse("""{"recurringRides": {"rides": [${ride("weekly", null, "07:00")}, ${ride("long gone", "2026-12-03", "05:59")}, ${ride("just left", "2026-12-03", "11:59")}, ${ride("later", "2026-12-03", "12:01")}]}}""")
        assertEquals(listOf("weekly", "just left", "later"), s.recurringRides?.rides?.map { it.id })
    }

    @Test
    fun opensExpoSecureStoreItems() {
        val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key) }
        val encoder = Base64.getEncoder()
        val ct = encoder.encodeToString(cipher.doFinal("""{"deviceId":"x"}""".toByteArray()))
        val iv = encoder.encodeToString(cipher.iv)
        val item = SecureStoreReader.parseItem("""{"ct": "$ct", "iv": "$iv", "tlen": 128, "scheme": "aes", "requireAuthentication": false}""")
        assertNotNull(item)
        assertEquals("""{"deviceId":"x"}""", SecureStoreReader.decrypt(item!!, key) { Base64.getDecoder().decode(it) })
        assertNull(SecureStoreReader.parseItem("""{"ct": "a", "iv": "b", "tlen": 64}"""))
        assertNull(SecureStoreReader.parseItem("""{"ct": "a", "iv": "b", "tlen": 128, "scheme": "hybrid"}"""))
    }

    // An entry that can't be decoded must not shorten the list: a shorter ride list syncs as the rider removing rides
    @Test
    fun anUndecodableRideOrTicketLeavesItsStoreUnreadable() {
        val ride = """{"id": "weekly", "originId": 680, "destinationId": 3700, "departureTime": "07:00", "days": [0], "leadMinutes": 10, "mode": "notify", "enabled": true}"""
        val s = parse("""{"recurringRides": {"rides": [$ride, {"id": "broken"}]}, "vouchers": {"vouchers": [{"broken": true}]}, "settings": {}}""")
        assertNull(s.recurringRides)
        assertNull(s.vouchers)
        assertEquals(setOf("recurringRides", "vouchers"), s.unreadable)
        assertEquals(listOf("weekly"), parse("""{"recurringRides": {"rides": [$ride]}}""").recurringRides?.rides?.map { it.id })
    }

    // A wrong-shaped list or alarm is unreadable, never empty: an empty ride list would delete the device's registration
    @Test
    fun wrongShapedNestedDataIsUnreadableNotEmpty() {
        val s = parse("""{"recurringRides": {"rides": {}}, "vouchers": {"vouchers": "x"}, "ride": {"rideCount": 1, "arrivalAlarm": {"leadMinutes": 5}}}""")
        assertEquals(setOf("recurringRides", "vouchers", "ride"), s.unreadable)
        // A real empty list (or none at all) is just empty
        val empty = parse("""{"recurringRides": {"rides": []}, "vouchers": {}, "ride": {"arrivalAlarm": null}}""")
        assertTrue(empty.unreadable.isEmpty())
        assertEquals(0, empty.recurringRides?.rides?.size)
    }
}
