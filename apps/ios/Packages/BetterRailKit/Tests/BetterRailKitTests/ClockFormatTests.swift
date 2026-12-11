import Foundation
import Testing

@testable import BetterRailKit

/// `date-helpers.test.ts` (formatTime) and `resolveUse12HourClock`
struct ClockFormatTests {
    @Test func rendersEitherClockStyle() throws {
        let afternoon = try #require(IsraelTime.date(fromAPI: "2026-01-01T15:05"))
        #expect(ClockFormat.time(afternoon, use12Hour: false) == "15:05")
        #expect(ClockFormat.time(afternoon, use12Hour: true) == "3:05 PM")
        #expect(
            ClockFormat.time(try #require(IsraelTime.date(fromAPI: "2026-01-01T00:30")), use12Hour: true) == "12:30 AM")
        #expect(ClockFormat.delayedTime(afternoon, delayMinutes: 10, use12Hour: false) == "15:15")
        #expect(ClockFormat.delayedTime(afternoon, delayMinutes: 0, use12Hour: false) == nil)
        #expect(ClockFormat.delayedClockTime("08:58", delayMinutes: 7, use12Hour: false) == "09:05")
        #expect(ClockFormat.delayedClockTime("1e20:00", delayMinutes: 7, use12Hour: false) == nil)
        #expect(ClockFormat.clockTime("15:05", use12Hour: false) == "15:05")
        #expect(ClockFormat.clockTime("15:05", use12Hour: true) == "3:05 PM")
        #expect(ClockFormat.clockTime("2026-01-01T13:05:00.000Z", use12Hour: false) == "15:05")
        #expect(ClockFormat.clockTime("2026-01-01T15:05:00", use12Hour: false) == "15:05")
    }

    @Test func twelveHourClockOnlyForAnEnglishAppOnAnEnglishTwelveHourDevice() {
        #expect(
            ClockFormat.uses12HourClock(appLanguage: .english, deviceLanguageCode: "en", deviceUses24HourClock: false))
        #expect(
            !ClockFormat.uses12HourClock(appLanguage: .hebrew, deviceLanguageCode: "en", deviceUses24HourClock: false))
        #expect(
            !ClockFormat.uses12HourClock(appLanguage: .english, deviceLanguageCode: "he", deviceUses24HourClock: false))
        #expect(
            !ClockFormat.uses12HourClock(appLanguage: .english, deviceLanguageCode: "en", deviceUses24HourClock: true))
        // An unknown clock setting counts as 24-hour
        #expect(
            !ClockFormat.uses12HourClock(appLanguage: .english, deviceLanguageCode: "en", deviceUses24HourClock: nil))
    }
}
