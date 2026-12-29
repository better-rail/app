import BetterRailKit
import Foundation

/// What the ride history can only learn from the activities, as the app may not open during the ride
public enum LiveActivityRideEvent: Sendable, Hashable {
    /// The server tracks a ride it started with push-to-start (a recurring ride's, or Siri's)
    case pushStarted(rideId: String, attributes: BetterRailActivityAttributes)
    /// The activity ended showing the ride arrived, with its final delay
    case arrived(rideId: String, delay: Int)
}

extension RideHistoryStore {
    public func record(_ event: LiveActivityRideEvent) {
        switch event {
        case .pushStarted(let rideId, let attributes):
            let start = attributes.activityStartDate
            record(
                RideRecord(
                    id: rideId, route: attributes.route.routeItem(fallback: start), delaysAt: start, source: .automatic,
                    startedAt: start))
        case .arrived(let rideId, let delay):
            recordArrival(rideId: rideId, delay: delay)
        }
    }
}
