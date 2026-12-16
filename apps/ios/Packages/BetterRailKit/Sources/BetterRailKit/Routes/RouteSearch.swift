import Foundation

/// How a search's routes relate to the time the rider asked for (`search-routes.ts`).
public enum RouteResultType: String, Sendable, Codable, Hashable {
    case normal
    case differentDate = "different-date"
    case differentHour = "different-hour"
}

public struct RouteSearchResult: Sendable, Hashable {
    public var routes: [RouteItem]
    public var requestedTime: Date
    /// The searched day: later than `requestedTime` when that day had no trains. Its timetable can also include
    /// departures before 02:00 the following day.
    public var resolvedTime: Date
    public var resultType: RouteResultType

    public init(routes: [RouteItem], requestedTime: Date, resolvedTime: Date, resultType: RouteResultType) {
        self.routes = routes
        self.requestedTime = requestedTime
        self.resolvedTime = resolvedTime
        self.resultType = resultType
    }
}

/// An empty timetable is an expected outcome; request failures must remain errors.
public struct RoutesNotFoundError: Error, Sendable, Hashable {
    public init() {}
}

/// Finds the routes for a requested time, looking up to three days ahead (`search-routes.ts`, `RouteLogic.kt`).
public enum RouteSearch {
    /// One service day's routes for an API `yyyy-MM-dd` date and `HH:mm` hour, e.g. `RouteAPI.getRoutes`
    public typealias GetRoutes = @Sendable (_ date: String, _ hour: String) async throws -> [RouteItem]

    /// Until this hour, a train that left the evening before can still be on its way
    static let previousEveningUntilHour = 4

    public static func search(
        api: RouteAPI, originId: String, destinationId: String, requestedTime: Date
    ) async throws -> RouteSearchResult {
        try await search(requestedTime: requestedTime) { date, hour in
            try await api.getRoutes(originId: originId, destinationId: destinationId, date: date, hour: hour)
        }
    }

    /// - Throws: `RoutesNotFoundError` when none of the four days has trains, or the error of a failed request.
    public static func search(requestedTime: Date, getRoutes: GetRoutes) async throws -> RouteSearchResult {
        // The API lists trains by departure day, so a search just after midnight would lose the one the rider is on
        async let previousEvening = previousEveningRoutes(requestedTime: requestedTime, getRoutes: getRoutes)

        // Recheck the requested day on every refresh in case its timetable has recovered
        for dayOffset in 0..<4 {
            guard let resolvedTime = IsraelTime.calendar.date(byAdding: .day, value: dayOffset, to: requestedTime) else {
                continue
            }
            let (date, hour) = apiDateAndHour(resolvedTime)
            let routes = try await getRoutes(date, hour)
            // The open station's trains only fill gaps between the asked ones; alone, they aren't this day's answer
            if !routes.contains(where: { $0.alternative == nil }) { continue }

            var resultType = RouteResultType.normal
            if dayOffset > 0 {
                resultType = .differentDate
            } else if let closest = closestDeparture(to: requestedTime, in: routes),
                // Another station's train at the asked time is a train at that time: its card says where it leaves from
                abs(closest.timeIntervalSince(requestedTime)) >= 90 * 60
            {
                resultType = .differentHour
            }

            let stillRunning = dayOffset == 0 ? await previousEvening : []
            // A cancelled previous-evening fetch returns [], which would pass for a complete result
            try Task.checkCancellation()
            return RouteSearchResult(
                routes: stillRunning + routes, requestedTime: requestedTime, resolvedTime: resolvedTime,
                resultType: resultType
            )
        }
        throw RoutesNotFoundError()
    }

    /// The previous day's trains still on their way at `requestedTime`. Never fails the search: they are only a bonus.
    static func previousEveningRoutes(requestedTime: Date, getRoutes: GetRoutes) async -> [RouteItem] {
        let calendar = IsraelTime.calendar
        guard calendar.component(.hour, from: requestedTime) < previousEveningUntilHour,
            let previousDay = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: requestedTime))
        else { return [] }
        let dayStart = calendar.startOfDay(for: requestedTime)
        do {
            // The timetable API lists the whole day for any hour, and noon is the one it has most likely cached
            let routes = try await getRoutes(apiDateAndHour(previousDay).date, "12:00")
            return routes.filter { route in
                let delay = TimeInterval(route.trains.last?.delay ?? 0) * 60
                return route.departureTime < dayStart && route.arrivalTime.addingTimeInterval(delay) > requestedTime
            }
        } catch {
            return []
        }
    }

    /// date-fns `closestTo`: the first of equally close departures
    private static func closestDeparture(to time: Date, in routes: [RouteItem]) -> Date? {
        var closest: Date?
        for route in routes {
            let distance = abs(route.departureTime.timeIntervalSince(time))
            if closest.map({ distance < abs($0.timeIntervalSince(time)) }) ?? true { closest = route.departureTime }
        }
        return closest
    }

    /// `formatDateForAPI`: the Israel date (`yyyy-MM-dd`) and hour (`HH:mm`) the timetable API takes
    public static func apiDateAndHour(_ time: Date) -> (date: String, hour: String) {
        let parts = IsraelTime.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time)
        let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return (date, String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0))
    }
}
