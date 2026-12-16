import Foundation
import Testing

@testable import BetterRailKit

/// `web-links.test.ts`, plus the browser-parsing cases from Android's WebLinksTest
struct WebLinksTests {
    private func israel(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) throws
        -> Date
    {
        try #require(
            IsraelTime.calendar.date(
                from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
            )
        )
    }

    @Test func recognizesBetterRailLinksOnly() {
        #expect(WebLinks.isWebsiteURL("https://better-rail.co.il"))
        #expect(WebLinks.isWebsiteURL("https://www.better-rail.co.il/en/routes/3700/4600"))
        #expect(!WebLinks.isWebsiteURL("https://better-rail.co.il.evil.com/routes/3700/4600"))
        #expect(!WebLinks.isWebsiteURL("betterrail://route-list"))
    }

    @Test func readsLinksAsABrowserDoes() throws {
        #expect(WebLinks.isWebsiteURL("HTTPS://Better-Rail.co.il/routes/3700/4600"))
        #expect(WebLinks.isWebsiteURL("https://better-rail.co.il:443/routes/3700/4600"))
        #expect(!WebLinks.isWebsiteURL("https://better-rail.co.il:8443/routes/3700/4600"))
        #expect(!WebLinks.isWebsiteURL("http://better-rail.co.il/routes/3700/4600"))
        let route = WebLinks.route(
            fromURL: "https://better-rail.co.il/routes/3700/4600/?utm_term=תל אביב&date=2026-10-06&time=09%3A30",
            now: try israel(2026, 12, 3, 8, 15, 30)
        )
        #expect(route?.time == (try israel(2026, 10, 6, 9, 30)))
        #expect(route?.originId == "3700")
    }

    @Test func parsesARoutesPageLinkWithADateTimeAndTrip() throws {
        let route = WebLinks.route(
            fromURL: "https://better-rail.co.il/en/routes/3700/4600?date=2026-10-06&time=09:30&trip=101-202",
            now: try israel(2026, 12, 3, 8, 15, 30)
        )
        #expect(
            route
                == WebsiteRoute(
                    originId: "3700", destinationId: "4600", time: try israel(2026, 10, 6, 9, 30), trip: "101-202"))
    }

    @Test func aMissingOrInvalidTimeSearchesFromNowAndBadParamsAreDropped() throws {
        let now = try israel(2026, 12, 3, 8, 15, 30)
        // The current minute when the link has no time, the exact time when its date doesn't parse
        #expect(
            WebLinks.route(fromURL: "https://better-rail.co.il/routes/3700/4600", now: now)?.time
                == (try israel(2026, 12, 3, 8, 15)))
        let bad = WebLinks.route(
            fromURL: "https://better-rail.co.il/routes/3700/4600?date=2026-02-30&time=09:30&trip=abc&viaStation=x",
            now: now
        )
        #expect(bad?.time == now)
        #expect(bad?.trip == nil)
        #expect(bad?.viaStationId == nil)
        // 02:30 is skipped when Israel's clocks move forward
        let skipped = "https://better-rail.co.il/routes/3700/4600?date=2026-03-27&time=02:30"
        #expect(WebLinks.route(fromURL: skipped, now: now)?.time == now)
    }

    @Test func otherPagesArentRoutes() {
        #expect(WebLinks.route(fromURL: "https://better-rail.co.il/about", now: .now) == nil)
        #expect(WebLinks.route(fromURL: "https://better-rail.co.il/og/routes/3700/4600.jpg", now: .now) == nil)
    }

    @Test func buildsTheWebsiteLinkRoundTrippingTheTime() throws {
        let time = try israel(2026, 10, 6, 9, 30)
        let he = WebLinks.routeURL(originId: "3700", destinationId: "4600", time: time, language: .hebrew)
        #expect(he == "https://better-rail.co.il/routes/3700/4600?date=2026-10-06&time=09%3A30")
        #expect(WebLinks.route(fromURL: he, now: .now)?.time == time)

        let en = WebLinks.routeURL(
            originId: "3700", destinationId: "4600", time: time, trainNumbers: [101, 202], viaStationId: "3500",
            language: .russian
        )
        #expect(
            en
                == "https://better-rail.co.il/en/routes/3700/4600?date=2026-10-06&time=09%3A30&trip=101-202&viaStation=3500"
        )
    }

    @Test func buildsTheWebsiteHomeLinkForTheAppsLanguage() {
        #expect(WebLinks.homeURL(language: .hebrew) == "https://better-rail.co.il/")
        #expect(WebLinks.homeURL(language: .russian) == "https://better-rail.co.il/en")
        #expect(WebLinks.route(fromURL: WebLinks.homeURL(language: .hebrew), now: .now) == nil)
    }

    @Test func theRouteListPublishesTheDayAtItsTopAtTheSearchedTime() throws {
        let search = try israel(2026, 10, 6, 23, 40, 15)
        #expect(
            WebsiteActivity.routeListTime(day: try israel(2026, 10, 7, 0, 5), searchTime: search)
                == (try israel(2026, 10, 7, 23, 40)))
        #expect(WebsiteActivity.routeListTime(day: nil, searchTime: search) == (try israel(2026, 10, 6, 23, 40)))
    }
}
