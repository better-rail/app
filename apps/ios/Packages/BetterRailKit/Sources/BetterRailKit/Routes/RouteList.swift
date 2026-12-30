import Foundation

/// A row of the route list: a day's date header, a route (`RouteData` in `route-list-query.ts`), or the header of a run
/// of another station's trains (`RouteListItem.AlternativeHeader` in `RouteLogic.kt`).
public enum RouteListItem: Sendable, Hashable, Identifiable {
    /// The start of the day in Israel
    case dateHeader(Date)
    case route(RouteItem)
    /// Opens a run of another station's trains (see `RouteList.groupAlternatives`); a run always starts with its first
    /// train, whose id keys the header
    case alternativeHeader(AlternativeStations, firstRouteId: String)

    public var id: String {
        switch self {
        case .dateHeader(let day): "date-\(Int64((day.timeIntervalSince1970 * 1000).rounded()))"
        case .route(let route): route.id
        case .alternativeHeader(_, let firstRouteId): "alternative-\(firstRouteId)"
        }
    }

    public var route: RouteItem? {
        if case .route(let route) = self { route } else { nil }
    }
}

/// Where to scroll the list: a later day pins its date header over the top, so a route there needs room below it.
public struct RouteListScrollTarget: Sendable, Hashable {
    public var index: Int
    /// nil when the target is a date header
    public var viewOffset: Double?

    public init(index: Int, viewOffset: Double? = nil) {
        self.index = index
        self.viewOffset = viewOffset
    }
}

/// The first route of an hour on the indexed day, and its row in the list (`HourIndexEntry` in `HourIndexLogic.kt`)
public struct HourIndexEntry: Sendable, Hashable {
    public var hour: Int
    public var index: Int

    public init(hour: Int, index: Int) {
        self.hour = hour
        self.index = index
    }
}

public struct RouteListWarning: Sendable, Hashable {
    public var requestedTime: Date
    /// The first route's departure
    public var routesDate: Date
    public var warningType: RouteResultType
}

/// Builds the route list from each loaded day's search (`route-list-query.ts`, `filterRouteData` in `settings.ts`).
public enum RouteList {
    /// Keeps one result per requested time, in order.
    public static func upsert(_ result: RouteSearchResult, into results: [RouteSearchResult]) -> [RouteSearchResult] {
        stableSorted(results.filter { $0.requestedTime != result.requestedTime } + [result], by: \.requestedTime)
    }

    /// The open station's trains go in among the asked ones by departure, each run of them in one piece (`inListOrder`).
    public static func mergeAlternative(_ routes: [RouteItem], _ alternative: [RouteItem]) -> [RouteItem] {
        alternative.isEmpty ? routes : inListOrder(routes + alternative)
    }

    /// Routes by departure, with each run of another station's trains in one piece. A route between the asked stations
    /// can ride one of those trains and wait long for its connection: the 04:01 from Hadera West is at Savidor at
    /// 04:32, and the route to HaShalom on it leaves Savidor at 05:10. By departure alone it would cut the run in two
    /// before its last train, so it follows the run instead. Any other asked route ends a run: the asked station has
    /// a train of its own then. A day ends a run too, as its date header does in the list.
    public static func inListOrder(_ routes: [RouteItem]) -> [RouteItem] {
        let alternative = routes.filter { $0.alternative != nil }
        if alternative.isEmpty { return stableSorted(routes, by: \.departureTime) }
        // The open station's train goes first on a tie, so a route that rides it comes after
        let sorted = stableSorted(alternative + routes.filter { $0.alternative == nil }, by: \.departureTime)
        let day = { (route: RouteItem) in IsraelTime.calendar.startOfDay(for: firstDeparture(of: route)) }
        var result: [RouteItem] = []
        result.reserveCapacity(sorted.count)
        var index = 0
        while index < sorted.count {
            guard let stations = sorted[index].alternative else {
                result.append(sorted[index])
                index += 1
                continue
            }
            let runDay = day(sorted[index])
            let sameDay = sorted[index...].prefix { day($0) == runDay }
            let runTrains = Set(
                sameDay.lazy.filter { $0.alternative == stations }.flatMap { $0.trains.map(\.trainNumber) })
            var riders: [RouteItem] = []
            for route in sameDay {
                if route.alternative == stations {
                    result.append(route)
                } else if route.alternative == nil, route.trains.contains(where: { runTrains.contains($0.trainNumber) }) {
                    riders.append(route)
                } else {
                    break
                }
                index += 1
            }
            result += riders
        }
        return result
    }

    /// Every loaded day's routes, once each, by departure, with a date header starting each day.
    public static func organize(_ results: [RouteSearchResult]) -> [RouteListItem] {
        // Adjacent service days can both include the same after-midnight departure (the last copy wins)
        var order: [String] = []
        var routesById: [String: RouteItem] = [:]
        for route in results.flatMap(\.routes) {
            if routesById.updateValue(route, forKey: route.id) == nil { order.append(route.id) }
        }
        let routes = order.compactMap { routesById[$0] }
        // Each day's flags only saw that day's routes; after-midnight trains need the evening before too. Another
        // station's trains are neither flagged nor compared with the asked ones.
        let flagged =
            RouteDurationFlags.apply(to: withoutSlowerAlternatives(routes.filter { $0.alternative == nil }))
            + routes.filter { $0.alternative != nil }
        var data: [RouteListItem] = []
        var previousDay: Date?
        for route in inListOrder(flagged) {
            let day = IsraelTime.calendar.startOfDay(for: firstDeparture(of: route))
            if day != previousDay { data.append(.dateHeader(day)) }
            data.append(.route(route))
            previousDay = day
        }
        return data
    }

    /// Drops routes the filters hide and date headers left empty. Slow trains include ones a later train beats. Runs
    /// before `groupAlternatives`: a hidden train between two runs of another station's trains joins them into one.
    public static func filter(_ data: [RouteListItem], hideSlowTrains: Bool, maxChanges: Int?) -> [RouteListItem] {
        if !hideSlowTrains && maxChanges == nil { return data }
        var result: [RouteListItem] = []
        var pendingHeader: RouteListItem?
        for item in data {
            let route: RouteItem
            switch item {
            case .dateHeader:
                pendingHeader = item
                continue
            // Grouping after filtering puts them back where they belong
            case .alternativeHeader: continue
            case .route(let value): route = value
            }
            let isSlow = hideSlowTrains && (route.isMuchLonger || route.overtakenBy != nil)
            let tooManyChanges = maxChanges.map { route.trains.count - 1 > $0 } ?? false
            guard !isSlow, !tooManyChanges else { continue }
            if let pendingHeader { result.append(pendingHeader) }
            pendingHeader = nil
            result.append(item)
        }
        return result
    }

    /// Drops a route when another leaves at the same time and gets there sooner with no more changes (or as soon with
    /// fewer). The timetable can offer one departure with a choice of where to change, e.g. Be'er Sheva's 12:12
    /// changing at Rishon LeTsiyon - Moshe Dayan for 13:48 or at Ashdod for 14:03; the slower choice is never worth
    /// listing, and the change-station picker still reaches it. A cancelled route never hides another. Only what's
    /// displayed is thinned: the day's timetable keeps every route, so a ride, the server's auto-start or a live patch
    /// still finds its own.
    public static func withoutSlowerAlternatives(_ routes: [RouteItem]) -> [RouteItem] {
        let byDeparture = Dictionary(grouping: routes.indices, by: { routes[$0].departureTime })
        return routes.indices.filter { index in
            let route = routes[index]
            return !(byDeparture[route.departureTime] ?? []).contains { otherIndex in
                let other = routes[otherIndex]
                return otherIndex != index && !other.isCancelled && other.trains.count <= route.trains.count
                    && other.arrivalTime <= route.arrivalTime
                    && (other.arrivalTime < route.arrivalTime || other.trains.count < route.trains.count)
            }
        }
        .map { routes[$0] }
    }

    /// More than one of the route badge, the delay and the changes: the card's row has no room for its dashed lines.
    /// `delay` is the one the card shows, the route's own when nil.
    public static func isCrowded(_ route: RouteItem, hideSlowTrains: Bool, delay: Int? = nil) -> Bool {
        if route.isCancelled { return false }
        let badge = route.overtakenBy != nil || (route.isMuchShorter && !route.isMuchLonger && !hideSlowTrains)
        return [badge, (delay ?? route.delay) > 0, route.trains.count > 1].filter { $0 }.count > 1
    }

    /// The list's cards draw their dashed lines only when all of them can, so a card without them doesn't stand out.
    public static func showsDashedLines(
        _ data: [RouteListItem], hideSlowTrains: Bool, delay: (RouteItem) -> Int = { $0.delay }
    ) -> Bool {
        !data.contains { $0.route.map { isCrowded($0, hideSlowTrains: hideSlowTrains, delay: delay($0)) } ?? false }
    }

    /// The first non-normal result with routes says the list shows another hour or date than asked for.
    public static func warning(for results: [RouteSearchResult]) -> RouteListWarning? {
        guard let result = results.first(where: { $0.resultType != .normal && !$0.routes.isEmpty }) else { return nil }
        return RouteListWarning(
            requestedTime: result.requestedTime, routesDate: firstDeparture(of: result.routes[0]),
            warningType: result.resultType
        )
    }

    /// Any day on screen came from the Ministry of Transport's timetable instead of Israel Railways.
    public static func showsFallback(_ results: [RouteSearchResult]) -> Bool {
        results.contains { $0.routes.contains { $0.isFallback == true } }
    }

    /// Starts each run of consecutive trains from the same alternative stations with an `.alternativeHeader`, so the
    /// list draws the run in one container that names the station. A date header ends a run.
    public static func groupAlternatives(_ data: [RouteListItem]) -> [RouteListItem] {
        guard data.contains(where: { $0.route?.alternative != nil }) else { return data }
        var result: [RouteListItem] = []
        result.reserveCapacity(data.count + 4)
        var previous: AlternativeStations?
        for item in data {
            if case .alternativeHeader = item { continue }
            let stations = item.route?.alternative
            if let stations, let route = item.route, stations != previous {
                result.append(.alternativeHeader(stations, firstRouteId: route.id))
            }
            result.append(item)
            previous = stations
        }
        return result
    }

    /// The row at `index` is the last of its run of another station's trains, where the container closes.
    public static func endsAlternativeGroup(_ data: [RouteListItem], index: Int) -> Bool {
        guard data.indices.contains(index), let stations = data[index].route?.alternative else { return false }
        let next = data.indices.contains(index + 1) ? data[index + 1].route?.alternative : nil
        return next != stations
    }

    /// Where to scroll to show the row at `index`: the header of the run of another station's trains it opens, and the
    /// date header of a day it's the first of, stay in view above it.
    public static func scrollAnchor(_ data: [RouteListItem], index: Int) -> Int {
        var anchor = index
        if anchor > 0, data.indices.contains(anchor - 1), case .alternativeHeader = data[anchor - 1] { anchor -= 1 }
        // The first train of a later day must never hide the date that tells it apart from today
        if anchor > 0, data.indices.contains(anchor - 1), case .dateHeader = data[anchor - 1] { anchor -= 1 }
        return anchor
    }

    /// The row to open the list on: the train closest to `time`, with the headers above it (`scrollAnchor`). Opening
    /// by departure on trains still running from the evening before, the list starts at the top: they are why the rider
    /// searches after midnight (`route-list-screen.tsx`).
    public static func initialScrollIndex(_ data: [RouteListItem], time: Date, dateType: DateType) -> Int? {
        if dateType == .departure, case .dateHeader(let day) = data.first,
            day < IsraelTime.calendar.startOfDay(for: time)
        {
            return 0
        }
        var closest: (index: Int, distance: TimeInterval)?
        for (index, item) in data.enumerated() {
            guard case .route(let route) = item, let first = route.trains.first, let last = route.trains.last else {
                continue
            }
            let target = dateType == .departure ? first.departureTime : last.arrivalTime
            let distance = abs(target.timeIntervalSince(time))
            if closest.map({ distance < $0.distance }) ?? true { closest = (index, distance) }
        }
        guard let index = closest?.index else { return nil }
        return scrollAnchor(data, index: index)
    }

    /// The hour index of `day` (the start of a day in Israel): each departure hour's first route. Another station's
    /// trains get their hours too; jump to `scrollAnchor` of an entry to keep a run's header in view. A route that
    /// follows the run it rides (`inListOrder`) can leave in an earlier hour than the run's last train: an hour is
    /// listed once, at its first route.
    public static func hourIndex(_ data: [RouteListItem], day: Date?) -> [HourIndexEntry] {
        var entries: [HourIndexEntry] = []
        var current: Date?
        for (index, item) in data.enumerated() {
            switch item {
            case .dateHeader(let header): current = header
            case .alternativeHeader: continue
            case .route(let route):
                guard current == day else { continue }
                let hour = IsraelTime.calendar.component(.hour, from: route.departureTime)
                if entries.last.map({ hour > $0.hour }) ?? true { entries.append(HourIndexEntry(hour: hour, index: index)) }
            }
        }
        return entries
    }

    /// The hour of the first route from `topIndex` down; nil before `searchedDay` or past the end.
    public static func topHour(_ data: [RouteListItem], topIndex: Int, from searchedDay: Date) -> Int? {
        guard topIndex >= 0, let route = data.dropFirst(topIndex).lazy.compactMap(\.route).first,
            route.departureTime >= searchedDay
        else { return nil }
        return IsraelTime.calendar.component(.hour, from: route.departureTime)
    }

    /// - Parameter today: any time today; routes on later days get `headerHeight` of room for the pinned header.
    public static func scrollTarget(
        _ data: [RouteListItem], index: Int, headerHeight: Double, today: Date
    ) -> RouteListScrollTarget {
        guard data.indices.contains(index) else { return RouteListScrollTarget(index: index) }
        let route: RouteItem
        switch data[index] {
        case .route(let item): route = item
        // A run's header is on its first train's day
        case .alternativeHeader:
            guard let first = data.indices.contains(index + 1) ? data[index + 1].route : nil else {
                return RouteListScrollTarget(index: index)
            }
            route = first
        case .dateHeader: return RouteListScrollTarget(index: index)
        }
        let calendar = IsraelTime.calendar
        let isUnderStickyHeader = !calendar.isDate(firstDeparture(of: route), inSameDayAs: today)
        return RouteListScrollTarget(index: index, viewOffset: isUnderStickyHeader ? headerHeight : 0)
    }

    /// Merges fresh live data (delays, platforms, cancellations) into matching routes, keeping list-relative flags.
    public static func patch(_ routes: [RouteItem], with fresh: [RouteItem]) -> [RouteItem] {
        let freshById = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return routes.map { route in
            guard let live = freshById[route.id] else { return route }
            var patched = route
            patched.delay = live.delay
            patched.isCancelled = live.isCancelled
            patched.trains = live.trains
            patched.isFallback = live.isFallback
            return patched
        }
    }

    private static func firstDeparture(of route: RouteItem) -> Date {
        route.trains.first?.departureTime ?? route.departureTime
    }

    /// JavaScript's sort is stable; Swift's isn't documented to be
    private static func stableSorted<T>(_ items: [T], by key: (T) -> Date) -> [T] {
        items.enumerated()
            .sorted { key($0.element) != key($1.element) ? key($0.element) < key($1.element) : $0.offset < $1.offset }
            .map(\.element)
    }
}
