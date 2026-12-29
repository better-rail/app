import Foundation

/// A route the rider travels, by its two stations
public struct UserRoute: Sendable, Hashable {
    public var originId: String
    public var destinationId: String

    public init(originId: String, destinationId: String) {
        self.originId = originId
        self.destinationId = destinationId
    }
}

/// A disruption in the rider's way: the line's status it came with, and the route it's on
public struct UserDisruption: Sendable, Hashable {
    public var status: LineStatus
    public var disruption: Disruption
    public var route: UserRoute
}

/// The lines a rider travels, from the route they are planning and the ones they keep as favourites: the status list
/// brings those lines up first, and the home screen warns of a disruption in their way (`user-lines.ts`).
public enum UserLines {
    /// The routes the rider travels: the one planned now, then the favourites, each pair once whichever way round
    /// (`userRoutes`)
    public static func routes(plan: RoutePlan, favorites: [FavoriteRoute]) -> [UserRoute] {
        var routes: [UserRoute] = []
        var seen = Set<[String]>()
        func add(_ originId: String?, _ destinationId: String?) {
            guard let originId, let destinationId, !originId.isEmpty, !destinationId.isEmpty, originId != destinationId,
                seen.insert([originId, destinationId].sorted()).inserted
            else { return }
            routes.append(UserRoute(originId: originId, destinationId: destinationId))
        }
        add(plan.originId, plan.destinationId)
        for favorite in favorites { add(favorite.originId, favorite.destinationId) }
        return routes
    }

    /// The lines calling at both ends of the route: the ones a train from the one to the other runs on
    /// (`linesServing`)
    /// - Parameter dayType: leaves out the lines that run through either end without calling on that timetable: the
    ///   Nahariya – Modi'in trains call at Hadera West only at night. nil goes by every timetable.
    public static func linesServing(_ route: UserRoute, on dayType: DayType? = nil) -> [RailLine] {
        let skipped = dayType.map { ServicePatterns.pattern(for: $0).skipped } ?? []
        return RailLines.all.filter { line in
            line.calls(at: route.originId) && line.calls(at: route.destinationId)
                && !skipped.contains {
                    $0.lineId == line.id && ($0.stationId == route.originId || $0.stationId == route.destinationId)
                }
        }
    }

    /// The lines that take a rider from the one station to the other: the ones calling at both, or else every line of
    /// the ways there with the fewest changes. By the day's timetable, or by the first with a way where that has none.
    public static func linesConnecting(_ route: UserRoute, on dayType: DayType) -> [RailLine] {
        for type in [dayType] + DayType.allCases {
            let pattern = ServicePatterns.pattern(for: type)
            let skipped = Dictionary(grouping: pattern.skipped, by: \.lineId).mapValues { Set($0.map(\.stationId)) }
            let running = RailLines.all.filter { pattern.lines.contains($0.id) }
                .map { (line: $0, calls: Set($0.stationIds).subtracting(skipped[$0.id] ?? [])) }
            let lines = fewestChanges(route, over: running)
            if !lines.isEmpty { return lines }
        }
        return []
    }

    private static func fewestChanges(_ route: UserRoute, over lines: [(line: RailLine, calls: Set<String>)]) -> [RailLine] {
        /// How many changes each line is from a station; no entry for a line that can't be reached from it
        func changes(from stationId: String) -> [Int: Int] {
            var changes: [Int: Int] = [:]
            var reached: Set = [stationId]
            for count in lines.indices {
                let next = lines.indices.filter { changes[$0] == nil && !lines[$0].calls.isDisjoint(with: reached) }
                if next.isEmpty { break }
                for index in next {
                    changes[index] = count
                    reached.formUnion(lines[index].calls)
                }
            }
            return changes
        }
        let (there, back) = (changes(from: route.originId), changes(from: route.destinationId))
        let totals = lines.indices.map { index in there[index].flatMap { out in back[index].map { out + $0 } } }
        guard let fewest = totals.compactMap(\.self).min() else { return [] }
        return lines.indices.filter { totals[$0] == fewest }.map { lines[$0].line }
    }

    /// The lines a station's alerts start out limited to: the ones that take the rider along their routes from or to
    /// it, on any of the timetables. nil, for every line, at a station on none of their routes, or where those are all
    /// that call.
    public static func alertLineIds(at stationId: String, for routes: [UserRoute]) -> [String]? {
        let calling = RailLines.callingOnAnyDay(at: stationId).map(\.id)
        let theirs = Set(
            routes.filter { $0.originId == stationId || $0.destinationId == stationId }.flatMap { route -> [String] in
                let direct = DayType.allCases.flatMap { dayType in
                    let running = ServicePatterns.pattern(for: dayType).lines
                    return linesServing(route, on: dayType).filter { running.contains($0.id) }
                }
                return (direct.isEmpty ? linesConnecting(route, on: .weekday) : direct).map(\.id)
            })
        let ids = calling.filter(theirs.contains)
        return ids.isEmpty || ids == calling ? nil : ids
    }

    /// The lines a train calling at these stations runs on: the ones calling at all of them, or else the ones serving
    /// the first and the last. Only iOS draws a route on a map, so only it has this.
    public static func linesRunning(calls: [String]) -> [RailLine] {
        guard let first = calls.first, let last = calls.last else { return [] }
        let all = RailLines.all.filter { line in calls.allSatisfy { line.calls(at: $0) } }
        return all.isEmpty ? linesServing(UserRoute(originId: first, destinationId: last)) : all
    }

    /// The disruptions in the way of a train calling at these stations, worst first
    public static func disruptions(in snapshot: ServiceStatusSnapshot, calls: [String]) -> [UserDisruption] {
        guard let first = calls.first, let last = calls.last else { return [] }
        let route = UserRoute(originId: first, destinationId: last)
        return linesRunning(calls: calls).flatMap { line -> [UserDisruption] in
            guard let status = snapshot.line(line.id) else { return [] }
            return status.disruptions.filter { line.isConcerned(by: $0, on: route) }
                .map { UserDisruption(status: status, disruption: $0, route: route) }
        }
        .worstFirst(\.disruption.level)
    }

    /// The rider's lines, in the order of their routes, each once (`userLineIds`)
    public static func lineIds(for routes: [UserRoute], on dayType: DayType? = nil) -> [String] {
        var ids: [String] = []
        for route in routes {
            for line in linesServing(route, on: dayType) where !ids.contains(line.id) { ids.append(line.id) }
        }
        return ids
    }

    /// The rider's lines straight from the stores: the planned route's first, then the favourites'
    public static func lineIds(plan: RoutePlan, favorites: [FavoriteRoute], on dayType: DayType? = nil) -> [String] {
        lineIds(for: routes(plan: plan, favorites: favorites), on: dayType)
    }

    /// The disruptions in the rider's way, worst first, each once (`userDisruptions`)
    public static func disruptions(
        in snapshot: ServiceStatusSnapshot?, routes: [UserRoute], on dayType: DayType? = nil
    ) -> [UserDisruption] {
        guard let snapshot else { return [] }
        var found: [UserDisruption] = []
        var seen = Set<String>()
        for route in routes {
            for line in linesServing(route, on: dayType) {
                guard let status = snapshot.line(line.id) else { continue }
                for disruption in status.disruptions
                where line.isConcerned(by: disruption, on: route) && seen.insert("\(line.id):\(disruption.id)").inserted {
                    found.append(UserDisruption(status: status, disruption: disruption, route: route))
                }
            }
        }
        return found.worstFirst(\.disruption.level)
    }

    /// The planner icon's traffic light: the worst disruption in the rider's way, nil while there is none, however
    /// the rest of the network runs
    public static func alertLevel(
        in snapshot: ServiceStatusSnapshot?, routes: [UserRoute], on dayType: DayType? = nil
    ) -> ServiceStatusLevel? {
        disruptions(in: snapshot, routes: routes, on: dayType).first?.disruption.level.trafficLight
    }
}

extension RailLine {
    /// The line's stations from one end of the route to the other, inclusive, in the line's order; empty when the
    /// line doesn't call at both (`routeStretch`)
    public func stretch(of route: UserRoute) -> [String] {
        guard let a = stationIds.firstIndex(of: route.originId), let b = stationIds.firstIndex(of: route.destinationId)
        else { return [] }
        return Array(stationIds[min(a, b)...max(a, b)])
    }

    /// Whether the disruption is in the rider's way on the route: it names a stretch that overlaps the rider's, or it
    /// concerns the whole line and is worse than a few minutes' delay (a few late trains somewhere along the line
    /// aren't worth a warning on the home screen) (`concernsRoute`). Unlike RN, a whole-line disruption that lists its
    /// live trains counts only when one of them still has both ends of the route ahead of it, in the rider's
    /// direction: one the rider could still be waiting for.
    public func isConcerned(by disruption: Disruption, on route: UserRoute) -> Bool {
        guard disruption.level.isDisrupted else { return false }
        let stretch = stretch(of: route)
        // A badly late train is listed once, with whatever else is wrong with it, so its delay counts here too
        let isLate = disruption.trains.contains {
            $0.status != .cancelled && $0.delayMinutes >= ServiceStatusLevel.severeDelayMinutes
                && hasAhead(route, train: $0) ?? true
        }
        if isLate { return true }
        // One train, so it counts for the riders it would have taken across the part it no longer runs
        if disruption.isPartlyCancelled {
            return disruption.trains.contains { train in
                (train.skippedStationIds ?? []).contains(where: stretch.contains) && hasAhead(route, train: train) ?? true
            }
        }
        if let section = disruption.section { return section.stationIds.contains(where: stretch.contains) }
        guard disruption.level != .minorDelays else { return false }
        guard !disruption.trains.isEmpty else { return true }
        // A train off this line's stations can't be placed, so it counts
        return disruption.trains.contains { hasAhead(route, train: $0) ?? true }
    }

    /// Whether the train has still to run from the route's origin to its destination, from its next stop (its whole
    /// run when it never left) to where it was meant to end; nil when either of those isn't on the line
    private func hasAhead(_ route: UserRoute, train: AffectedTrain) -> Bool? {
        let from = train.status == .cancelled ? train.originStationId : (train.nextStationId ?? train.originStationId)
        guard let a = stationIds.firstIndex(of: from), let b = stationIds.firstIndex(of: train.destinationStationId)
        else { return nil }
        guard let o = stationIds.firstIndex(of: route.originId), let d = stationIds.firstIndex(of: route.destinationId)
        else { return false }
        return a <= b ? (a <= o && o < d && d <= b) : (a >= o && o > d && d >= b)
    }
}

extension ServiceStatusLevel {
    /// The level as a traffic light: `goodService` while all is well, `minorDelays` for minor delays, `severeDelays`
    /// for anything worse; nil when nothing runs or nothing is known, so the icon keeps its usual colour
    /// (`trafficLight`).
    public var trafficLight: ServiceStatusLevel? {
        switch self {
        case .goodService, .minorDelays: self
        case .severeDelays, .partSuspended, .suspended: .severeDelays
        case .noService, .unknown: nil
        }
    }
}
