import Foundation

/// A route the rider travels (`UserRoute`).
public struct UserRoute: Sendable, Hashable {
    public var originId: String
    public var destinationId: String

    public init(originId: String, destinationId: String) {
        self.originId = originId
        self.destinationId = destinationId
    }
}

/// A disruption in the rider's way (`UserDisruption`).
public struct UserDisruption: Sendable, Hashable {
    public var status: LineStatus
    public var disruption: Disruption
    public var route: UserRoute

    public init(status: LineStatus, disruption: Disruption, route: UserRoute) {
        self.status = status
        self.disruption = disruption
        self.route = route
    }
}

/// The network's level as a traffic light (`trafficLight`).
public enum TrafficLight: String, Sendable, Hashable {
    case goodService, minorDelays, severeDelays

    /// Green while all is well, orange for minor delays, red for anything worse; nil when nothing runs or nothing is
    /// known, so the icon keeps its usual colour.
    public init?(_ level: ServiceStatusLevel?) {
        switch level {
        case .goodService: self = .goodService
        case .minorDelays: self = .minorDelays
        case .severeDelays, .partSuspended, .suspended: self = .severeDelays
        default: return nil
        }
    }
}

/// The lines a rider travels, from the route they're planning and their favourites (`user-lines.ts`): the status
/// list brings those lines up first, and the planner warns of a disruption in their way.
extension RailLines {
    /// The routes the rider travels: the one planned now, then the favourites, each pair once whichever way round
    /// (`userRoutes`).
    public static func userRoutes(
        plannedOriginId: String?, plannedDestinationId: String?, favorites: [(originId: String, destinationId: String)]
    ) -> [UserRoute] {
        var routes: [UserRoute] = []
        var seen = Set<String>()
        func add(_ originId: String?, _ destinationId: String?) {
            guard let originId, let destinationId, !originId.isEmpty, !destinationId.isEmpty,
                originId != destinationId
            else { return }
            let key = [originId, destinationId].sorted().joined(separator: "-")
            guard seen.insert(key).inserted else { return }
            routes.append(UserRoute(originId: originId, destinationId: destinationId))
        }
        add(plannedOriginId, plannedDestinationId)
        for favorite in favorites { add(favorite.originId, favorite.destinationId) }
        return routes
    }

    /// The lines calling at both ends of the route (`linesServing`).
    public func linesServing(_ route: UserRoute) -> [RailLine] {
        lines.filter { $0.stationIds.contains(route.originId) && $0.stationIds.contains(route.destinationId) }
    }

    /// The rider's lines, in the order of their routes, each once (`userLineIds`).
    public func userLineIds(_ routes: [UserRoute]) -> [String] {
        var ids: [String] = []
        for route in routes {
            for line in linesServing(route) where !ids.contains(line.id) { ids.append(line.id) }
        }
        return ids
    }

    /// The stations of `line` from one end of the route to the other, inclusive, in the line's order (`routeStretch`).
    public static func routeStretch(_ line: RailLine, _ route: UserRoute) -> [String] {
        guard let a = line.stationIds.firstIndex(of: route.originId),
            let b = line.stationIds.firstIndex(of: route.destinationId)
        else { return [] }
        return Array(line.stationIds[min(a, b)...max(a, b)])
    }

    /// Whether the disruption is in the rider's way: it names a stretch overlapping theirs, or concerns the whole line
    /// and is worse than a few minutes' delay (`concernsRoute`).
    public static func concernsRoute(_ line: RailLine, _ disruption: Disruption, _ route: UserRoute) -> Bool {
        guard disruption.level.isDisrupted else { return false }
        guard let section = disruption.section else { return disruption.level != .minorDelays }
        let stretch = routeStretch(line, route)
        return section.stationIds.contains { stretch.contains($0) }
    }

    /// The disruptions in the rider's way, worst first, each once (`userDisruptions`).
    public func userDisruptions(_ snapshot: ServiceStatusSnapshot?, routes: [UserRoute]) -> [UserDisruption] {
        userDisruptions(lines: snapshot?.lines, routes: routes)
    }

    public func userDisruptions(lines statuses: [LineStatus]?, routes: [UserRoute]) -> [UserDisruption] {
        guard let statuses else { return [] }
        var found: [UserDisruption] = []
        var seen = Set<String>()
        for route in routes {
            for line in linesServing(route) {
                guard let status = statuses.first(where: { $0.lineId == line.id }) else { continue }
                for disruption in status.disruptions {
                    let key = "\(line.id):\(disruption.id)"
                    guard !seen.contains(key), Self.concernsRoute(line, disruption, route) else { continue }
                    seen.insert(key)
                    found.append(UserDisruption(status: status, disruption: disruption, route: route))
                }
            }
        }
        return found.enumerated().sorted { a, b in
            let order = b.element.disruption.level.compare(a.element.disruption.level)
            return order != 0 ? order < 0 : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: Station alerts (`station-alerts-lines.ts`)

    /// The lines that call at the station on any of the day's timetables, in catalogue order (`alertLinesFor`).
    public func alertLines(for stationId: String) -> [RailLine] {
        let ids = Set(DayType.allCases.flatMap { linesCalling(at: stationId, on: $0).map(\.id) })
        return lines.filter { ids.contains($0.id) }
    }

    /// A choice among `all` after one of them was tapped: from every one (nil) to just that one; then it joins or
    /// leaves the set. A set that empties, or grows to every one, means every one again (`toggleChoice`).
    public static func toggleChoice<T: Equatable>(_ chosen: [T]?, _ id: T, all: [T]) -> [T]? {
        let next: [T] =
            if let chosen { chosen.contains(id) ? chosen.filter { $0 != id } : chosen + [id] } else { [id] }
        if next.isEmpty || all.allSatisfy({ next.contains($0) }) { return nil }
        return all.filter { next.contains($0) }
    }
}
