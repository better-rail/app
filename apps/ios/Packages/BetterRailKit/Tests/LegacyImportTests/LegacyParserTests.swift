import BetterRailKit
import Foundation
import Testing

@testable import LegacyImport

struct LegacyParserTests {
    @Test func appliesTheSettingsHydrateRules() throws {
        let settings = try #require(try Container("current").snapshot().settings.value)
        #expect(settings.hideSlowTrains)
        #expect(settings.trainSearchCount == 2)
        #expect(settings.profileCode == 0)
        #expect(settings.accentTheme == .default)
        // Android dropped these two
        #expect(settings.showHourIndex)
        #expect(settings.useAlternateTimeFont)
        #expect(settings.tips == TipLedger(totalTip: 24.8, recordedTipTransactionIds: ["2000000812345678", "2000000898765432"]))
        #expect(settings.arrivalAlarmSound == .road)
        #expect(settings.maxChanges == 1)

        // The new key wins over the old one, and counts that aren't safe integers start over
        let current = try #require(
            parse(root: #"{"settings": {"hideCollectorTrains": true, "hideSlowTrains": false, "trainSearchCount": 1.5, "profileCode": 19, "accentTheme": "haifa", "maxChanges": 4}}"#)
                .settings.value)
        #expect(!current.hideSlowTrains)
        #expect(current.trainSearchCount == 0)
        #expect(current.profileCode == 19)
        #expect(current.accentTheme == .haifa)
        #expect(current.maxChanges == nil)
    }

    /// `normalizeStationAlerts` and `normalizeRegisteredToken` (`models/settings/settings.test.ts`)
    @Test func importsTheStationAlertsAndTheTokenTheServerHoldsThemUnder() throws {
        let current = try #require(
            parse(
                root: #"""
                    {"settings": {"stationAlertsToken": "device-token-1234567890", "stationsNotifications": ["4600"],
                      "stationAlerts": [{"stationId": "3700", "lineIds": ["1"], "dayTypes": ["weekday"]},
                        {"stationId": "3500", "lineIds": null, "dayTypes": null}, {"stationId": "3700"}]}}
                    """#
            ).settings.value)
        #expect(
            current.stationAlerts == [
                StationAlert(stationId: "3700", lineIds: ["1"], dayTypes: [.weekday]), StationAlert(stationId: "3500"),
            ])
        #expect(current.stationAlertsToken == "device-token-1234567890")
        #expect(AppSettings(current).stationAlerts == current.stationAlerts)
        #expect(AppSettings(current).stationAlertsToken == "device-token-1234567890")

        // An older build kept only whether it was registered: the token is unknown ("")
        let registered = try #require(parse(root: #"{"settings": {"stationAlertsRegistered": true}}"#).settings.value)
        #expect(registered.stationAlertsToken == "")
        #expect(registered.stationAlerts.isEmpty)
        let never = try #require(parse(root: #"{"settings": {"stationAlertsRegistered": false}}"#).settings.value)
        #expect(never.stationAlertsToken == nil)

        // The old per-station list migrates to every line, always
        let old = try #require(
            parse(root: #"{"settings": {"stationsNotifications": ["3700", "3500", "3700"]}}"#).settings.value)
        #expect(old.stationAlerts == [StationAlert(stationId: "3700"), StationAlert(stationId: "3500")])

        // Anything malformed is dropped, and an empty set means every one
        let messy = try #require(
            parse(
                root: #"""
                    {"settings": {"stationAlerts": [{"stationId": "3700", "lineIds": [], "dayTypes": ["night", "sometime"]},
                      {"lineIds": null}, "junk"]}}
                    """#
            ).settings.value)
        #expect(messy.stationAlerts == [StationAlert(stationId: "3700", dayTypes: [.night])])
    }

    @Test func mergesFavoritesByRouteId() throws {
        let favorites = try #require(try Container("current").snapshot().favorites.value)
        #expect(favorites.map(\.id) == ["37004600", "46003700"])
        #expect(favorites[0].label == "עבודה")
        #expect(favorites[1].originId == 4600)
    }

    @Test func dropsVouchersADayAfterArrivalAndKeepsThePhone() throws {
        let vouchers = try #require(try Container("current").snapshot().vouchers.value)
        #expect(vouchers.vouchers.map(\.confirmationCode) == ["RECENT-2"])
        #expect(vouchers.vouchers[0].arrivalTime == IsraelTime.date(fromAPI: "2026-12-02T12:01:00"))
        #expect(vouchers.phone == "0501234567")
    }

    @Test func dropsOneTimeRidesWhoseTrainLeft() throws {
        let rides = try #require(try Container("current").snapshot().recurringRides.value)
        #expect(rides.rides.map(\.id) == ["weekly", "later"])
    }

    @Test func importsTheLiveRideAndItsAlarm() throws {
        let ride = try #require(try Container("current").snapshot().ride.value)
        #expect(ride.rideCount == 12)
        #expect(ride.state.id == "9c1f6b2e-4d7a-4f3e-9b8a-2e5d1c7f0a13")
        #expect(ride.state.pendingArrivalAlarmRemoval == "4b1d0e2f-0000-4000-8000-000000000001")
        #expect(ride.state.arrivalAlarmStops == [0])

        let route = try #require(ride.state.route)
        #expect(route.departureTime == IsraelTime.date(fromAPI: "2026-12-03T11:30:00"))
        #expect(route.trains[0].stopStations.map(\.stationId) == [3500, 3100])
        #expect(route.trains[0].lastStopStationId == 9200)
        #expect(route.delay == 2)

        let alarm = try #require(ride.state.arrivalAlarm)
        #expect(alarm.alarmId == "C0FFEE00-1111-4222-8333-444455556666")
        #expect(alarm.leadMinutes == 10)
        #expect(alarm.stops == [.init(train: 0, fireDate: IsraelTime.date(fromAPI: "2026-12-03T12:21:00")!)])
        #expect(alarm.sound == "road")
    }

    @Test func alarmFireDatesAreRealInstantsAndEveryStopMustRead() throws {
        // AlarmKit's dates came back as epoch milliseconds, whatever the device's zone
        let alarm = #"{"rideId": "r", "alarmId": "a", "leadMinutes": 5, "stops": [{"train": 0, "fireDate": 1796293260000}%@]}"#
        let tourist = parse(root: #"{"ride": {"arrivalAlarm": \#(alarm.replacingOccurrences(of: "%@", with: ""))}}"#, deviceTimeZone: .gmt)
        let stops = try #require(tourist.ride.value?.state.arrivalAlarm?.stops)
        #expect(stops == [.init(train: 0, fireDate: Date(timeIntervalSince1970: 1_796_293_260))])

        // Imported with one stop of two, the other stop's alarm would be cancelled
        let twoStops = alarm.replacingOccurrences(of: "%@", with: #", {"train": "1", "fireDate": 1796294000000}"#)
        #expect(parse(root: #"{"ride": {"arrivalAlarm": \#(twoStops)}}"#).ride.status == .unreadable)
    }

    // A huge but finite number must not trap the import on every launch
    @Test func anOutOfRangeRouteNumberDoesNotCrash() throws {
        let train = #"{"trainNumber": 151, "originStationId": 3700, "destinationStationId": 4600, "departureTimeString": "2026-12-03T11:30:00", "arrivalTimeString": "2026-12-03T12:31:00", "delay": 1e30}"#
        let route = #"{"departureTimeString": "2026-12-03T11:30:00", "arrivalTimeString": "2026-12-03T12:31:00", "delay": 1e30, "trains": [\#(train)]}"#
        let ride = try #require(parse(root: #"{"ride": {"id": "r", "route": \#(route)}}"#).ride.value)
        #expect(ride.state.route?.delay == 0)
    }

    // A dropped weekday or skip date would sync to the server as the rider's change
    @Test func aRideWithAnUnreadableDayOrSkipDateIsUnreadable() {
        func rides(_ extra: String) -> LegacyReadStatus {
            parse(root: #"{"recurringRides": {"rides": [{"id": "w", "originId": 680, "destinationId": 3700, "departureTime": "07:00", "leadMinutes": 10, "mode": "auto", \#(extra)}]}}"#)
                .recurringRides.status
        }
        #expect(rides(#""days": [1, 3], "skipDates": ["2026-12-09"]"#) == .present)
        #expect(rides(#""days": [1, "3"]"#) == .unreadable)
        #expect(rides(#""days": [1, 3], "skipDates": ["2026-12-09", 20261216]"#) == .unreadable)
        #expect(rides(#""days": [1, 3], "enabled": "false""#) == .unreadable)
    }

    // A wrong-shaped list or alarm is unreadable, never empty: an empty ride list would delete the device's registration
    @Test func wrongShapedDataIsUnreadableNotEmpty() {
        let ride = #"{"id": "weekly", "originId": 680, "destinationId": 3700, "departureTime": "07:00", "days": [0], "leadMinutes": 10, "mode": "notify", "enabled": true}"#
        let broken = parse(
            root: #"""
                {"recurringRides": {"rides": [\#(ride), {"id": "broken"}]}, "vouchers": {"vouchers": "x"},
                 "favoriteRoutes": {"routes": 5}, "settings": "oops",
                 "ride": {"rideCount": 1, "arrivalAlarm": {"leadMinutes": 5, "stops": [{"train": 0, "fireDate": 1}]}},
                 "recentSearches": {"entries": [{"id": "3700", "updatedAt": 1}]}}
                """#)
        for store in [LegacyStore.recurringRides, .vouchers, .favorites, .settings, .ride] {
            #expect(broken.status(of: store) == .unreadable, "\(store)")
        }
        #expect(broken.recentSearches.value?.map(\.stationId) == [3700])

        // A real empty list, or a null store, is just empty or absent
        let empty = parse(root: #"{"recurringRides": {"rides": []}, "vouchers": {}, "ride": {"arrivalAlarm": null}, "favoriteRoutes": null}"#)
        #expect(empty.recurringRides == .present(RecurringRidesState()))
        #expect(empty.vouchers == .present(VouchersState()))
        #expect(empty.ride.value?.state.arrivalAlarm == nil)
        #expect(empty.favorites == .absent)
    }

    @Test func aLanguagePickedInIOSSettingsWinsOverTheStoredOne() {
        let stored = ["appLanguage": "\"he\""]
        // Changed in Settings since the app last synced it
        #expect(parse(stored, defaults: LegacyDefaults(appleLanguages: ["ru-IL"], syncedAppleLanguage: "he")).language == .present(.russian))
        // Unchanged, never synced, or a language the app doesn't have: the stored one
        #expect(parse(stored, defaults: LegacyDefaults(appleLanguages: ["he"], syncedAppleLanguage: "he")).language == .present(.hebrew))
        #expect(parse(stored, defaults: LegacyDefaults(appleLanguages: ["ru"], syncedAppleLanguage: nil)).language == .present(.hebrew))
        #expect(parse(stored, defaults: LegacyDefaults(appleLanguages: ["fr-FR"], syncedAppleLanguage: "he")).language == .present(.hebrew))
        #expect(parse(["appLanguage": "\"fr\""]).language == .absent)
    }

    @Test func readsThePostHogIdentityAndOptOut() throws {
        let identity = try #require(try Container("current").snapshot().posthog.value)
        #expect(identity == LegacyPostHogIdentity(distinctId: "01939a6e-5c1b-7c2e-8f3a-0d4b5e6f7a8b", optedOut: false))

        // Before the first identify only the anonymous id is there
        let anonymous = parse([".posthog-rn.json": #"{"version":"v1","content":{"anonymous_id":"anon-1","opted_out":true}}"#])
        #expect(anonymous.posthog == .present(LegacyPostHogIdentity(distinctId: "anon-1", optedOut: true)))
        #expect(parse([".posthog-rn.json": "{\"version\":"]).posthog.status == .unreadable)

        // A malformed opt-out never reads as opted in
        for content in [#""oops""#, #"{"distinct_id": "d", "opted_out": "true"}"#, #"{"distinct_id": 5}"#] {
            let file = #"{"version":"v1","content":\#(content)}"#
            #expect(parse([".posthog-rn.json": file]).posthog.status == .unreadable, "\(content)")
        }
    }

    @Test func readsTheTelemetryOptOutAndISODates() throws {
        let flags = try #require(try Container("current").snapshot().appFlags.value)
        #expect(flags.telemetryDisabled == nil)
        let installed = try #require(flags.appInstallDate)
        #expect(abs(installed.timeIntervalSince1970 - 1_709_280_930.123) < 0.001)
        #expect(parse(["telemetry_disabled": "true"]).appFlags.value?.telemetryDisabled == true)

        // An opt-out that can't be read is unresolved, not "telemetry on"
        #expect(parse(["telemetry_disabled": "\"yes\""]).appFlags.status == .unreadable)
        #expect(parse(["appInstallDate": "\"2024\""], unreadable: ["telemetry_disabled": "not UTF-8"]).appFlags.status == .unreadable)
    }
}
