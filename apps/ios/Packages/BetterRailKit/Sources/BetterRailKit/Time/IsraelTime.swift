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

    /// Parses the API's `yyyy-MM-dd'T'HH:mm[:ss]` as Israel time.
    public static func date(fromAPI string: String) -> Date? {
        let parts = string.split(separator: "T", maxSplits: 1)
        guard parts.count == 2, var components = dayComponents(parts[0]) else { return nil }
        let time = parts[1].split(separator: ":")
        guard (2...3).contains(time.count), let hour = Int(time[0]), let minute = Int(time[1]) else { return nil }
        // Seconds may carry a fraction ("00.000"); the timetable is minute-precise
        let second = time.count == 3 ? Double(time[2]) : 0
        guard let second, (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        components.hour = hour
        components.minute = minute
        components.second = Int(second)
        return calendar.date(from: components)
    }

    /// The start of an API `yyyy-MM-dd` day in Israel.
    public static func day(fromAPI string: String) -> Date? {
        dayComponents(Substring(string)).flatMap { calendar.date(from: $0) }
    }

    private static func dayComponents(_ string: Substring) -> DateComponents? {
        let parts = string.split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
            (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return DateComponents(year: year, month: month, day: day)
    }
}
