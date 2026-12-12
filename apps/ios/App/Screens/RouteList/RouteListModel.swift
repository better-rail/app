import BetterRailKit
import Foundation
import Observation

/// The route list's days (`route-list-screen.tsx`): the requested day first, then each day "load next day" added.
/// Only the newest day polls, and only while the list is on screen; earlier days keep what they loaded. Route details'
/// refreshes reach every day through the query cache.
@MainActor
@Observable
final class RouteListModel {
    let originId: String
    let destinationId: String
    /// The requested time (`params.time`)
    let time: Date
    let enableQuery: Bool

    /// The searches on screen, by requested time
    private(set) var pages: [Date]
    private(set) var states: [Date: QueryState<RouteSearchResult>] = [:]
    /// One result per loaded day, in order (`dayResults`)
    private(set) var results: [RouteSearchResult] = []
    /// Every loaded day's routes with their date headers, before the filters
    private(set) var data: [RouteListItem] = []

    @ObservationIgnored private let routes: RouteRepository
    @ObservationIgnored private let tasks = TaskBag()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var isObserving = false

    /// - Parameter cached: the planner's prefetched search, drawn at once while the observation refetches it
    init(
        originId: String, destinationId: String, time: Date, enableQuery: Bool, routes: RouteRepository,
        cached: RouteSearchResult? = nil
    ) {
        self.originId = originId
        self.destinationId = destinationId
        self.time = time
        self.enableQuery = enableQuery
        self.routes = routes
        pages = [time]
        if enableQuery, let cached {
            // A stale entry refetches as soon as it's observed, as the observation's first state will say
            states[time] = QueryState(data: cached, isFetching: true)
            results = [cached]
            data = RouteList.organize(results)
        }
    }

    /// Starts observing, or resumes after `pause()`: the newest day refetches if it's older than the poll interval
    func start() {
        if enableQuery {
            guard !isObserving else { return }
            isObserving = true
            observePages()
            return
        }
        guard !started else { return }
        started = true
        // A disabled query still shows what the cache has
        Task { [weak self, routes, originId, destinationId, time] in
            let cached = await routes.cachedSearch(originId: originId, destinationId: destinationId, time: time)
            self?.receive(QueryState(data: cached), for: time)
        }
    }

    /// Stops polling while another screen covers the list; route details keeps the shared cache fresh meanwhile
    func pause() {
        guard isObserving else { return }
        isObserving = false
        tasks.cancelAll()
    }

    // MARK: State of the newest day (RN's `trains` query)

    private var newest: QueryState<RouteSearchResult>? { pages.last.flatMap { states[$0] } }

    /// No data yet for the newest day and a fetch running (or about to)
    var isLoading: Bool {
        guard enableQuery else { return false }
        guard let newest else { return true }
        return newest.data == nil && (newest.isFetching || newest.error == nil)
    }

    var isFetching: Bool { newest?.isFetching ?? enableQuery }
    var error: (any Error)? { newest?.data == nil ? newest?.error : nil }
    var noTrainsFound: Bool { error is RoutesNotFoundError }
    /// The newest day's own routes, which decide whether the cards have room for dashed lines
    var newestRoutes: [RouteItem] { newest?.data?.routes ?? [] }

    /// The day the footer offers: the day after the last one loaded
    var nextDay: Date {
        IsraelTime.calendar.date(byAdding: .day, value: 1, to: results.last?.resolvedTime ?? time) ?? time
    }

    /// The date header that shows a spinner: the newest day while it loads
    var loadingDay: Date? {
        isLoading ? pages.last.map { IsraelTime.calendar.startOfDay(for: $0) } : nil
    }

    var isNextDayLoading: Bool {
        loadingDay.map { IsraelTime.calendar.isDate($0, inSameDayAs: nextDay) } ?? false
    }

    // MARK: Actions

    /// Loads the day after the last one shown; a day whose search failed is fetched again instead of skipped
    func loadNextDay() {
        guard !isFetching else { return }
        let next = nextDay
        if pages.contains(next) {
            Task { [routes, originId, destinationId] in
                await routes.refetchSearch(originId: originId, destinationId: destinationId, time: next)
            }
        } else {
            pages.append(next)
            if isObserving { observePages() }
        }
    }

    /// Fetches the newest day again once the connection comes back
    func retry() {
        guard enableQuery, let page = pages.last else { return }
        Task { [routes, originId, destinationId] in
            await routes.refetchSearch(originId: originId, destinationId: destinationId, time: page)
        }
    }

    // MARK: Observing

    /// Observes every page again, so the newest one polls and the others don't
    private func observePages() {
        tasks.cancelAll()
        for (index, page) in pages.enumerated() {
            let newest = index == pages.count - 1
            tasks.add(
                Task { [weak self, routes, originId, destinationId] in
                    let observation = await routes.search(
                        originId: originId, destinationId: destinationId, time: page, newest: newest)
                    for await state in observation {
                        guard let self else { return }
                        self.receive(state, for: page)
                    }
                })
        }
    }

    private func receive(_ state: QueryState<RouteSearchResult>, for page: Date) {
        states[page] = state
        guard let result = state.data else { return }
        let updated = RouteList.upsert(result, into: results)
        guard updated != results else { return }
        results = updated
        data = RouteList.organize(updated)
    }
}

/// Tasks that end with their owner
private final class TaskBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [Task<Void, Never>] = []

    func add(_ task: Task<Void, Never>) {
        lock.withLock { tasks.append(task) }
    }

    func cancelAll() {
        let current = lock.withLock {
            defer { tasks = [] }
            return tasks
        }
        current.forEach { $0.cancel() }
    }

    deinit {
        tasks.forEach { $0.cancel() }
    }
}
