import Foundation

/// Israel Railways' clock (`date-helpers.ts`). The timetable API sends Israel wall-clock times without an offset; the
/// kit turns them into real instants, so format them for display with `IsraelTime.timeZone` / `calendar`.
public enum IsraelTime {
    public static let timeZone = TimeZone(identifier: "Asia/Jerusalem") ?? TimeZone(secondsFromGMT: 2 * 3600) ?? .gmt

    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    /// Parses the API's `yyyy-MM-dd'T'HH:mm[:ss[.fff]]` as Israel time; nil for anything else, including impossible dates.
    public static func date(fromAPI string: String) -> Date? {
        let parts = string.split(separator: "T", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, var components = dayComponents(parts[0]) else { return nil }
        let time = parts[1].split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(time.count), let hour = number(time[0], digits: 2), let minute = number(time[1], digits: 2),
            hour < 24, minute < 60
        else { return nil }
        var second = 0
        if time.count == 3 {
            // The timetable is minute-precise, so a fraction is dropped
            let secondParts = time[2].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            guard let whole = number(secondParts[0], digits: 2), whole < 60 else { return nil }
            if secondParts.count == 2, number(secondParts[1], digits: 1...9) == nil { return nil }
            second = whole
        }
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components)
    }

    /// The same Israel wall-clock time on the next day. Adding 24 hours skips or repeats a day across a DST change.
    public static func sameTimeNextDay(_ date: Date) -> Date {
        calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(24 * 60 * 60)
    }

    /// The midnight that starts the next Israel day, for the widgets' daily refresh.
    public static func startOfNextDay(_ date: Date) -> Date {
        calendar.startOfDay(for: sameTimeNextDay(date))
    }

    /// The start of an API `yyyy-MM-dd` day in Israel.
    public static func day(fromAPI string: String) -> Date? {
        dayComponents(Substring(string)).flatMap { calendar.date(from: $0) }
    }

    private static func dayComponents(_ string: Substring) -> DateComponents? {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let year = number(parts[0], digits: 4), let month = number(parts[1], digits: 2),
            let day = number(parts[2], digits: 2), (1...12).contains(month), day >= 1
        else { return nil }
        // Calendar would roll February 31 over into March
        guard let monthStart = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
            let days = calendar.range(of: .day, in: .month, for: monthStart), days.contains(day)
        else { return nil }
        return DateComponents(year: year, month: month, day: day)
    }

    /// ASCII digits only (no signs, spaces or "nan"), with an allowed length.
    private static func number(_ text: Substring, digits: some RangeExpression<Int>) -> Int? {
        guard digits.contains(text.count), text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text)
    }

    private static func number(_ text: Substring, digits: Int) -> Int? {
        number(text, digits: digits...digits)
    }
}
