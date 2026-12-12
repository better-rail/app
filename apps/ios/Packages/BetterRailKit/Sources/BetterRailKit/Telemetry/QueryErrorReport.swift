import Foundation

/// How a failed query reaches Sentry, if at all (`QueryCache` `onError` in `app/_layout.tsx`, `network-errors.ts`).
public struct QueryErrorReport: Sendable, Hashable {
    public enum Level: Sendable, Hashable {
        case error, warning
    }

    public var level: Level
    /// Groups connectivity blips into one issue; nil keeps Sentry's grouping
    public var fingerprint: [String]?

    /// RN's longest request timeout: a network error within this long of the app leaving or returning to the
    /// foreground may have been in flight while it was suspended (`MAX_REQUEST_MS`)
    public static let suspensionWindow: TimeInterval = 30

    /// nil when the error isn't reported: an expected "no routes", or a network error around a suspension.
    /// - Parameters:
    ///   - isActive: the app is in the foreground (`AppState.currentState === "active"`)
    ///   - lastStateChange: the app's last move between active, inactive and background
    public static func make(
        for error: any Error, isActive: Bool, lastStateChange: Date?, now: Date = .now
    ) -> QueryErrorReport? {
        if error is RoutesNotFoundError { return nil }
        if APIError.isNetworkError(error) {
            let recent = lastStateChange.map { now.timeIntervalSince($0) < suspensionWindow } ?? false
            if !isActive || recent { return nil }
            return QueryErrorReport(level: .warning, fingerprint: ["axios-network-error"])
        }
        if APIError.isUpstreamTimeout(error) {
            return QueryErrorReport(level: .warning, fingerprint: ["rail-api-upstream-timeout"])
        }
        return QueryErrorReport(level: .error, fingerprint: nil)
    }
}

extension APIError {
    /// `isNetworkError`: no response at all (axios `ERR_NETWORK`, `ECONNABORTED`, `ETIMEDOUT`), timeouts included
    public static func isNetworkError(_ error: any Error) -> Bool {
        if case .transport = error as? APIError { true } else { false }
    }

    /// `isUpstreamTimeout`: the server's 504 when the Israel Railways API it relays to misses its deadline
    public static func isUpstreamTimeout(_ error: any Error) -> Bool {
        if case .httpStatus(504, _) = error as? APIError { true } else { false }
    }
}
