import Foundation

/// Identifies a query, like a react-query key: one struct per query, so keys and their results are typed.
public protocol QueryKey: Hashable, Sendable {
    associatedtype Value: Sendable
    /// A stable name for logs and error reports: the key's values hold stations
    static var queryName: String { get }
}

/// Whether to try a failed fetch again (react-query `retry`). `failureCount` counts the failures before this one.
public struct RetryPolicy: Sendable {
    public var shouldRetry: @Sendable (_ failureCount: Int, _ error: any Error) -> Bool

    public init(_ shouldRetry: @escaping @Sendable (_ failureCount: Int, _ error: any Error) -> Bool) {
        self.shouldRetry = shouldRetry
    }

    public static let never = RetryPolicy { _, _ in false }

    public static func count(_ retries: Int) -> RetryPolicy {
        RetryPolicy { failureCount, _ in failureCount < retries }
    }

    /// `retryOnceOnNetworkError`: once more when no response came back. Timeouts already waited, so they fail.
    public static let onceOnNetworkError = RetryPolicy { failureCount, error in
        failureCount < 1 && APIError.isNoResponse(error)
    }

    /// react-query's default `retryDelay`: 1 s, 2 s, 4 s … up to 30 s
    static func delay(failureCount: Int) -> TimeInterval {
        min(pow(2, Double(failureCount)), 30)
    }
}

extension APIError {
    /// axios `ERR_NETWORK`: the request got no response, and didn't time out or get cancelled.
    public static func isNoResponse(_ error: any Error) -> Bool {
        guard case .transport(let underlying) = error as? APIError else { return false }
        return (underlying as? URLError)?.code != .timedOut
    }
}

/// react-query v3's options as the RN app uses them; the defaults are react-query's.
public struct QueryOptions: Sendable {
    /// How long fetched data counts as fresh; `.infinity` never refetches on its own
    public var staleTime: TimeInterval
    /// How long an entry is kept after its last observer leaves; the longest one asked for wins
    public var cacheTime: TimeInterval
    /// Refetches this often while observed and the app is active; 0 or nil doesn't poll
    public var refetchInterval: TimeInterval?
    /// Refetches stale observed data when the app becomes active (`focusManager` on `AppState`)
    public var refetchOnFocus: Bool
    /// nil: react-query's default for the call, 3 retries for `observe` (`useQuery`) and none for `fetch` (`fetchQuery`)
    public var retry: RetryPolicy?

    public init(
        staleTime: TimeInterval = 0, cacheTime: TimeInterval = 5 * 60, refetchInterval: TimeInterval? = nil,
        refetchOnFocus: Bool = true, retry: RetryPolicy? = nil
    ) {
        self.staleTime = staleTime
        self.cacheTime = cacheTime
        self.refetchInterval = refetchInterval
        self.refetchOnFocus = refetchOnFocus
        self.retry = retry
    }
}

extension QueryOptions {
    var observerRetry: RetryPolicy { retry ?? .count(3) }
    var fetchRetry: RetryPolicy { retry ?? .never }

    /// `station-hours-screen.tsx`: react-query's defaults
    public static let stationInfo = QueryOptions()
    /// `fares-screen.tsx`, for the route fare and the profiles: the tariff moves about once a year
    public static let fares = QueryOptions(staleTime: 60 * 60, retry: .count(1))
}

/// A query's state; cached data stays alongside a failed refresh's error.
public struct QueryState<Value: Sendable>: Sendable {
    public var data: Value?
    /// When `data` was last fetched (or seeded); nil before any data
    public var dataUpdatedAt: Date?
    /// The last fetch's failure, cleared by the next success
    public var error: (any Error)?
    public var isFetching: Bool

    public init(data: Value? = nil, dataUpdatedAt: Date? = nil, error: (any Error)? = nil, isFetching: Bool = false) {
        self.data = data
        self.dataUpdatedAt = dataUpdatedAt
        self.error = error
        self.isFetching = isFetching
    }

    public var isInitialLoading: Bool { data == nil && isFetching }
}

/// The cache's time source; tests drive a manual one.
public protocol QueryClock: Sendable {
    var now: Date { get }
    /// Throws `CancellationError` when the sleeping task is cancelled
    func sleep(for duration: TimeInterval) async throws
}

public struct SystemQueryClock: QueryClock {
    public init() {}

    public var now: Date { Date() }

    public func sleep(for duration: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(max(duration, 0)))
    }
}

/// A fetched value built from data fetched earlier (a timetable another query downloaded): `updatedAt` is when that
/// data was fetched. The entry is as old as its data, so it turns stale and polls again when the data does, not a full
/// interval after a fetch that only read it.
public struct Dated<Value: Sendable>: Sendable {
    public var value: Value
    public var updatedAt: Date

    public init(value: Value, updatedAt: Date) {
        self.value = value
        self.updatedAt = updatedAt
    }
}
