import Foundation

/// The next trains from a time, for Siri. Native only: RN has no equivalent.
public enum NextDepartures {
    /// The routes still to leave at `time` by their expected departure, until `limit` running ones; cancelled ones in
    /// between are kept, so they can be reported. Rolls over to the following service days while a day has no running
    /// train left, for up to `days` days; empty when none of them has trains.
    public static func find(
        after time: Date, limit: Int = 3, days: Int = 4, getRoutes: RouteSearch.GetRoutes
    ) async throws -> [RouteItem] {
        var searchTime = time
        var found: [RouteItem] = []
        for _ in 0..<days {
            guard let result = try await search(searchTime, getRoutes: getRoutes) else { return found }
            let upcoming = upcoming(result.routes, after: time, limit: limit)
            if upcoming.contains(where: { !$0.isCancelled }) { return upcoming }
            // Only cancelled trains: keep them to report, unless a later day runs
            if found.isEmpty { found = upcoming }
            guard
                let nextDay = IsraelTime.calendar.date(
                    byAdding: .day, value: 1, to: IsraelTime.calendar.startOfDay(for: result.resolvedTime))
            else { break }
            searchTime = nextDay
        }
        return found
    }

    /// When the route's first train is expected to leave its boarding station
    public static func expectedDeparture(_ route: RouteItem) -> Date {
        let delay = route.trains.first?.departureDelay ?? route.delay
        return route.departureTime.addingTimeInterval(TimeInterval(delay) * 60)
    }

    /// When the route is expected to reach its destination
    public static func expectedArrival(_ route: RouteItem) -> Date {
        let delay = route.trains.last?.arrivalDelay ?? route.delay
        return route.arrivalTime.addingTimeInterval(TimeInterval(delay) * 60)
    }

    static func upcoming(_ routes: [RouteItem], after time: Date, limit: Int) -> [RouteItem] {
        let left = routes.filter { expectedDeparture($0) >= time }.sorted { expectedDeparture($0) < expectedDeparture($1) }
        var result: [RouteItem] = []
        var running = 0
        for route in left where running < limit {
            result.append(route)
            if !route.isCancelled { running += 1 }
        }
        return result
    }

    private static func search(_ time: Date, getRoutes: RouteSearch.GetRoutes) async throws -> RouteSearchResult? {
        do {
            return try await RouteSearch.search(requestedTime: time, getRoutes: getRoutes)
        } catch is RoutesNotFoundError {
            return nil
        }
    }
}
