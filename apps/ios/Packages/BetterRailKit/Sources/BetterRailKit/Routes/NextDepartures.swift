import Foundation

/// The next trains from a time, for Siri. Native only: RN has no equivalent.
public enum NextDepartures {
    /// The routes still to leave at `time` by their expected departure, until `limit` running ones; cancelled ones in
    /// between are kept, so they can be reported. Rolls over to the next service day when the searched day has no
    /// running train left; empty when the next days have none either.
    public static func find(
        after time: Date, limit: Int = 3, getRoutes: RouteSearch.GetRoutes
    ) async throws -> [RouteItem] {
        guard let first = try await search(time, getRoutes: getRoutes) else { return [] }
        let found = upcoming(first.routes, after: time, limit: limit)
        guard !found.contains(where: { !$0.isCancelled }),
            let nextDay = IsraelTime.calendar.date(
                byAdding: .day, value: 1, to: IsraelTime.calendar.startOfDay(for: first.resolvedTime)
            ),
            let next = try await search(nextDay, getRoutes: getRoutes)
        else { return found }
        return upcoming(next.routes, after: time, limit: limit)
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
