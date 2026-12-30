import Foundation

/// What the route list looks up as it scrolls, worked out in one pass when its rows change: each row's id, place and
/// day, the days' sections and their hour indexes. A row crossing the top of the list then costs a few lookups, not a
/// pass over the list. Every answer is the one `RouteList` gives for the same rows.
public struct RouteListIndex: Sendable {
    /// A row under a day's date header, and its place in the list
    public struct Row: Sendable, Identifiable {
        public let id: String
        public let index: Int
        public let item: RouteListItem
    }

    /// A day's date header and the rows under it
    public struct Section: Sendable, Identifiable {
        /// The date header's
        public let id: String
        public let day: Date
        public let headerIndex: Int
        public fileprivate(set) var rows: [Row]
    }

    public let data: [RouteListItem]
    /// organize() always starts with a header; a row before one is never expected, and is in no section
    public let sections: [Section]
    private let ids: [String]
    private let indexById: [String: Int]
    private let days: [Date?]
    /// The first route from each row down
    private let routesBelow: [(departure: Date, hour: Int)?]
    /// Keyed by day; routes before any date header are under nil
    private let hourIndexes: [Date?: [HourIndexEntry]]

    public init(_ data: [RouteListItem]) {
        let calendar = IsraelTime.calendar
        var ids: [String] = []
        ids.reserveCapacity(data.count)
        var indexById: [String: Int] = [:]
        indexById.reserveCapacity(data.count)
        var sections: [Section] = []
        var days = [Date?](repeating: nil, count: data.count)
        var routesBelow = [(departure: Date, hour: Int)?](repeating: nil, count: data.count)
        var hourIndexes: [Date?: [HourIndexEntry]] = [:]
        var current: Date?
        for (index, item) in data.enumerated() {
            let id = item.id
            ids.append(id)
            // Ids are unique; were two rows to share one, the first keeps it
            if indexById[id] == nil { indexById[id] = index }
            switch item {
            case .dateHeader(let day):
                days[index] = day
                current = day
                sections.append(Section(id: id, day: day, headerIndex: index, rows: []))
                continue
            case .route(let route):
                days[index] = calendar.startOfDay(for: route.trains.first?.departureTime ?? route.departureTime)
                let hour = calendar.component(.hour, from: route.departureTime)
                routesBelow[index] = (route.departureTime, hour)
                // As `RouteList.hourIndex`: an hour is listed once, at its first route
                if hourIndexes[current]?.last.map({ hour > $0.hour }) ?? true {
                    hourIndexes[current, default: []].append(HourIndexEntry(hour: hour, index: index))
                }
            case .alternativeHeader: break
            }
            if !sections.isEmpty { sections[sections.count - 1].rows.append(Row(id: id, index: index, item: item)) }
        }
        for index in data.indices.reversed() where index + 1 < data.count {
            // A night trains' banner is on its first train's day
            if case .alternativeHeader = data[index] { days[index] = days[index + 1] }
            if routesBelow[index] == nil { routesBelow[index] = routesBelow[index + 1] }
        }
        self.data = data
        self.sections = sections
        self.ids = ids
        self.indexById = indexById
        self.days = days
        self.routesBelow = routesBelow
        self.hourIndexes = hourIndexes
    }

    /// `data[index].id`, without making the string again
    public func id(at index: Int) -> String { ids[index] }

    /// The topmost of the rows with these ids
    public func topIndex(of ids: [String]) -> Int? {
        var top: Int?
        for id in ids {
            if let index = indexById[id], top.map({ index < $0 }) ?? true { top = index }
        }
        return top
    }

    /// The day a row is on; a night trains' banner is on its first train's
    public func day(at index: Int) -> Date? {
        days.indices.contains(index) ? days[index] : nil
    }

    /// The day at the top of the list, with `topIndex` its first row in view; never a day before `searchedDay` (the
    /// evening before, which isn't indexed)
    public func topDay(topIndex: Int?, from searchedDay: Date) -> Date? {
        if let topIndex, let day = day(at: topIndex), day >= searchedDay { return day }
        return sections.first { $0.day >= searchedDay }?.day
    }

    /// `RouteList.topHour`
    public func topHour(topIndex: Int?, from searchedDay: Date) -> Int? {
        guard let topIndex, routesBelow.indices.contains(topIndex), let route = routesBelow[topIndex],
            route.departure >= searchedDay
        else { return nil }
        return route.hour
    }

    /// `RouteList.hourIndex`
    public func hourIndex(day: Date?) -> [HourIndexEntry] {
        hourIndexes[day] ?? []
    }
}
