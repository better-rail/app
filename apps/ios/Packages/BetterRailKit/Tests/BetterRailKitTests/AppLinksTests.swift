import Foundation
import Testing

@testable import BetterRailKit

/// `use-deep-linking.ts` / `+native-intent.tsx` routing, `widget-helpers.test.ts`, `recurring-ride-notifications.test.ts`,
/// and Android's AppLinksTest where it matches RN
struct AppLinksTests {
    @Test func widgetLinksOpenTheirRouteWithTheWidgetKind() {
        #expect(
            AppLink.parse("betterrail://modern_widget2x2?originId=4600&destinationId=680")
                == .widget(WidgetLink(originId: "4600", destinationId: "680", family: "compact"))
        )
        #expect(
            WidgetHelpers.family(fromURL: "betterrail://modern_widget4x2?originId=4600&destinationId=680") == "wide")
        #expect(
            WidgetHelpers.family(fromURL: "betterrail://modern_widget4x3?originId=4600&destinationId=680") == "large")
        #expect(
            AppLink.parse("betterrail://widget?originId=4600&destinationId=680")
                == .widget(WidgetLink(originId: "4600", destinationId: "680", family: nil))
        )
        #expect(
            AppLink.parse("widget://route?originId=4600&destinationId=680&family=small")
                == .widget(WidgetLink(originId: "4600", destinationId: "680", family: "small"))
        )
        // The family param wins over the host, read raw as RN does
        #expect(
            WidgetHelpers.family(fromURL: "betterrail://modern_widget2x2?originId=1&destinationId=2&family=wide")
                == "wide")
        #expect(
            WidgetHelpers.family(fromURL: "betterrail://modern_widget2x2?originId=1&destinationId=2&family=%3Cx%3E")
                == "%3Cx%3E")
    }

    @Test func widgetLinksPassTheirStationsThroughUnchecked() {
        // RN doesn't validate a widget's stations; the app resolves them
        #expect(
            AppLink.parse("betterrail://modern_widget2x2?originId=4600")
                == .widget(WidgetLink(originId: "4600", destinationId: nil, family: "compact"))
        )
    }

    @Test func theLiveRideLinkAndOtherLinks() throws {
        #expect(AppLink.parse("betterrail://liveactivity") == .liveRide)
        #expect(AppLink.parse("liveactivity://?trains=101,202") == .liveRide)
        #expect(AppLink.parse("liveactivity://open") == .liveRide)
        #expect(AppLink.parse("betterrail://unknown-screen") == nil)
        #expect(AppLink.parse("betterrail://settings/unknown") == nil)
        #expect(AppLink.parse("betterrail://settings/tip-jar") == .screen(.settings(.tipJar)))
        // Screens not ported open nothing, as unknown links
        for path in [
            "station-hours?stationId=3700", "live-permissions", "announcements", "announcements/urgent",
            "live-announcement", "live-announcement/start-ride", "paywall",
        ] {
            #expect(AppLink.parse("betterrail://\(path)") == nil)
        }
        #expect(AppLink.parse("betterrail://widget-onboarding/step-2") == .screen(.widgetOnboarding(step: 2)))
        // Expo also registers the bundle id as a scheme
        #expect(
            AppLink.parse("il.co.better-rail://fares?originId=3700&destinationId=4600")
                == .fares(originId: "3700", destinationId: "4600")
        )
        #expect(AppLink.parse("betterrail://") == .home)
        // A route list link without its time redirects to the planner
        #expect(AppLink.parse("betterrail://route-list?originId=1&destinationId=2") == .home)
        #expect(
            AppLink.parse("betterrail://fares?originId=3700&destinationId=")
                == .fares(originId: "3700", destinationId: nil))

        let now = try #require(IsraelTime.date(fromAPI: "2026-12-03T08:15:30"))
        #expect(
            AppLink.parse("https://better-rail.co.il/routes/1/2", now: now)
                == .website(route: WebsiteRoute(originId: "1", destinationId: "2", time: now.addingTimeInterval(-30)))
        )
        #expect(AppLink.parse("https://better-rail.co.il/about", now: now) == .website(route: nil))
    }

    @Test func routeListLinksReadRNTimestampsAsIsraelWallClock() throws {
        // 2026-10-06 09:30 in Israel, read in a device set to New York
        let deviceZone = try #require(TimeZone(identifier: "America/New_York"))
        var device = Calendar(identifier: .gregorian)
        device.timeZone = deviceZone
        let wallClock = try #require(
            device.date(from: DateComponents(year: 2026, month: 10, day: 6, hour: 9, minute: 30)))
        let millis = wallClock.timeIntervalSince1970 * 1000
        let expected = try #require(IsraelTime.date(fromAPI: "2026-10-06T09:30"))
        #expect(IsraelTime.date(fromLegacyMillis: millis, deviceTimeZone: deviceZone) == expected)
        #expect(IsraelTime.legacyMillis(of: expected, deviceTimeZone: deviceZone) == millis)

        let link = AppLink.parse(
            "betterrail://route-list?originId=3700&destinationId=4600&time=\(Int(millis))&enableQuery=true&trip=101-202"
        )
        guard case .routeList(let routeList) = link else {
            Issue.record("expected a route list, got \(String(describing: link))")
            return
        }
        #expect(routeList.originId == "3700" && routeList.enableQuery && routeList.trip == "101-202")
        #expect(routeList.viaStationId == nil)
    }

    @Test func handoffPrefersTheWebpageURLThenTheHref() throws {
        let now = try #require(IsraelTime.date(fromAPI: "2026-12-03T08:15"))
        let page = "https://better-rail.co.il/routes/3700/4600?date=2026-10-06&time=09:30"
        let route = WebLinks.route(fromURL: page, now: now)
        #expect(AppLink.handoff(webpageURL: URL(string: page), href: nil, now: now) == .website(route: route))
        #expect(
            AppLink.handoff(webpageURL: URL(string: "https://example.com"), href: page, now: now)
                == .website(route: route))
        #expect(AppLink.handoff(webpageURL: nil, href: "/route-list", now: now) == nil)
    }

    @Test func shortcutsReadTheirStationsFromUserInfo() {
        #expect(
            AppLink.shortcut(userInfo: ["originId": "3700", "destinationId": "680"])
                == .shortcut(originId: "3700", destinationId: "680"))
        #expect(AppLink.shortcut(userInfo: nil) == .shortcut(originId: nil, destinationId: nil))
        #expect(AppLink.shortcutType(favoriteId: "abc") == "favorite-abc")
    }

    @Test func findsTheReminderInAnIOSPushPayloadAndInNestedData() {
        let reminder = RecurringRideReminder(
            recurringRideId: "r1", originId: 3700, destinationId: 3500,
            departureAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let push: [AnyHashable: Any] = [
            "aps": ["alert": [:] as [String: Any]], "type": "recurring-ride", "recurringRideId": "r1",
            "originId": "3700",
            "destinationId": "3500", "departureAt": "1700000000000",
        ]
        #expect(AppLink.notification(userInfo: push) == .recurringRideReminder(reminder))

        let nested: [AnyHashable: Any] = [
            "content": [
                "data": [
                    "type": "recurring-ride", "recurringRideId": "r1", "originId": 3700, "destinationId": 3500,
                    "departureAt": 1_700_000_000_000,
                ] as [String: Any]
            ]
        ]
        #expect(RecurringRideReminder.find(in: nested) == reminder)

        #expect(AppLink.notification(userInfo: ["content": ["data": ["type": "live-ride"]]]) == nil)
        var invalid = push
        invalid["originId"] = "37.5"
        #expect(AppLink.notification(userInfo: invalid) == nil)
    }

    @Test func handoffActivitiesNeedTwoKnownDifferentStations() throws {
        let stations = Stations([
            Station(id: "1", hebrew: "אחת", english: "One", russian: "Один", arabic: "واحد", lat: 0, lon: 0),
            Station(id: "2", hebrew: "שתיים", english: "Two", russian: "Два", arabic: "اثنان", lat: 0, lon: 0),
        ])
        let time = try #require(IsraelTime.date(fromAPI: "2026-10-06T09:30"))
        let activity = WebsiteActivity.route(
            originId: "1", destinationId: "2", time: time, trainNumbers: [101], viaStationId: "5", language: .hebrew,
            stations: stations
        )
        #expect(activity?.title == "אחת ← שתיים")
        #expect(
            activity?.webpageURL.absoluteString
                == "https://better-rail.co.il/routes/1/2?date=2026-10-06&time=09%3A30&trip=101&viaStation=5")
        #expect(activity?.userInfo["href"] == activity?.webpageURL.absoluteString)
        #expect(
            WebsiteActivity.route(originId: "1", destinationId: "1", time: time, language: .english, stations: stations)
                == nil)
        #expect(
            WebsiteActivity.route(originId: "1", destinationId: "9", time: time, language: .english, stations: stations)
                == nil)
    }

    @Test func installedWidgetPropertiesReportEveryFamilyIncludingMissingOnes() {
        #expect(
            WidgetHelpers.installedWidgetProperties(families: ["medium", "accessoryInline", "extraLargePortrait"]) == [
                "widget_installed": "true", "widget_small": "false", "widget_medium": "true", "widget_large": "false",
                "widget_extra_large": "true", "widget_lock_screen": "true",
            ]
        )
        #expect(WidgetHelpers.installedWidgetProperties(families: []).values.allSatisfy { $0 == "false" })
    }
}
