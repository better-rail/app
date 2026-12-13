import Foundation

/// Sunday–Thursday, Friday–Saturday, or the small hours after a weekday: the timetable, and so the map, differs
/// between them (`DayType` in `rail-service-patterns.ts`).
public enum DayType: String, Codable, Sendable, Hashable, CaseIterable {
    case weekday, weekend, night

    /// When the night timetable gives way to the morning one (04:30), in minutes past midnight
    public static let nightUntilMinutes = 4 * 60 + 30

    /// The timetable that applies at `now` on Israel's clock (`currentDayType`). The service day rolls over at 03:00,
    /// so a Thursday's last trains are still weekday service; the small hours after Sunday–Thursday are the night's.
    public static func current(now: Date = .now) -> DayType {
        let calendar = IsraelTime.calendar
        let weekday = calendar.component(.weekday, from: now) - 1
        let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        if weekday >= 1 && weekday <= 5 && minutes < nightUntilMinutes { return .night }
        let serviceDay = calendar.component(.weekday, from: now.addingTimeInterval(-3 * 60 * 60)) - 1
        return serviceDay == 5 || serviceDay == 6 ? .weekend : .weekday
    }
}

/// A line of the Service Status catalogue (`RailLine` in `rail-lines.ts`): Israel Railways publishes no numbering, so
/// this follows the community "Line Explorer" map. The server groups live trains by the same catalogue.
public struct RailLine: Codable, Sendable, Hashable, Identifiable {
    public enum BadgeStyle: String, Codable, Sendable, Hashable {
        case solid, outline
    }

    public struct Names: Codable, Sendable, Hashable {
        public var he: String
        public var en: String
        public var ar: String
        public var ru: String

        public init(he: String, en: String, ar: String, ru: String) {
            self.he = he
            self.en = en
            self.ar = ar
            self.ru = ru
        }

        public subscript(language: AppLanguage) -> String {
            switch language {
            case .hebrew: he
            case .english: en
            case .arabic: ar
            case .russian: ru
            }
        }
    }

    public var id: String
    /// The number shown in the line's badge (the catalogue id is not always the public number)
    public var badge: String
    /// "#RRGGBB"
    public var color: String
    public var textColor: String
    public var badgeStyle: BadgeStyle
    public var name: Names
    /// Ordered corridor, first terminus to last
    public var stationIds: [String]

    public init(
        id: String, badge: String, color: String, textColor: String, badgeStyle: BadgeStyle, name: Names,
        stationIds: [String]
    ) {
        self.id = id
        self.badge = badge
        self.color = color
        self.textColor = textColor
        self.badgeStyle = badgeStyle
        self.name = name
        self.stationIds = stationIds
    }
}

/// Where a line calls, runs through or ends short of its terminus (a line-station pair).
public struct LineStation: Codable, Sendable, Hashable {
    public var lineId: String
    public var stationId: String

    public init(lineId: String, stationId: String) {
        self.lineId = lineId
        self.stationId = stationId
    }
}

/// A day type's service pattern, from the timetable (`ServicePattern`).
public struct ServicePattern: Codable, Sendable, Hashable {
    /// The lines that run at all
    public var lines: [String]
    /// Stations a fifth or more of a line's passing trains run through
    public var irregular: [LineStation]
    /// Stations short of a line's ends where a tenth or more of its trains terminate
    public var terminals: [LineStation]
    /// Stations the line runs through without calling at all
    public var skipped: [LineStation]

    public init(lines: [String], irregular: [LineStation] = [], terminals: [LineStation] = [], skipped: [LineStation] = [])
    {
        self.lines = lines
        self.irregular = irregular
        self.terminals = terminals
        self.skipped = skipped
    }
}

/// The line catalogue and the service patterns, from the kit's `rail-lines.json` (`rail-lines.ts`,
/// `rail-service-patterns.ts`).
// TODO(rail-lines.json): the file is a provisional export of the RN data until packages/rail-lines/scripts/export.ts
// writes it through the generator; reconcile the field names (and read the map model from it) then.
public struct RailLines: Sendable {
    /// In catalogue order
    public let lines: [RailLine]
    public let servicePatterns: [DayType: ServicePattern]
    private let byId: [String: RailLine]

    public init(lines: [RailLine], servicePatterns: [DayType: ServicePattern]) {
        self.lines = lines
        self.servicePatterns = servicePatterns
        byId = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public subscript(id: String) -> RailLine? { byId[id] }

    public func pattern(_ dayType: DayType) -> ServicePattern {
        servicePatterns[dayType] ?? ServicePattern(lines: [])
    }

    /// The kit's bundled `rail-lines.json`, decoded once; empty when it can't be read.
    public static let bundled: RailLines = (try? load(from: .module)) ?? RailLines(lines: [], servicePatterns: [:])

    public static func load(from bundle: Bundle) throws -> RailLines {
        guard let url = bundle.url(forResource: "rail-lines", withExtension: "json") else {
            throw StationsError.resourceMissing
        }
        return try decode(Data(contentsOf: url))
    }

    public static func decode(_ data: Data) throws -> RailLines {
        struct File: Decodable {
            var lines: [RailLine]
            var servicePatterns: [String: ServicePattern]
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        var patterns: [DayType: ServicePattern] = [:]
        for (key, pattern) in file.servicePatterns {
            if let dayType = DayType(rawValue: key) { patterns[dayType] = pattern }
        }
        return RailLines(lines: file.lines, servicePatterns: patterns)
    }
}
