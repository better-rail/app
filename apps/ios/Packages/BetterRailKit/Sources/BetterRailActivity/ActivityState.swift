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

    /// The app's status, for its ride helpers; nil for `getOff`, which the app has no counterpart for
    public var rideStatus: RideStatus? {
        switch self {
        case .waitForTrain: .waitForTrain
        case .inTransit: .inTransit
        case .inExchange: .inExchange
        case .arrived: .arrived
        case .getOff: nil
        }
    }
}

/// A pushed state read with the app's ride helpers. `getOff` is about the leg that ends at the next station, which at a
/// change isn't the train `train(atStation:)` finds.
extension RouteItem {
    /// The train the state is about
    public func train(for state: BetterRailActivityAttributes.ContentState) -> Train? {
        state.status == .getOff ? alightingTrain(atStation: state.nextStationId) : train(atStation: state.nextStationId)
    }

    /// When the state started, for the progress ring; nil when its station isn't part of the route
    public func statusStartDate(_ state: BetterRailActivityAttributes.ContentState, activityStartDate: Date, now: Date) -> Date? {
        guard let status = state.status.rideStatus else {
            return getOffInterval(nextStationId: state.nextStationId, delay: state.delay)?.start
        }
        let rideState = RideState(status: status, delay: state.delay, nextStationId: state.nextStationId)
        return statusStartDate(rideState, activityStartDate: activityStartDate, now: now)
    }

    /// When the state ends: the (delayed) departure while waiting, else the arrival
    public func statusEndDate(_ state: BetterRailActivityAttributes.ContentState, now: Date) -> Date? {
        guard let status = state.status.rideStatus else {
            return getOffInterval(nextStationId: state.nextStationId, delay: state.delay)?.end
        }
        return statusEndDate(RideState(status: status, delay: state.delay, nextStationId: state.nextStationId), now: now)
    }
}
