import Foundation
import Testing

@testable import BetterRailKit

/// `posthog-user-properties.ts`, the `QueryCache` error filter in `app/_layout.tsx`, and the watch payloads in
/// `favorites.ts`
struct TelemetryGlueTests {
    @Test func personPropertiesSendOnlyWhatChangedSinceTheLastSend() throws {
        let defaults = try #require(UserDefaults(suiteName: "TelemetryGlueTests-\(UUID().uuidString)"))
        let properties = PersonProperties(bookkeeping: AppBookkeeping(defaults: defaults))

        #expect(properties.merge(["accent_theme": "default", "font_scale": "1"]).count == 2)
        #expect(properties.takeUnsent() == ["accent_theme": "default", "font_scale": "1"])
        #expect(properties.merge(["accent_theme": "default"]).isEmpty)
        #expect(properties.merge(["accent_theme": "haifa"]) == ["accent_theme": "haifa"])
        // Another launch reads the same defaults
        let relaunched = PersonProperties(bookkeeping: AppBookkeeping(defaults: defaults))
        #expect(relaunched.takeUnsent() == ["accent_theme": "haifa"])
        #expect(relaunched.takeUnsent().isEmpty)
        // Opting back in resends everything
        relaunched.resetSent()
        #expect(relaunched.takeUnsent() == ["accent_theme": "haifa", "font_scale": "1"])
    }

    @Test func queryErrorsSkipNoRoutesAndSuspendedNetworkErrors() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let longAgo = now.addingTimeInterval(-60)
        let offline = APIError.transport(URLError(.notConnectedToInternet))

        #expect(QueryErrorReport.make(for: RoutesNotFoundError(), isActive: true, lastStateChange: longAgo, now: now) == nil)
        #expect(QueryErrorReport.make(for: offline, isActive: false, lastStateChange: longAgo, now: now) == nil)
        #expect(
            QueryErrorReport.make(for: offline, isActive: true, lastStateChange: now.addingTimeInterval(-10), now: now)
                == nil)
        #expect(
            QueryErrorReport.make(for: offline, isActive: true, lastStateChange: longAgo, now: now)
                == QueryErrorReport(level: .warning, fingerprint: ["axios-network-error"]))
        // A timeout is a network error too
        #expect(
            QueryErrorReport.make(
                for: APIError.transport(URLError(.timedOut)), isActive: true, lastStateChange: nil, now: now)?.fingerprint
                == ["axios-network-error"])
        #expect(
            QueryErrorReport.make(for: APIError.httpStatus(504, body: Data()), isActive: false, lastStateChange: nil)
                == QueryErrorReport(level: .warning, fingerprint: ["rail-api-upstream-timeout"]))
        #expect(
            QueryErrorReport.make(for: APIError.httpStatus(500, body: Data()), isActive: true, lastStateChange: nil)
                == QueryErrorReport(level: .error, fingerprint: nil))
    }

    @Test func watchContextKeepsTheFormatTheWatchParses() {
        let routes = [
            FavoriteRoute(originId: "3700", destinationId: "680", label: "Work"),
            FavoriteRoute(originId: "680", destinationId: "3700", label: ""),
            FavoriteRoute(originId: "2300", destinationId: "4900"),
        ]
        #expect(
            WatchFavorites.applicationContext(routes) == [
                "0": "originId:3700,destinationId:680,label:Work",
                "1": "originId:680,destinationId:3700",
                "2": "originId:2300,destinationId:4900",
            ])
        #expect(
            WatchFavorites.favoritesOrder(in: [
                ["favoritesOrder": ["a", "b"]], ["other": 1], ["favoritesOrder": ["b", "a"]], ["other": 2],
            ]) == ["b", "a"])
        #expect(WatchFavorites.favoritesOrder(in: [["other": 1]]) == nil)
    }
}
