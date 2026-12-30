import Foundation

/// `["serviceStatus"]` (`use-service-status.ts`): the network's status, shared by the status screens and the home
/// screen's glance at it
public struct ServiceStatusKey: QueryKey {
    public typealias Value = ServiceStatusSnapshot
    public static let queryName = "serviceStatus"

    public init() {}
}

/// `["stationDepartures", stationId]` (`use-station-info.ts`); nil when the server has no timetable to answer from.
/// Fetch it with `ServiceStatusAPI.getNextTrains`.
public struct StationDeparturesKey: QueryKey {
    public typealias Value = StationDepartures?
    public static let queryName = "stationDepartures"

    public var stationId: String

    public init(stationId: String) {
        self.stationId = stationId
    }
}

/// `["stationInfo", stationId, locale]` (`use-station-info.ts`); nil when there is no page to show. Fetch it with
/// `ServiceStatusAPI.getStationInfo`.
public struct StationPageKey: QueryKey {
    public typealias Value = StationInfo?
    public static let queryName = "stationInfo"

    public var stationId: String
    public var language: AppLanguage

    public init(stationId: String, language: AppLanguage) {
        self.stationId = stationId
        self.language = language
    }
}

extension QueryOptions {
    /// `useServiceStatus()`: refreshed every half minute while a status screen is open
    public static let serviceStatus = QueryOptions(staleTime: 10, refetchInterval: 30, retry: .count(1))
    /// `useServiceStatus({ background: true })`, for the home screen's banner and icon, which only glance at the
    /// status: refreshed every few minutes. A status screen open at the same time still refreshes the shared data at
    /// its own pace.
    public static let serviceStatusGlance = QueryOptions(staleTime: 60, refetchInterval: 5 * 60, retry: .count(1))
    /// `useStationDepartures`: refreshed every half minute while the station's card is up
    public static let stationDepartures = QueryOptions(staleTime: 10, refetchInterval: 30, retry: .count(1))
    /// `useStationInfo`: the page changes rarely, so an hour before it is asked for again and a day in the cache
    public static let stationPage = QueryOptions(staleTime: 60 * 60, cacheTime: 24 * 60 * 60, retry: .count(1))
}

extension QueryState where Value == ServiceStatusSnapshot {
    /// Bridges the first frames of a status screen, before its observation delivers the query cache's own state.
    public func bridged(by fallback: Self, now: Date = .now) -> Self {
        guard isInitialLoading, error == nil, let fetched = fallback.dataUpdatedAt,
            now.timeIntervalSince(fetched) < QueryOptions.serviceStatus.cacheTime
        else { return self }
        return QueryState(data: fallback.data, dataUpdatedAt: fetched, isFetching: true)
    }
}

extension Fetched {
    /// A station query's state: loading until its first answer, and unavailable when that fetch failed, so a card
    /// falls back to what it has rather than waiting on a server that doesn't answer
    public init(_ state: QueryState<Value?>) {
        if let data = state.data {
            self.init(.some(data))
        } else {
            self = state.error == nil ? .loading : .unavailable
        }
    }
}
