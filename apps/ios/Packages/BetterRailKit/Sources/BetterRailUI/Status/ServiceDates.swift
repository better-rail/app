import BetterRailKit
import Foundation

/// A part of the day, as riders speak of it: for an hour Israel Railways didn't give, which is only how our server writes
/// "Saturday night"
enum DayPart: String, Comparable {
    case morning, noon, afternoon, evening, night

    init(minutes: Int, isSaturday: Bool) {
        self =
            switch minutes {
            case ..<(4 * 60), (22 * 60)...: .night
            case ..<(12 * 60): .morning
            case ..<(14 * 60): .noon
            // Saturday's trains start in the evening, which our server has begin at 16:00
            case ..<((isSaturday ? 16 : 18) * 60): .afternoon
            default: .evening
            }
    }

    private var order: Int {
        switch self {
        case .morning: 0
        case .noon: 1
        case .afternoon: 2
        case .evening: 3
        case .night: 4
        }
    }

    static func < (left: DayPart, right: DayPart) -> Bool { left.order < right.order }
}

/// A day of service, with the part of it where that says something, or a day with the hour Israel Railways gave
struct ServiceMoment: Equatable {
    /// The day's midnight
    var day: Date
    var part: DayPart?
    /// "HH:mm"
    var time: String?
}

/// When an announced change is in force, as short as it can be said. A day's service runs into the small hours of the
/// next, which are the night of the day before.
enum ServiceDates: Equatable {
    /// In force with no end in sight: "Since Sat, 26 Dec"
    case since(ServiceMoment)
    /// In force: "Until Fri, 8 Jan", "Until Fri, 8 Jan 14:30"
    case until(ServiceMoment)
    /// To come, with no end: "From Sun, 10 Jan"
    case from(ServiceMoment)
    /// To come, on one day of service: "Fri, 8 Jan", "Sat evening, 2 Jan"
    case on(ServiceMoment)
    /// To come, through some of one day: "Fri, 8 Jan, morning–noon"
    case within(Date, DayPart, DayPart)
    /// To come, between two hours given of one day: "Thu, 7 Jan 20:00–23:30"
    case hours(Date, String, String)
    /// To come, from the hour given through that day's service: "Thu, 7 Jan from 22:00"
    case after(Date, String)
    /// To come, until the hour given that day: "Fri, 8 Jan until 12:00"
    case before(ServiceMoment, String)
    /// To come: "Fri, 8 Jan – Sat evening, 9 Jan"
    case range(ServiceMoment, ServiceMoment)

    /// Nothing when it says neither start nor end
    /// - Parameters:
    ///   - isFromGiven: Israel Railways gave the hour of `from`
    ///   - isToGiven: and that of `to`
    init?(from: Date?, to: Date?, isFromGiven: Bool = false, isToGiven: Bool = false, isCurrent: Bool) {
        let givenStart = isFromGiven ? from.map(Self.given) : nil
        let givenEnd = isToGiven ? to.map(Self.given) : nil
        guard let to else {
            guard let from else { return nil }
            self = isCurrent
                ? .since(givenStart ?? ServiceMoment(day: IsraelTime.calendar.startOfDay(for: from)))
                : .from(givenStart ?? Self.start(from))
            return
        }
        let end = Self.end(to)
        guard let from else {
            self = .until(givenEnd ?? end)
            return
        }
        var start = Self.start(from)
        // From midnight into the small hours: all of it is the night before
        if end.day < start.day { start = ServiceMoment(day: end.day, part: .night) }
        let isOneDay = start.day == end.day

        if isCurrent, let givenEnd {
            self = .until(givenEnd)
        } else if isCurrent {
            // "Until Saturday" says little on that Saturday's evening
            self = .until(isOneDay && start.part != nil && end.part == nil ? ServiceMoment(day: end.day, part: .night) : end)
        } else if let givenStart, let givenEnd, let first = givenStart.time, let last = givenEnd.time, givenStart.day == givenEnd.day {
            self = .hours(givenStart.day, first, last)
        } else if let givenStart, givenEnd == nil, isOneDay, let time = givenStart.time {
            self = .after(givenStart.day, time)
        } else if let givenEnd, givenStart == nil, givenEnd.day == start.day, let time = givenEnd.time {
            self = .before(start, time)
        } else if givenStart != nil || givenEnd != nil || !isOneDay {
            self = .range(givenStart ?? start, givenEnd ?? end)
        } else if start.part == nil, end.part == nil {
            self = .on(start)
        } else {
            let (first, last) = (start.part ?? .morning, end.part ?? .night)
            // An evening goes on into the night
            self = first >= last || first == .evening ? .on(ServiceMoment(day: start.day, part: first)) : .within(start.day, first, last)
        }
    }

    private static func given(_ date: Date) -> ServiceMoment {
        let (day, minutes) = split(date)
        return ServiceMoment(day: day, time: String(format: "%02d:%02d", minutes / 60, minutes % 60))
    }

    private static func start(_ date: Date) -> ServiceMoment {
        let (day, minutes) = split(date)
        // Midnight, or the first trains: the whole day
        if minutes <= 1 || (4 * 60..<6 * 60).contains(minutes) { return ServiceMoment(day: day) }
        return ServiceMoment(day: minutes < 4 * 60 ? dayBefore(day) : day, part: part(day, minutes))
    }

    private static func end(_ date: Date) -> ServiceMoment {
        let (day, minutes) = split(date)
        if minutes <= 4 * 60 { return ServiceMoment(day: dayBefore(day)) }
        // "Until 23:59" is the whole day
        return ServiceMoment(day: day, part: minutes >= 23 * 60 + 30 ? nil : part(day, minutes))
    }

    private static func split(_ date: Date) -> (day: Date, minutes: Int) {
        let clock = IsraelTime.calendar.dateComponents([.hour, .minute], from: date)
        return (IsraelTime.calendar.startOfDay(for: date), (clock.hour ?? 0) * 60 + (clock.minute ?? 0))
    }

    private static func part(_ day: Date, _ minutes: Int) -> DayPart {
        DayPart(minutes: minutes, isSaturday: IsraelTime.calendar.component(.weekday, from: day) == 7)
    }

    private static func dayBefore(_ day: Date) -> Date { IsraelTime.calendar.date(byAdding: .day, value: -1, to: day) ?? day }
}
