import Foundation
import Testing

@testable import BetterRailKit

struct IsraelTimeTests {
    @Test func summerIsUTCPlus3() throws {
        #expect(IsraelTime.date(fromAPI: "2026-07-01T08:00:00") == (try Date("2026-07-01T05:00:00Z", strategy: .iso8601)))
    }

    @Test(arguments: ["2026-12-13T08:00", "2026-12-13T08:00:00", "2026-12-13T08:00:00.000"])
    func acceptedSpellings(text: String) throws {
        #expect(IsraelTime.date(fromAPI: text) == (try Date("2026-12-13T06:00:00Z", strategy: .iso8601)))
    }

    @Test(arguments: [
        "2026-02-31T08:00:00", "2026-02-29T08:00:00", "2026-13-01T08:00:00", "2026-12-13T24:00:00",
        "2026-12-13T08:60:00", "2026-12-13T08:00:60", "2026-12-13T08:00:nan", "2026-12-13T08:00:inf",
        "2026-12-13T08:00:00.", "2026-12-13T+8:00:00", "2026-12-13 08:00:00", "2026-12-13T08", "2026-12-13", "",
    ])
    func rejectsMalformedTimes(text: String) {
        #expect(IsraelTime.date(fromAPI: text) == nil)
    }

    @Test func leapDayExists() {
        #expect(IsraelTime.date(fromAPI: "2028-02-29T08:00:00") != nil)
        #expect(IsraelTime.day(fromAPI: "2026-04-31") == nil)
    }
}
