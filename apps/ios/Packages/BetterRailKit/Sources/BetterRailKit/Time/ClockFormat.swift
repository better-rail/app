import Foundation

/// Times of day as the app shows them (`date-helpers.ts`), always on Israel's clock.
public enum ClockFormat {
    /// `resolveUse12HourClock`: AM/PM only for an English app on an English device whose clock is set to 12-hour.
    /// Resolved per launch in RN (a language change restarts it).
    public static func uses12HourClock(
        appLanguage: AppLanguage, deviceLanguageCode: String?, deviceUses24HourClock: Bool?
    )
        -> Bool
    {
        appLanguage == .english && deviceLanguageCode?.hasPrefix("en") == true && deviceUses24HourClock == false
    }

    /// The device's clock setting (expo-localization's `uses24hourClock`); nil when the locale doesn't say.
    public static func deviceUses24HourClock(locale: Locale = .autoupdatingCurrent) -> Bool? {
        switch locale.hourCycle {
        case .zeroToTwentyThree, .oneToTwentyFour: true
        case .zeroToEleven, .oneToTwelve: false
        @unknown default: nil
        }
    }

    /// `formatTime`: "15:05", or "3:05 PM" on a 12-hour clock.
    public static func time(_ date: Date, use12Hour: Bool) -> String {
        let parts = IsraelTime.calendar.dateComponents([.hour, .minute], from: date)
        return clock(minutesOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), use12Hour: use12Hour)
    }

    /// `formatClockTime`: a bare "H:mm" / "HH:mm" (full-route stations), or a full date-time (Israel time unless it
    /// names a zone). nil for anything else, where RN's date-fns would throw.
    public static func clockTime(_ text: String, use12Hour: Bool) -> String? {
        if let match = text.wholeMatch(of: /([0-9]{1,2}):([0-9]{2})/), let hour = Int(match.output.1),
            let minute = Int(match.output.2)
        {
            // new Date(2000, 0, 1, 25, 0) rolls into the next day
            return clock(minutesOfDay: (hour * 60 + minute) % (24 * 60), use12Hour: use12Hour)
        }
        return dateTime(text).map { time($0, use12Hour: use12Hour) }
    }

    /// `calculateDelayedTime` for an instant: the time pushed by the delay; nil without a delay.
    public static func delayedTime(_ date: Date, delayMinutes: Int, use12Hour: Bool) -> String? {
        guard delayMinutes > 0 else { return nil }
        return time(date.addingTimeInterval(TimeInterval(delayMinutes) * 60), use12Hour: use12Hour)
    }

    /// `calculateDelayedTime` for an "HH:mm" stop time; nil without a delay or for text that isn't a clock time.
    public static func delayedClockTime(_ text: String, delayMinutes: Int, use12Hour: Bool) -> String? {
        guard delayMinutes > 0 else { return nil }
        // RN reads the first two ":" parts with Number(), so "08:58:00" works and "8" doesn't
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        let hour = JSCoercion.number(parts[0])
        let minute = JSCoercion.number(parts[1])
        let total = hour.rounded(.towardZero) * 60 + minute.rounded(.towardZero) + Double(delayMinutes)
        // Beyond a JS Date's range (±8.64e15 ms) RN's date is invalid and its formatting throws
        guard total.isFinite, abs(total) < 1.44e11, let minutes = Int(exactly: total) else { return nil }
        return clock(minutesOfDay: ((minutes % 1440) + 1440) % 1440, use12Hour: use12Hour)
    }

    /// `isRouteInThePast`: the arrival, pushed by the delay, is behind `now`.
    public static func isRouteInThePast(arrivalTime: Date, delayMinutes: Int, now: Date) -> Bool {
        now > arrivalTime.addingTimeInterval(TimeInterval(delayMinutes) * 60)
    }

    private static func clock(minutesOfDay: Int, use12Hour: Bool) -> String {
        let hour = minutesOfDay / 60
        let minute = minutesOfDay % 60
        guard use12Hour else { return String(format: "%02d:%02d", hour, minute) }
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        return "\(hour12):\(String(format: "%02d", minute)) \(hour < 12 ? "AM" : "PM")"
    }

    private static func dateTime(_ text: String) -> Date? {
        if let date = IsraelTime.date(fromAPI: text) { return date }
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}
