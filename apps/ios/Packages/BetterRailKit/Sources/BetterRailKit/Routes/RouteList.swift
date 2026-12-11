import Foundation
import Synchronization

/// A row of the route list: a day's date header, or a route (`RouteData` in `route-list-query.ts`).
public enum RouteListItem: Sendable, Hashable, Identifiable {
    /// The start of the day in Israel
    case dateHeader(Date)
    case route(RouteItem)

    public var id: String {
        switch self {
        case .dateHeader(let day): "date-\(Int64((day.timeIntervalSince1970 * 1000).rounded()))"
        case .route(let route): route.id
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

    /// Every loaded day's routes, once each, by departure, with a date header starting each day.
    public static func organize(_ results: [RouteSearchResult]) -> [RouteListItem] {
        // Adjacent service days can both include the same after-midnight departure (the last copy wins)
        var order: [String] = []
        var routesById: [String: RouteItem] = [:]
        for route in results.flatMap(\.routes) {
            if routesById.updateValue(route, forKey: route.id) == nil { order.append(route.id) }
        }
        // Each day's flags only saw that day's routes; after-midnight trains need the evening before too
        let flagged = RouteDurationFlags.apply(to: order.compactMap { routesById[$0] })
        var data: [RouteListItem] = []
        var previousDay: Date?
        for route in stableSorted(flagged, by: \.departureTime) {
            let day = IsraelTime.calendar.startOfDay(for: firstDeparture(of: route))
            if day != previousDay { data.append(.dateHeader(day)) }
            data.append(.route(route))
            previousDay = day
        }
        return data
    }

    /// Drops routes the filters hide and date headers left empty. Slow trains include ones a later train beats.
    public static func filter(_ data: [RouteListItem], hideSlowTrains: Bool, maxChanges: Int?) -> [RouteListItem] {
        if !hideSlowTrains && maxChanges == nil { return data }
        var result: [RouteListItem] = []
        var pendingHeader: RouteListItem?
        for item in data {
            guard case .route(let route) = item else {
                pendingHeader = item
                continue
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

    /// The first non-normal result with routes says the list shows another hour or date than asked for.
    public static func warning(for results: [RouteSearchResult]) -> RouteListWarning? {
        guard let result = results.first(where: { $0.resultType != .normal && !$0.routes.isEmpty }) else { return nil }
        return RouteListWarning(
            requestedTime: result.requestedTime, routesDate: firstDeparture(of: result.routes[0]),
            warningType: result.resultType
        )
    }

    /// The row to open the list on: the train closest to `time`, or its date header when it's the day's first. Opening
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
        // The first train of a later day must never hide the date that tells it apart from today
        if index > 0, case .dateHeader = data[index - 1] { return index - 1 }
        return index
    }

    /// - Parameter today: any time today; routes on later days get `headerHeight` of room for the pinned header.
    public static func scrollTarget(
        _ data: [RouteListItem], index: Int, headerHeight: Double, today: Date
    ) -> RouteListScrollTarget {
        guard data.indices.contains(index), case .route(let route) = data[index] else {
            return RouteListScrollTarget(index: index)
        }
        let calendar = IsraelTime.calendar
        let isUnderStickyHeader = !calendar.isDate(firstDeparture(of: route), inSameDayAs: today)
        return RouteListScrollTarget(index: index, viewOffset: isUnderStickyHeader ? headerHeight : 0)
    }

    /// Patches every loaded day with a `FreshRoutes` delivery, unless the list has moved to another station pair since it
    /// was published.
    public static func patch(
        _ results: [RouteSearchResult], with delivery: FreshRoutesDelivery, originId: String, destinationId: String
    ) -> [RouteSearchResult] {
        guard delivery.originId == originId, delivery.destinationId == destinationId else { return results }
        return results.map { result in
            var patched = result
            patched.routes = patch(result.routes, with: delivery.routes)
            return patched
        }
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

/// Fresh routes for one station pair. The pair travels with the routes: callbacks run after the subscriber list is read,
/// so check it where the patch is applied (`RouteList.patch(_:with:originId:destinationId:)`).
public struct FreshRoutesDelivery: Sendable, Hashable {
    public var originId: String
    public var destinationId: String
    public var routes: [RouteItem]

    public init(originId: String, destinationId: String, routes: [RouteItem]) {
        self.originId = originId
        self.destinationId = destinationId
        self.routes = routes
    }
}

/// Route details hear about fresh routes before the route list does: the timetable API answers with the whole day
/// whatever the hour, so a details fetch is fresh data for every loaded day of the list (`publishFreshRoutes`).
public final class FreshRoutes: Sendable {
    public static let shared = FreshRoutes()

    private struct Subscriber {
        var originId: String
        var destinationId: String
        var onRoutes: @Sendable (FreshRoutesDelivery) -> Void
    }

    private let subscribers = Mutex<[UUID: Subscriber]>([:])

    public init() {}

    /// - Returns: a call that unsubscribes
    public func subscribe(
        originId: String, destinationId: String, onRoutes: @escaping @Sendable (FreshRoutesDelivery) -> Void
    ) -> @Sendable () -> Void {
        let id = UUID()
        subscribers.withLock {
            $0[id] = Subscriber(originId: originId, destinationId: destinationId, onRoutes: onRoutes)
        }
        return { [weak self] in _ = self?.subscribers.withLock { $0.removeValue(forKey: id) } }
    }

    public func publish(originId: String, destinationId: String, routes: [RouteItem]) {
        if routes.isEmpty { return }
        // Called outside the lock, so a subscriber may unsubscribe from its callback
        let matching = subscribers.withLock {
            $0.values.filter { $0.originId == originId && $0.destinationId == destinationId }
        }
        let delivery = FreshRoutesDelivery(originId: originId, destinationId: destinationId, routes: routes)
        for subscriber in matching { subscriber.onRoutes(delivery) }
    }
}
