import Foundation

/// What the route list looks up as it scrolls, worked out once when its rows change: each row's place and day, the
/// days' sections and their hour indexes. A row crossing the top of the list then costs a few lookups, not a pass
/// over the list.
public struct RouteListIndex: Sendable {
    /// A row under a day's date header, and its place in the list
    public struct Row: Sendable, Identifiable {
        public let id: String
        public let index: Int
        public let item: RouteListItem
    }

    /// A day's date header and the rows under it
    public struct Section: Sendable {
        /// The date header's. The list keys its sections by day, so this isn't `Identifiable`.
        public let id: String
        public let day: Date
        public fileprivate(set) var rows: [Row]
    }

    public let data: [RouteListItem]
    /// organize() always starts with a header; a row before one is never expected, and is in no section
    public let sections: [Section]
    private let indexById: [String: Int]
    private let days: [Date?]
    /// Keyed by day; routes before any date header are under nil
    private let hourIndexes: [Date?: [HourIndexEntry]]

    public init(_ data: [RouteListItem]) {
        var indexById: [String: Int] = [:]
        indexById.reserveCapacity(data.count)
        var sections: [Section] = []
        var days = [Date?](repeating: nil, count: data.count)
        for (index, item) in data.enumerated() {
            let id = item.id
            // Ids are unique; were two rows to share one, the first keeps it
            if indexById[id] == nil { indexById[id] = index }
            switch item {
            case .dateHeader(let day):
                days[index] = day
                sections.append(Section(id: id, day: day, rows: []))
                continue
            case .route(let route):
                days[index] = IsraelTime.calendar.startOfDay(
                    for: route.trains.first?.departureTime ?? route.departureTime)
            case .alternativeHeader: break
            }
            if !sections.isEmpty { sections[sections.count - 1].rows.append(Row(id: id, index: index, item: item)) }
        }
        // A night trains' banner is on its first train's day
        for index in data.indices.dropLast().reversed() {
            if case .alternativeHeader = data[index] { days[index] = days[index + 1] }
        }
        let headerDays: [Date?] = [nil] + sections.map(\.day)
        self.data = data
        self.sections = sections
        self.indexById = indexById
        self.days = days
        hourIndexes = Dictionary(
            headerDays.map { ($0, RouteList.hourIndex(data, day: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// The topmost of the rows with these ids
    public func topIndex(of ids: [String]) -> Int? {
        ids.compactMap { indexById[$0] }.min()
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

    /// `RouteList.topHour`, which stops at the first route from the row down
    public func topHour(topIndex: Int?, from searchedDay: Date) -> Int? {
        topIndex.flatMap { RouteList.topHour(data, topIndex: $0, from: searchedDay) }
    }

    /// `RouteList.hourIndex`
    public func hourIndex(day: Date?) -> [HourIndexEntry] {
        hourIndexes[day] ?? []
    }
}
