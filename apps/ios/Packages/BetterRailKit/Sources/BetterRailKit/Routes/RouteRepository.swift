import Foundation

/// RN `routeListDayQueryKey`: `["route-search", originId, destinationId, time]`, the full search with its day fallback.
/// Shared by the planner's prefetch and the route list, so they hit the same entry.
public struct RouteSearchKey: QueryKey {
    public typealias Value = RouteSearchResult
    public static let queryName = "routeSearch"

    public var originId: String
    public var destinationId: String
    public var time: Date

    public init(originId: String, destinationId: String, time: Date) {
        self.originId = originId
        self.destinationId = destinationId
        self.time = time
    }
}

/// Route details' refresh: `["routeDetails", originId, destinationId, viaStationId, departureTime, ...trainNumbers]`.
public struct RouteDetailsKey: QueryKey {
    public typealias Value = RouteDetails
    public static let queryName = "routeDetails"

    public var originId: String?
    public var destinationId: String?
    public var viaStationId: String?
    public var departureTime: Date
    public var trainNumbers: [Int]
}

/// A website trip link's day through its change station: `["websiteTrip", originId, destinationId, time, viaStationId]`.
public struct WebsiteTripKey: QueryKey {
    public typealias Value = [RouteItem]
    public static let queryName = "websiteTrip"

    public var originId: String
    public var destinationId: String
    public var time: Date
    public var viaStationId: String
}

/// RN `changeStationReplacement`: the route re-planned through `viaStationId`; nil when there's none.
public struct ChangeStationKey: QueryKey {
    public typealias Value = RouteItem?
    public static let queryName = "changeStationReplacement"

    public var originId: String
    public var destinationId: String
    public var departureTime: Date
    public var viaStationId: String
}

public struct RouteDetails: Sendable, Hashable {
    /// The fresh route, or the one the screen opened with when the day no longer has its trains
    public var route: RouteItem
    /// The day the refresh fetched: an overtaking train is in it, so it opens without another request
    public var dayRoutes: [RouteItem]

    public init(route: RouteItem, dayRoutes: [RouteItem]) {
        self.route = route
        self.dayRoutes = dayRoutes
    }
}

/// The timetable queries, each with the RN react-query options it mirrors (`planner-screen.tsx`, `route-list-screen.tsx`,
/// `route-details-screen.tsx`, `replace-change-station.ts`; Android `RouteRepository.kt`). A route details refresh
/// patches the cached searches of its station pair, which reach the list through its observations (RN
/// `publishFreshRoutes`). Every query reads its day from the timetables fetched in the last minute (`DayTimetables`)
/// instead of downloading it again.
public struct RouteRepository: Sendable {
    /// The timetable API's answer for a date and hour, optionally through a change station, e.g. `RouteAPI.getDay`
    public typealias GetDay =
        @Sendable (
            _ originId: String, _ destinationId: String, _ date: String, _ hour: String, _ viaStation: String?
        ) async throws -> DayTimetable

    static let refetchInterval: TimeInterval = 60
    /// The list's newest day: polled every minute, one retry on a dropped connection. Fresh for a poll interval, so a list
    /// observed again (back from route details, or the planner's fresh prefetch) only refetches data older than that.
    static let newestDayOptions = QueryOptions(
        staleTime: refetchInterval, refetchInterval: refetchInterval, retry: .onceOnNetworkError)
    /// Earlier days keep what they loaded, as RN keeps them in the list's state
    static let earlierDayOptions = QueryOptions(staleTime: .infinity, retry: .onceOnNetworkError)
    static let plannerOptions = QueryOptions(cacheTime: 2 * 60 * 60, retry: .never)
    static let detailsOptions = QueryOptions(refetchInterval: refetchInterval)
    static let changeStationOptions = QueryOptions(staleTime: ReplaceChangeStation.staleTime)

    public let client: QueryClient
    let days: DayTimetables

    public init(api: RouteAPI, client: QueryClient) {
        self.init(client: client) { originId, destinationId, date, hour, viaStation in
            try await api.getDay(
                originId: originId, destinationId: destinationId, date: date, hour: hour, viaStation: viaStation)
        }
    }

    public init(client: QueryClient, getDay: @escaping GetDay) {
        self.client = client
        days = DayTimetables(clock: client.clock) {
            try await getDay($0.originId, $0.destinationId, $0.date, $0.hour, $0.viaStationId)
        }
    }

    /// A result with the time its timetables were fetched, which can be before this fetch (a day reused).
    private func dated<Value: Sendable>(_ value: Value, _ reads: DayTimetables.Reads) -> Dated<Value> {
        Dated(value: value, updatedAt: reads.fetchedAt ?? client.clock.now)
    }

    // MARK: Route list

    /// One day of the route list. The newest day refetches when over a minute old, on foreground and every minute while
    /// observed; earlier days keep what they loaded. Combine the days with `RouteList.upsert` and `RouteList.organize`.
    public func search(
        originId: String, destinationId: String, time: Date, newest: Bool
    ) async -> QueryObservation<RouteSearchResult> {
        let key = RouteSearchKey(originId: originId, destinationId: destinationId, time: time)
        return await client.observe(
            key, options: newest ? Self.newestDayOptions : Self.earlierDayOptions, fetchDated: searchFetcher(key)
        )
    }

    /// The planner's prefetch of the list's search: observe it while the planner is focused and both stations are set
    /// (RN `useQuery` with `enabled`). Kept 2 hours, no retry; its values are only for the list.
    public func prefetchSearch(
        originId: String, destinationId: String, time: Date
    ) async -> QueryObservation<RouteSearchResult> {
        let key = RouteSearchKey(originId: originId, destinationId: destinationId, time: time)
        return await client.observe(key, options: Self.plannerOptions, fetchDated: searchFetcher(key))
    }

    /// The planner's search under a "now" that has since moved on. Find Routes never asks for that time again, so the
    /// search goes now instead of in two hours: an idle planner would keep one for every two minutes it stood open. A
    /// list still showing it keeps it.
    public func abandonSearch(_ key: RouteSearchKey) async {
        await client.abandon(key)
    }

    /// The cached search, if any, for drawing a list's first frame.
    public func cachedSearch(originId: String, destinationId: String, time: Date) async -> RouteSearchResult? {
        await client.data(for: RouteSearchKey(originId: originId, destinationId: destinationId, time: time))
    }

    /// Refetches a day of the list (RN `trains.refetch()`), e.g. after an error.
    public func refetchSearch(originId: String, destinationId: String, time: Date) async {
        let key = RouteSearchKey(originId: originId, destinationId: destinationId, time: time)
        await client.invalidate(RouteSearchKey.self) { $0 == key }
    }

    private func searchFetcher(
        _ key: RouteSearchKey
    ) -> @Sendable (_ epoch: Int) async throws -> Dated<RouteSearchResult> {
        { epoch in
            let reads = DayTimetables.Reads()
            let result = try await RouteSearch.search(requestedTime: key.time) { date, hour in
                let request = DayRequest(
                    originId: key.originId, destinationId: key.destinationId, date: date, hour: hour)
                // Only the list shows the open stations' trains for the picked stations' empty hours
                return try await days.get(request, reads: reads, epoch: epoch).routes(withAlternative: true)
            }
            return dated(result, reads)
        }
    }

    /// One answer's routes without the open stations' trains, as route details and the change-station picker read it
    private func dayRoutes(
        originId: String, destinationId: String, time: Date, viaStationId: String?, reads: DayTimetables.Reads,
        epoch: Int
    ) async throws -> [RouteItem] {
        let (date, hour) = RouteSearch.apiDateAndHour(time)
        let request = DayRequest(
            originId: originId, destinationId: destinationId, date: date, hour: hour, viaStationId: viaStationId)
        return try await days.get(request, reads: reads, epoch: epoch).routes(withAlternative: false)
    }

    /// The day a website trip link through a change station searches (`websiteTripRoutes` in `route-list-screen.tsx`),
    /// retried once on a dropped connection
    public func websiteTrip(
        originId: String, destinationId: String, time: Date, viaStationId: String
    ) async throws -> [RouteItem] {
        let key = WebsiteTripKey(originId: originId, destinationId: destinationId, time: time, viaStationId: viaStationId)
        return try await client.fetch(
            key, options: QueryOptions(retry: .onceOnNetworkError),
            fetchDated: { epoch in
                let reads = DayTimetables.Reads()
                let routes = try await dayRoutes(
                    originId: originId, destinationId: destinationId, time: time, viaStationId: viaStationId,
                    reads: reads, epoch: epoch)
                return dated(routes, reads)
            })
    }

    // MARK: Route details

    /// Route details' live data, opening with `route` and refreshed every minute while observed. Don't observe while a
    /// ride on this route is active: the ride's polling updates it.
    /// - Parameters: originId, destinationId: the searched pair, whose cached searches the fresh day patches
    public func details(
        of route: RouteItem, originId: String?, destinationId: String?
    ) async -> QueryObservation<RouteDetails> {
        let key = RouteDetailsKey(
            originId: originId, destinationId: destinationId, viaStationId: route.viaStationId,
            departureTime: route.departureTime, trainNumbers: route.trainNumbers
        )
        let client = client
        // The epoch comes from the cache when the fetch starts, so a reset before that can't let it patch
        return await client.observe(
            key, options: Self.detailsOptions, initialData: RouteDetails(route: route, dayRoutes: []),
            fetchDated: { (epoch: Int) -> Dated<RouteDetails> in
                let reads = DayTimetables.Reads()
                guard let first = route.trains.first, let last = route.trains.last else {
                    return dated(RouteDetails(route: route, dayRoutes: []), reads)
                }
                let viaStationId = route.viaStationId
                let routes = try await dayRoutes(
                    originId: String(first.originStationId), destinationId: String(last.destinationStationId),
                    time: route.departureTime, viaStationId: viaStationId, reads: reads, epoch: epoch)
                // A change-station search isn't what the list shows
                if viaStationId?.isEmpty ?? true, let originId, let destinationId, !routes.isEmpty {
                    await client.updateData(RouteSearchKey.self, epoch: epoch) {
                        $0.originId == originId && $0.destinationId == destinationId
                    } transform: { result in
                        let patched = RouteList.patch(result.routes, with: routes)
                        guard patched != result.routes else { return nil }
                        var updated = result
                        updated.routes = patched
                        return updated
                    }
                }
                guard var fresh = routes.selectedRide(trainNumbers: route.trainNumbers) else {
                    return dated(RouteDetails(route: route, dayRoutes: routes), reads)
                }
                fresh.viaStationId = viaStationId
                return dated(RouteDetails(route: fresh, dayRoutes: routes), reads)
            })
    }

    // MARK: Change station

    /// The route re-planned through `viaStationId`, boarding at the same time or the first later; cached for a minute.
    /// The result doesn't carry `viaStationId`: set it on the route the rider picks.
    public func changeStationRoute(
        for route: RouteItem, originId: String, destinationId: String, viaStationId: String
    ) async throws -> RouteItem? {
        let key = ChangeStationKey(
            originId: originId, destinationId: destinationId, departureTime: route.departureTime,
            viaStationId: viaStationId
        )
        return try await client.fetch(
            key, options: Self.changeStationOptions, cacheIf: Self.isReplacement, fetchDated: replacementFetcher(key)
        )
    }

    /// Warms the change-station picker for the first few stations (`prefetchChangeStations`); failures are silent.
    /// Returns once the fetches are registered with the cache.
    public func prefetchChangeStations(
        for route: RouteItem, originId: String, destinationId: String, stationIds: [String]
    ) async {
        let requests = stationIds.prefix(ReplaceChangeStation.maxPrefetch).map { stationId in
            let key = ChangeStationKey(
                originId: originId, destinationId: destinationId, departureTime: route.departureTime,
                viaStationId: stationId
            )
            return (key: key, fetch: replacementFetcher(key))
        }
        await client.prefetch(dated: requests, options: Self.changeStationOptions, cacheIf: Self.isReplacement)
    }

    // A timetable can change, so an empty replacement shouldn't stick (RN `forgetIfEmpty`)
    private static let isReplacement: @Sendable (RouteItem?) -> Bool = { $0 != nil }

    private func replacementFetcher(
        _ key: ChangeStationKey
    ) -> @Sendable (_ epoch: Int) async throws -> Dated<RouteItem?> {
        { epoch in
            let reads = DayTimetables.Reads()
            let routes = try await dayRoutes(
                originId: key.originId, destinationId: key.destinationId, time: key.departureTime,
                viaStationId: key.viaStationId, reads: reads, epoch: epoch)
            let replacement = ReplaceChangeStation.replacement(in: routes, departureTime: key.departureTime)
            // Asked again, an empty replacement asks the server again: its timetable isn't read from here
            if replacement == nil {
                let (date, hour) = RouteSearch.apiDateAndHour(key.departureTime)
                await days.drop(
                    DayRequest(
                        originId: key.originId, destinationId: key.destinationId, date: date, hour: hour,
                        viaStationId: key.viaStationId))
            }
            return dated(replacement, reads)
        }
    }
}
