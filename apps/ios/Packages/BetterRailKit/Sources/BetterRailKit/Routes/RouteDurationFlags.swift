import Foundation

/// Long / short / overtaken flags relative to the other routes on display (`route-duration-flags.ts`).
public enum RouteDurationFlags {
    private static let minute: TimeInterval = 60

    public static func apply(to routes: [RouteItem]) -> [RouteItem] {
        routes.indices.map { index in
            var route = routes[index]
            route.isMuchLonger = isMuchLonger(index, in: routes)
            route.isMuchShorter = isMuchShorter(index, in: routes)
            route.overtakenBy = overtakingRoute(for: index, in: routes)
            return route
        }
    }

    /// A later train that gets there sooner, with no more changes: waiting for it beats taking this one.
    public static func overtakingRoute(for index: Int, in routes: [RouteItem]) -> OvertakingRoute? {
        let route = routes[index]
        var best: RouteItem?
        for (otherIndex, other) in routes.enumerated() where otherIndex != index {
            let overtakes =
                !other.isCancelled && other.trains.count <= route.trains.count
                && other.departureTime >= route.departureTime && other.arrivalTime <= route.arrivalTime
                && (other.departureTime > route.departureTime || other.arrivalTime < route.arrivalTime)
            guard overtakes else { continue }
            // The one to wait for arrives first, and of those, leaves first
            let isBetter = best.map {
                other.arrivalTime < $0.arrivalTime
                    || (other.arrivalTime == $0.arrivalTime && other.departureTime < $0.departureTime)
            }
            if isBetter ?? true { best = other }
        }
        return best.map {
            OvertakingRoute(departureTime: $0.departureTime, arrivalTime: $0.arrivalTime, trainNumbers: $0.trainNumbers)
        }
    }

    private static func isOneHourDifference(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= 59 * minute
    }

    /// Within an hour, another route is 30 minutes shorter (15 when this one has a change and that one doesn't).
    private static func isMuchLonger(_ index: Int, in routes: [RouteItem]) -> Bool {
        let route = routes[index]
        guard let first = route.trains.first else { return false }
        return routes.contains { other in
            guard let otherFirst = other.trains.first, isOneHourDifference(first.departureTime, otherFirst.departureTime)
            else { return false }
            let minutes: Double = route.isExchange && !other.isExchange ? 15 : 30
            return route.duration - other.duration >= minutes * minute
        }
    }

    /// Within an hour, another route is 30 minutes longer (15 when that one has a change and this one doesn't).
    private static func isMuchShorter(_ index: Int, in routes: [RouteItem]) -> Bool {
        let route = routes[index]
        guard let first = route.trains.first else { return false }
        return routes.contains { other in
            guard let otherFirst = other.trains.first, isOneHourDifference(first.departureTime, otherFirst.departureTime)
            else { return false }
            let minutes: Double = !route.isExchange && other.isExchange ? 15 : 30
            return other.duration - route.duration >= minutes * minute
        }
    }
}
