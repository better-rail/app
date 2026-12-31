import BetterRailKit
import Foundation

/// A part of the day, as riders speak of it. The announced hours are often only how a feed writes "Saturday night", so
/// no clock time is shown.
enum DayPart: String, Comparable {
    case morning, noon, afternoon, evening, night

    init(minutes: Int, isSaturday: Bool) {
        self =
            switch minutes {
            case ..<(4 * 60), (22 * 60)...: .night
            case ..<(12 * 60): .morning
            case ..<(14 * 60): .noon
            // Saturday's trains start in the evening, which the feed has begin at 16:00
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

/// A day of service, with the part of it where that says something
struct ServiceMoment: Equatable {
    /// The day's midnight
    var day: Date
    var part: DayPart?
}

/// When an announced change is in force, as short as it can be said. A day's service runs into the small hours of the
/// next, which are the night of the day before.
enum ServiceDates: Equatable {
    /// In force with no end in sight: "Since Sat, 26 Dec"
    case since(Date)
    /// In force: "Until Fri, 8 Jan"
    case until(ServiceMoment)
    /// To come, with no end: "From Sun, 10 Jan"
    case from(ServiceMoment)
    /// To come, on one day of service: "Fri, 8 Jan", "Sat evening, 2 Jan"
    case on(ServiceMoment)
    /// To come, through some of one day: "Fri, 8 Jan, morning–noon"
    case within(Date, DayPart, DayPart)
    /// To come: "Fri, 8 Jan – Sat evening, 9 Jan"
    case range(ServiceMoment, ServiceMoment)

    /// Nothing when it says neither start nor end
    init?(from: Date?, to: Date?, isCurrent: Bool) {
        guard let to else {
            guard let from else { return nil }
            self = isCurrent ? .since(IsraelTime.calendar.startOfDay(for: from)) : .from(Self.start(from))
            return
        }
        let end = Self.end(to)
        guard let from else {
            self = .until(end)
            return
        }
        var start = Self.start(from)
        // From midnight into the small hours: all of it is the night before
        if end.day < start.day { start = ServiceMoment(day: end.day, part: .night) }
        let isOneDay = start.day == end.day

        if isCurrent {
            // "Until Saturday" says little on that Saturday's evening
            self = .until(isOneDay && start.part != nil && end.part == nil ? ServiceMoment(day: end.day, part: .night) : end)
        } else if !isOneDay {
            self = .range(start, end)
        } else if start.part == nil, end.part == nil {
            self = .on(start)
        } else {
            let (first, last) = (start.part ?? .morning, end.part ?? .night)
            // An evening goes on into the night
            self = first >= last || first == .evening ? .on(ServiceMoment(day: start.day, part: first)) : .within(start.day, first, last)
        }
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
