import Foundation

/// Israel's wall clock: the day of the week (1 = Sunday … 7 = Saturday) and minutes past midnight.
public struct WallClock: Sendable, Hashable {
    public var day: Int
    public var minutes: Int

    public init(day: Int, minutes: Int) {
        self.day = day
        self.minutes = minutes
    }

    /// `date` on Israel's clock, wherever the phone is: the station is there (`wallClockOf`).
    public init(_ date: Date, calendar: Calendar = IsraelTime.calendar) {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        day = parts.weekday ?? 1
        minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// Whether a station is open (`OpenState`).
public enum OpenState: Sendable, Hashable {
    /// Open now; `until` is "HH:mm", or nil when open around the clock
    case open(until: String?)
    /// Closed now; the next opening, with its day; nil when no opening is listed
    case closed(opensAt: Opening?)
    /// No entrance hours to go by
    case unknown

    public struct Opening: Sendable, Hashable {
        public var day: Int
        public var time: String

        public init(day: Int, time: String) {
            self.day = day
            self.time = time
        }
    }
}

/// How an entrance's badge reads (`OpenBadge`).
public enum OpenBadge: String, Sendable, Hashable {
    case open, closingSoon, closed
}

/// Whether a station is open from its entrances' hours, and the labels for those hours (`station-hours.ts`). Pure: the
/// clock comes in as Israel's wall clock.
public enum StationHoursLogic {
    /// An entrance closing within this many minutes is "closing soon"
    public static let closingSoonMinutes = 30

    static func minutes(of clock: String) -> Int {
        let parts = clock.split(separator: ":").map { Int($0) ?? 0 }
        return (parts.first ?? 0) * 60 + (parts.count > 1 ? parts[1] : 0)
    }

    /// The day `ahead` days after `day` (1 = Sunday … 7 = Saturday); `ahead` may be negative
    static func day(_ day: Int, after ahead: Int) -> Int {
        ((day - 1 + ahead + 7 * 7) % 7) + 1
    }

    /// Whether the row has the entrance open at `clock`, and until when (`.some(nil)`: around the clock)
    static func openUnder(_ hours: StationHours, at clock: WallClock) -> String?? {
        if hours.closed { return nil }
        if hours.allDay { return hours.days.contains(clock.day) ? .some(nil) : nil }
        guard let opensText = hours.opens, let closesText = hours.closes else { return nil }
        let opens = minutes(of: opensText)
        let closes = minutes(of: closesText)
        let spansMidnight = closes <= opens
        if hours.days.contains(clock.day) {
            let open = spansMidnight ? clock.minutes >= opens : clock.minutes >= opens && clock.minutes < closes
            if open { return .some(closesText) }
        }
        // The small hours of a span that started the day before
        if spansMidnight && hours.days.contains(day(clock.day, after: -1)) && clock.minutes < closes {
            return .some(closesText)
        }
        return nil
    }

    /// The next time any row opens at or after `clock`, looking a week ahead
    static func nextOpening(_ rows: [StationHours], at clock: WallClock) -> OpenState.Opening? {
        for ahead in 0..<7 {
            let day = day(clock.day, after: ahead)
            let candidates = rows.filter { !$0.closed && $0.days.contains(day) }
                .compactMap { $0.allDay ? "00:00" : $0.opens }
                .filter { ahead > 0 || minutes(of: $0) > clock.minutes }
                .sorted { minutes(of: $0) < minutes(of: $1) }
            if let first = candidates.first { return OpenState.Opening(day: day, time: first) }
        }
        return nil
    }

    /// Minutes from `clock` to a closing time, counting one past midnight as tomorrow's
    static func lateness(_ closes: String, at clock: WallClock) -> Int {
        let closing = minutes(of: closes)
        return closing <= clock.minutes ? closing + 24 * 60 - clock.minutes : closing - clock.minutes
    }

    /// Whether the station is open at `clock`: it is while any entrance is (`stationOpenState`).
    public static func openState(_ entrances: [StationEntrance], at clock: WallClock) -> OpenState {
        let rows = entrances.flatMap { $0.hours.filter { $0.kind == .entrance } }
        if rows.isEmpty { return .unknown }
        let open = rows.compactMap { openUnder($0, at: clock) }
        if !open.isEmpty {
            // The latest closing wins; around the clock beats them all
            if open.contains(where: { $0 == nil }) { return .open(until: nil) }
            let closings = open.compactMap(\.self)
            let latest = closings.dropFirst().reduce(closings[0]) {
                lateness($1, at: clock) > lateness($0, at: clock) ? $1 : $0
            }
            return .open(until: latest)
        }
        return .closed(opensAt: nextOpening(rows, at: clock))
    }

    /// The badge for an open state at `clock`; nil when no hours are listed (`openBadgeOf`).
    public static func badge(_ state: OpenState, at clock: WallClock) -> OpenBadge? {
        switch state {
        case .unknown: return nil
        case .closed: return .closed
        case .open(let until):
            if let until, lateness(until, at: clock) <= closingSoonMinutes { return .closingSoon }
            return .open
        }
    }

    /// The days a row applies to as ranges: [1,2,3,4,5] → "Sun–Thu", [6] → "Fri", [1,3] → "Sun, Tue"
    /// (`dayRangeLabel`). `dayName` names a day (1 = Sunday) in the rider's language.
    public static func dayRangeLabel(_ days: [Int], dayName: (Int) -> String) -> String {
        let sorted = Array(Set(days)).sorted()
        guard var start = sorted.first else { return "" }
        var end = start
        var ranges: [String] = []
        func flush() { ranges.append(start == end ? dayName(start) : "\(dayName(start))–\(dayName(end))") }
        for day in sorted.dropFirst() {
            if day == end + 1 {
                end = day
            } else {
                flush()
                start = day
                end = day
            }
        }
        flush()
        return ranges.joined(separator: ", ")
    }

    /// The rows of one kind, in the order of their first day, for a table (`hoursOfKind`).
    public static func hours(of entrance: StationEntrance, kind: StationHoursKind) -> [StationHours] {
        entrance.hours.filter { $0.kind == kind }.enumerated()
            .sorted { a, b in
                let lhs = a.element.days.min() ?? Int.max
                let rhs = b.element.days.min() ?? Int.max
                return lhs != rhs ? lhs < rhs : a.offset < b.offset
            }
            .map(\.element)
    }
}
