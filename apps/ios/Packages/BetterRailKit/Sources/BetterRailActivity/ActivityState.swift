import BetterRailKit
import Foundation

// The state a Live Activity starts in, from the app's ride helpers (`RideHelpers.swift`, `RideProgress.swift`), so it
// matches route details and the server's pushes. It replaces the widget's `getActivityCurrentState`, which counted every
// train with the first one's delay, decided `getOff` locally and had a transfer arrive at the change station. Later
// states come from the server's pushes; only they send `getOff`.

public enum ActivityStateError: Error, Sendable, Hashable {
    case stationNotFound
}

extension ActivityRoute {
    public func currentState(now: Date = .now) throws(ActivityStateError) -> BetterRailActivityAttributes.ContentState {
        let state = routeItem(fallback: now).rideProgress(at: now, enabled: false).state
        guard let status = ActivityStatus(state.status) else { throw .stationNotFound }
        return .init(delay: state.delay, nextStationId: state.nextStationId, status: status)
    }
}

extension ActivityStatus {
    /// Nil for the app's `loading` and `stale`, which an activity can't show
    public init?(_ status: RideStatus) {
        switch status {
        case .waitForTrain: self = .waitForTrain
        case .inTransit: self = .inTransit
        case .inExchange: self = .inExchange
        case .arrived: self = .arrived
        case .loading, .stale: return nil
        }
    }

    /// The app's status, for its ride helpers. `getOff` counts toward the arrival, as `arrived` does.
    public var rideStatus: RideStatus {
        switch self {
        case .waitForTrain: .waitForTrain
        case .inTransit: .inTransit
        case .inExchange: .inExchange
        case .getOff, .arrived: .arrived
        }
    }
}

extension BetterRailActivityAttributes.ContentState {
    public var rideState: RideState { RideState(status: status.rideStatus, delay: delay, nextStationId: nextStationId) }
}
