import Foundation

/// Why starting a ride failed, for Sentry (`ride-errors.ts`). The messages are diagnostics, not UI text.
public struct RideStartError: Error, Sendable, Hashable {
    public enum Stage: String, Sendable, Hashable {
        case pushToken = "push_token"
        case api
        case notification
        case liveActivity = "live_activity"
        case unsupported
    }

    /// Server reasons that are the rider's timing, not a bug (`BENIGN_SERVER_REASONS`)
    static let benignServerReasons: Set<String> = ["ride_in_past", "ride_in_future"]

    public var stage: Stage
    public var message: String
    public var status: Int?
    public var serverReason: String?

    public init(stage: Stage, message: String, status: Int? = nil, serverReason: String? = nil) {
        self.stage = stage
        self.message = message
        self.status = status
        self.serverReason = serverReason
    }

    /// `toRideApiError`: a failed ride request, with the HTTP status and the server's `reason` when it answered.
    public init(apiError: APIError) {
        switch apiError {
        case .httpStatus(let status, let body):
            struct Reason: Decodable { var reason: String? }
            let reason = (try? JSONDecoder().decode(Reason.self, from: body))?.reason
            self.init(
                stage: .api, message: "Couldn't start ride: \(reason ?? "HTTP \(status)")", status: status,
                serverReason: reason
            )
        case .transport(let error):
            let code = (error as? URLError).map { "URL error \($0.code.rawValue)" } ?? "network error"
            self.init(stage: .api, message: "Couldn't start ride: \(code)")
        default:
            self.init(stage: .api, message: "Couldn't start ride")
        }
    }

    /// Sentry tags, always all three so a missing tag can't hide an event from a filter (`rideStartErrorTags`). Errors
    /// that aren't a `RideStartError` get the "unknown" stage.
    public static func tags(for error: any Error) -> [String: String] {
        let rideError = error as? RideStartError
        return [
            "ride_start_stage": rideError?.stage.rawValue ?? "unknown",
            "ride_start_status": rideError?.status.map(String.init) ?? "none",
            "ride_start_reason": rideError?.serverReason ?? "none",
        ]
    }

    public enum Level: String, Sendable { case warning, error }

    /// `rideStartErrorLevel`: offline, Live Activities turned off, or a train that already left or is too far away is
    /// worth counting but not fixable in code.
    public static func level(for error: any Error) -> Level {
        guard let error = error as? RideStartError else { return .error }
        if error.stage == .unsupported { return .warning }
        if let reason = error.serverReason, benignServerReasons.contains(reason) { return .warning }
        if error.stage == .api && error.status == nil { return .warning }
        return .error
    }
}

/// How the native Live Activity start failed (the codes `RNBetterRail.startActivity` rejected with).
public enum LiveActivityStartFailure: Sendable, Hashable {
    /// The ride request got no response (a `URLError` code when there was one), or the server's ride id never came
    case noResponse(urlErrorCode: Int?)
    case serverRejected(status: Int?, reason: String?)
    case pushTokenTimeout
    /// Live Activities are turned off in Settings
    case activitiesDisabled
    /// Anything else: the activity request failed, or it ended before the ride started
    case other(code: String?)
}

extension RideStartError {
    /// `toLiveActivityError`: maps the native start's failure onto the stages Android reports, so an offline start or
    /// a ride in the past isn't counted as an app bug.
    public init(_ failure: LiveActivityStartFailure) {
        switch failure {
        case .noResponse(let urlErrorCode):
            let detail = urlErrorCode.map { "URL error \($0)" } ?? "no response"
            self.init(stage: .api, message: "Couldn't start ride: \(detail)")
        case .serverRejected(let status, let reason):
            let status = status.flatMap { $0 > 0 ? $0 : nil }
            let detail = reason ?? status.map { "HTTP \($0)" } ?? "server reported failure"
            self.init(stage: .api, message: "Couldn't start ride: \(detail)", status: status, serverReason: reason)
        case .pushTokenTimeout:
            self.init(stage: .pushToken, message: "Timed out waiting for the live activity push token")
        case .activitiesDisabled:
            self.init(stage: .unsupported, message: "Live Activities are turned off")
        case .other(let code):
            self.init(stage: .liveActivity, message: "Couldn't start the live activity\(code.map { " (\($0))" } ?? "")")
        }
    }
}
