import Foundation

/// Israel's wall clock: the day of the week (1 = Sunday … 7 = Saturday) and minutes past midnight
/// (`station-hours.ts`). The station is in Israel, so the same answer comes out wherever the phone is.
public struct WallClock: Sendable, Hashable {
    public var day: Int
    public var minutes: Int

    public init(day: Int, minutes: Int) {
        self.day = day
        self.minutes = minutes
    }

    /// `wallClockOf`, for an instant read on Israel's clock
    public init(_ date: Date, calendar: Calendar = IsraelTime.calendar) {
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        self.init(day: parts.weekday ?? 1, minutes: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }

    /// Minutes past midnight of an "HH:mm"; nil for anything else
    static func minutes(of clock: String) -> Int? {
        let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        return hour * 60 + minute
    }

    /// The day `ahead` days after `day`; `ahead` may be negative
    static func day(_ day: Int, ahead: Int) -> Int { ((day - 1 + ahead + 7 * 7) % 7) + 1 }

    /// Minutes from now to a closing time, counting one past midnight as tomorrow's
    func minutes(until closes: String) -> Int? {
        WallClock.minutes(of: closes).map { $0 <= minutes ? $0 + 24 * 60 - minutes : $0 - minutes }
    }
}

/// Whether a station (or one entrance) is open, from the entrances' own opening hours
public enum OpenState: Sendable, Hashable {
    /// When a closed station opens next, with its day when that isn't today
    public struct Opening: Sendable, Hashable {
        public var day: Int
        /// "HH:mm"
        public var time: String

        public init(day: Int, time: String) {
            self.day = day
            self.time = time
        }
    }

    /// Open now; `until` is "HH:mm", or nil when open around the clock
    case open(until: String?)
    /// Closed now; `opensAt` is nil when no opening is listed
    case closed(opensAt: Opening?)
    /// No entrance hours to go by
    case unknown

    /// An entrance closing within this many minutes is "closing soon" (`CLOSING_SOON_MINUTES`)
    public static let closingSoonMinutes = 30

    /// How the badge reads at `clock`; nil when there are no hours to go by (`openBadgeOf`)
    public func badge(at clock: WallClock) -> OpenBadge? {
        switch self {
        case .unknown: return nil
        case .closed: return .closed
        case .open(let until):
            guard let until, let left = clock.minutes(until: until) else { return .open }
            return left <= Self.closingSoonMinutes ? .closingSoon : .open
        }
    }
}

public enum OpenBadge: String, Sendable, Hashable {
    case open, closingSoon, closed
}

extension StationHours {
    /// Whether this row has the entrance open at `clock`, and until when: `.some(nil)` is around the clock
    func openUntil(at clock: WallClock) -> String?? {
        if closed { return nil }
        if allDay { return days.contains(clock.day) ? .some(nil) : nil }
        guard let opens, let closes, let from = WallClock.minutes(of: opens), let to = WallClock.minutes(of: closes)
        else { return nil }
        let spansMidnight = to <= from
        if days.contains(clock.day), spansMidnight ? clock.minutes >= from : clock.minutes >= from && clock.minutes < to {
            return closes
        }
        // The small hours of a span that started the day before
        if spansMidnight, days.contains(WallClock.day(clock.day, ahead: -1)), clock.minutes < to { return closes }
        return nil
    }

    /// The days a row applies to as ranges: [1, 2, 3, 4, 5] → "Sun–Thu", [6] → "Fri", [1, 3] → "Sun, Tue"
    /// (`dayRangeLabel`).
    /// - Parameter dayName: names a day (1 = Sunday) in the rider's language
    public static func dayRangeLabel(_ days: [Int], dayName: (Int) -> String) -> String {
        let sorted = Set(days).sorted()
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

    public func dayRangeLabel(dayName: (Int) -> String) -> String { Self.dayRangeLabel(days, dayName: dayName) }
}

extension StationEntrance {
    /// The rows of one kind, in the order of their first day, for a table (`hoursOfKind`)
    public func hours(of kind: StationHoursKind) -> [StationHours] {
        hours.filter { $0.kind == kind }.enumerated()
            .sorted { a, b in
                let (first, second) = (a.element.days.min() ?? .max, b.element.days.min() ?? .max)
                return first == second ? a.offset < b.offset : first < second
            }
            .map(\.element)
    }

    /// Whether this entrance is open at `clock`
    public func openState(at clock: WallClock) -> OpenState { [self].openState(at: clock) }
}

extension Sequence<StationEntrance> {
    /// Whether the station is open at `clock`: it is while any entrance is. The ticket office's and the
    /// customer-service desk's hours don't count (`stationOpenState`).
    public func openState(at clock: WallClock) -> OpenState {
        let rows = flatMap { $0.hours.filter { $0.kind == .entrance } }
        if rows.isEmpty { return .unknown }
        let open = rows.compactMap { $0.openUntil(at: clock) }
        guard !open.isEmpty else { return .closed(opensAt: Self.nextOpening(rows, after: clock)) }
        // The latest closing wins; around the clock beats them all
        let closings = open.compactMap(\.self)
        if closings.count < open.count { return .open(until: nil) }
        let latest = closings.reduce(closings[0]) { latest, closing in
            (clock.minutes(until: closing) ?? 0) > (clock.minutes(until: latest) ?? 0) ? closing : latest
        }
        return .open(until: latest)
    }

    /// The next time any of `rows` opens after `clock`, looking a week ahead
    private static func nextOpening(_ rows: [StationHours], after clock: WallClock) -> OpenState.Opening? {
        for ahead in 0..<7 {
            let day = WallClock.day(clock.day, ahead: ahead)
            let first =
                rows
                .filter { !$0.closed && $0.days.contains(day) }
                .compactMap { row -> (time: String, minutes: Int)? in
                    guard let time = row.allDay ? "00:00" : row.opens, let minutes = WallClock.minutes(of: time)
                    else { return nil }
                    return (time, minutes)
                }
                .filter { ahead > 0 || $0.minutes > clock.minutes }
                .min { $0.minutes < $1.minutes }
            if let first { return OpenState.Opening(day: day, time: first.time) }
        }
        return nil
    }
}
