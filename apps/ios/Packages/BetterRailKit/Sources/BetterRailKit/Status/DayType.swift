import Foundation

/// Sunday–Thursday, Friday–Saturday, or the small hours after a weekday: the timetable differs between them
/// (`DayType` in `rail-service-patterns.ts`). The cases are in the order the status screen offers them (`DAY_TYPES`).
public enum DayType: String, Sendable, Hashable, Codable, CaseIterable {
    case weekday, weekend, night
}

/// Where a line calls, runs through or ends short of its terminus
public struct LineStation: Sendable, Hashable, Decodable {
    public var lineId: String
    public var stationId: String
}

/// What runs on one day type's timetable
public struct ServicePattern: Sendable, Hashable, Decodable {
    /// The lines that run at all
    public var lines: [String]
    /// Stations a fifth or more of a line's passing trains run through
    public var irregular: [LineStation]
    /// Stations short of a line's ends where a tenth or more of its trains terminate
    public var terminals: [LineStation]
    /// Stations the line runs through without calling at all
    public var skipped: [LineStation]
}

/// The service patterns per day type, from the timetable (`SERVICE_PATTERNS`), as the catalogue in use has them
public enum ServicePatterns {
    public static func pattern(for dayType: DayType) -> ServicePattern {
        RailCatalogue.current.lines.pattern(for: dayType)
    }
}

extension RailLines {
    /// The lines that call at the station on the day's timetable, not the ones that only run through it, in catalogue
    /// order (`linesCallingAt` in `station-status.ts`)
    public static func calling(at stationId: String, on dayType: DayType) -> [RailLine] {
        let pattern = ServicePatterns.pattern(for: dayType)
        let skipped = Set(pattern.skipped.filter { $0.stationId == stationId }.map(\.lineId))
        return all.filter { pattern.lines.contains($0.id) && $0.calls(at: stationId) && !skipped.contains($0.id) }
    }

    /// The lines that call at the station on any of the timetables, in catalogue order: the ones its alerts can be
    /// limited to (`alertLinesFor` in `station-alerts-lines.ts`)
    public static func callingOnAnyDay(at stationId: String) -> [RailLine] {
        let ids = Set(DayType.allCases.flatMap { calling(at: stationId, on: $0).map(\.id) })
        return all.filter { ids.contains($0.id) }
    }

    /// The lines whose only trains calling at the station are the night's: by day and at the weekend they run through
    /// it, as Nahariya – Modi'in does at Hadera West. The alerts' list of lines says so on them.
    public static func callingOnlyAtNight(at stationId: String) -> Set<String> {
        let byDay = [DayType.weekday, .weekend].flatMap { calling(at: stationId, on: $0).map(\.id) }
        return Set(calling(at: stationId, on: .night).map(\.id)).subtracting(byDay)
    }
}

extension DayType {
    /// When the night timetable gives way to the morning one (04:30), in minutes past midnight
    /// (`NIGHT_UNTIL_MINUTES`)
    public static let nightUntilMinutes = 4 * 60 + 30

    /// Which timetable applies at `now`, on Israel's clock: the night trains in the small hours after a
    /// Sunday–Thursday, else Friday and Saturday or the rest of the week. The service day rolls over at 03:00, so a
    /// Saturday's last trains still count as the weekend (`currentDayType` in `rail-map-model.ts`).
    public static func current(at now: Date = Date()) -> DayType {
        let calendar = IsraelTime.calendar
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        // Calendar's weekday: 1 = Sunday … 7 = Saturday
        let weekday = parts.weekday ?? 1
        if (2...6).contains(weekday), (parts.hour ?? 0) * 60 + (parts.minute ?? 0) < nightUntilMinutes { return .night }
        let serviceDay = calendar.component(.weekday, from: now.addingTimeInterval(-3 * 60 * 60))
        return serviceDay == 6 || serviceDay == 7 ? .weekend : .weekday
    }

    /// The timetable a line is shown on: today's if it runs on it, else the first it runs on (`dayTypeForLine` in
    /// `day-type.ts`)
    public static func forLine(_ lineId: String, at now: Date = Date()) -> DayType {
        let today = current(at: now)
        func runs(on type: DayType) -> Bool { ServicePatterns.pattern(for: type).lines.contains(lineId) }
        if runs(on: today) { return today }
        return allCases.first(where: runs) ?? today
    }

    /// The timetable a station is shown on: today's if a line calls there on it, else the first one does
    /// (`dayTypeForStation` in `day-type.ts`)
    public static func forStation(_ stationId: String, at now: Date = Date()) -> DayType {
        let today = current(at: now)
        func served(on type: DayType) -> Bool { !RailLines.calling(at: stationId, on: type).isEmpty }
        if served(on: today) { return today }
        return allCases.first(where: served) ?? today
    }
}
