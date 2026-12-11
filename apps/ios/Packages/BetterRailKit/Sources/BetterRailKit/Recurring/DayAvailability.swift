import Foundation

/// Which weekdays have a train at a recurring ride's departure time (`day-availability.ts`).
///
/// The server starts the train leaving within 5 minutes of the saved time (`findTravel` in apps/api), so a weekday
/// without one would never start. The sheet disables those days. One week can be a holiday, so a day counts as without
/// a train only when the next two of it both have none.
public struct DayAvailability: Sendable {
    /// A service day's routes (`RouteAPI.getRoutes`): origin, destination, yyyy-MM-dd, HH:mm, via station.
    public typealias RouteSearch = @Sendable (String, String, String, String, String?) async throws -> [RouteItem]

    /// Same tolerance the server uses to match the ride to a train
    static let departureTolerance: TimeInterval = 5 * 60
    /// Search from a little before the departure, so a train a few minutes early is in the results
    static let searchLead: TimeInterval = 30 * 60

    public var search: RouteSearch

    public init(search: @escaping RouteSearch) {
        self.search = search
    }

    public init(routeAPI: RouteAPI) {
        search = { origin, destination, date, hour, via in
            try await routeAPI.getRoutes(
                originId: origin, destinationId: destination, date: date, hour: hour, viaStation: via
            )
        }
    }

    /// Whether one of the departures is within the tolerance of `departureAt`.
    public static func hasTrainAround(_ departures: [Date], departureAt: Date) -> Bool {
        departures.contains { abs($0.timeIntervalSince(departureAt)) <= departureTolerance }
    }

    /// The ride's departure on each weekday (index = weekday, 0 = Sunday), from `now` on (today included), `weeksAhead`
    /// weeks later, on Israel's clock. Nil for a malformed "HH:mm".
    public static func weekdayDepartures(now: Date, departureTime: String, weeksAhead: Int = 0) -> [Date]? {
        let parts = departureTime.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]) else { return nil }
        let calendar = IsraelTime.calendar
        let today = calendar.startOfDay(for: now)
        let todayIndex = calendar.component(.weekday, from: now) - 1
        var departures: [Date] = []
        for day in 0..<7 {
            let offset = (day - todayIndex + 7) % 7 + weeksAhead * 7
            guard let date = calendar.date(byAdding: .day, value: offset, to: today),
                let departure = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
            else { return nil }
            departures.append(departure)
        }
        return departures
    }

    /// Whether a train leaves within the tolerance of `departureAt` (`hasTrain`).
    public func hasTrain(originId: String, destinationId: String, departureAt: Date, viaStationId: Int?) async throws
        -> Bool
    {
        let date = IsraelTimeKeys.dayString(departureAt)
        let searchFrom = departureAt.addingTimeInterval(-Self.searchLead)
        // Past midnight the search starts at the day's beginning instead
        let hour = IsraelTimeKeys.dayString(searchFrom) == date ? IsraelTimeKeys.timeString(searchFrom) : "00:00"
        let routes = try await search(originId, destinationId, date, hour, viaStationId.map(String.init))
        return Self.hasTrainAround(routes.map(\.departureTime), departureAt: departureAt)
    }

    /// For each weekday: true when it has a train at the departure time, false when it doesn't this week nor the next,
    /// nil when the timetable couldn't be read (the day stays available) (`useDayAvailability`).
    public func availability(
        originId: String, destinationId: String, departureTime: String, viaStationId: Int?, now: Date
    ) async -> [Bool?] {
        guard let thisWeek = Self.weekdayDepartures(now: now, departureTime: departureTime),
            let nextWeek = Self.weekdayDepartures(now: now, departureTime: departureTime, weeksAhead: 1)
        else { return Array(repeating: nil, count: 7) }

        return await withTaskGroup(of: (Int, Bool?).self) { group in
            for day in 0..<7 {
                group.addTask {
                    do {
                        if try await hasTrain(
                            originId: originId, destinationId: destinationId, departureAt: thisWeek[day],
                            viaStationId: viaStationId
                        ) {
                            return (day, true)
                        }
                        let next = try await hasTrain(
                            originId: originId, destinationId: destinationId, departureAt: nextWeek[day],
                            viaStationId: viaStationId
                        )
                        return (day, next)
                    } catch {
                        return (day, nil)
                    }
                }
            }
            var result = [Bool?](repeating: nil, count: 7)
            for await (day, value) in group { result[day] = value }
            return result
        }
    }
}
