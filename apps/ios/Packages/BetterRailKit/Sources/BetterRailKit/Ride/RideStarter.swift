import Foundation
import Observation

/// The live ride's start (`startRide` in `ride.ts`), one at a time: the route shows as starting until the server's ride
/// id arrives. A start's result lands only while it's still the current start and the store still shows its route
/// without an id; a reset or an adopted ride may have replaced it meanwhile.
@MainActor
@Observable
public final class RideStarter {
    public struct Start: Hashable, Sendable {
        public let id: UUID
        public let route: RouteItem
    }

    public enum Outcome: Hashable, Sendable {
        /// The ride id is stored with the route
        case started
        /// The store moved on: the ride this start registered isn't the one it shows
        case superseded
    }

    /// The start in flight
    public private(set) var current: Start?
    public var isStarting: Bool { current != nil }

    @ObservationIgnored private let store: LiveRideStore

    public init(store: LiveRideStore) {
        self.store = store
    }

    /// Shows `route` as starting. Nil while another start runs or a ride is on; throws when the store can't take it.
    public func begin(_ route: RouteItem) throws -> Start? {
        guard current == nil, store.ride.id == nil else { return nil }
        try store.update {
            $0.route = route
            $0.routeUpdatedAt = Date()
            $0.arrivalAlarmStops = nil
            $0.arrivalAlarmRangStops = []
        }
        let start = Start(id: UUID(), route: route)
        current = start
        return start
    }

    /// Stores the server's ride id with the route, unless the store moved on
    public func finish(_ start: Start, rideId: String) -> Outcome {
        guard isShowing(start) else {
            if current?.id == start.id { current = nil }
            return .superseded
        }
        current = nil
        do {
            try store.update {
                $0.id = rideId
                $0.rideCount += 1
            }
            return .started
        } catch {
            return .superseded
        }
    }

    /// Clears the route a failed start showed, unless the store moved on. False when it's no longer the current start.
    @discardableResult
    public func fail(_ start: Start) -> Bool {
        guard current?.id == start.id else { return false }
        if isShowing(start) {
            try? store.update {
                $0.route = nil
                $0.id = nil
            }
        }
        current = nil
        return true
    }

    /// At launch: a route without a ride id is a start the app didn't live to finish, so it never registered
    public func discardUnfinished() {
        guard current == nil, store.ride.id == nil, store.ride.route != nil else { return }
        try? store.update {
            $0.route = nil
            $0.arrivalAlarmStops = nil
            $0.arrivalAlarmRangStops = []
        }
    }

    /// The start is current and the store still shows its route (or a refresh of it) without an id
    private func isShowing(_ start: Start) -> Bool {
        current?.id == start.id && store.ride.id == nil && RouteItem.isSameRoute(store.ride.route, start.route)
    }
}
