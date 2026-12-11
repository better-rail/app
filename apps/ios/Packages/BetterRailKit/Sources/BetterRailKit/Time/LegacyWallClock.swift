import Foundation

/// The RN app's time convention (`timezoneCorrection` / `israelNow` in `date-helpers.ts`): epoch milliseconds of Israel's
/// wall-clock time read in the device's zone. The kit keeps real instants, so convert at the edges (stored RN data,
/// links carrying `time`).
extension IsraelTime {
    /// The instant an RN timestamp stands for.
    public static func date(fromLegacyMillis millis: Double, deviceTimeZone: TimeZone = .current) -> Date? {
        guard millis.isFinite else { return nil }
        var device = Calendar(identifier: .gregorian)
        device.timeZone = deviceTimeZone
        let wallClock = device.dateComponents(
            [.era, .year, .month, .day, .hour, .minute, .second, .nanosecond],
            from: Date(timeIntervalSince1970: millis / 1000)
        )
        return calendar.date(from: wallClock)
    }

    /// An instant in the RN convention, whole seconds as `timezoneCorrection` gives them.
    public static func legacyMillis(of date: Date, deviceTimeZone: TimeZone = .current) -> Double? {
        var device = Calendar(identifier: .gregorian)
        device.timeZone = deviceTimeZone
        let wallClock = calendar.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: date)
        return device.date(from: wallClock).map { ($0.timeIntervalSince1970 * 1000).rounded() }
    }
}
