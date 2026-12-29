import Foundation
import Observation

/// The live ride and its arrival alarm choices (`getRideSnapshot` in `ride.ts`, without the runtime-only fields).
/// The device's alarm itself stays in `arrival-alarm.json`.
public struct LiveRide: Codable, Sendable, Hashable {
    public var id: String?
    public var route: RouteItem?
    /// When the route's live data was last read, for the ride history
    public var routeUpdatedAt: Date?
    /// Rides started on this device; the 4th asks for a review
    public var rideCount: Int
    public var arrivalAlarm: ArrivalAlarm?
    /// The stops the rider chose, by train; nil for the next stop
    public var arrivalAlarmStops: [Int]?
    /// The stops whose alarm already rang this ride, by train
    public var arrivalAlarmRangStops: [Int]
    /// A ride whose server-side alarm couldn't be removed yet
    public var pendingArrivalAlarmRemoval: String?

    public init(
        id: String? = nil, route: RouteItem? = nil, routeUpdatedAt: Date? = nil, rideCount: Int = 0,
        arrivalAlarm: ArrivalAlarm? = nil, arrivalAlarmStops: [Int]? = nil, arrivalAlarmRangStops: [Int] = [], pendingArrivalAlarmRemoval: String? = nil
    ) {
        self.id = id
        self.route = route
        self.routeUpdatedAt = routeUpdatedAt
        self.rideCount = rideCount
        self.arrivalAlarm = arrivalAlarm
        self.arrivalAlarmStops = arrivalAlarmStops
        self.arrivalAlarmRangStops = arrivalAlarmRangStops
        self.pendingArrivalAlarmRemoval = pendingArrivalAlarmRemoval
    }

    /// The part the arrival alarm reads and writes
    public var arrivalAlarmRide: ArrivalAlarmRideState {
        get {
            ArrivalAlarmRideState(
                id: id, route: route, arrivalAlarm: arrivalAlarm, arrivalAlarmStops: arrivalAlarmStops,
                arrivalAlarmRangStops: arrivalAlarmRangStops, pendingArrivalAlarmRemoval: pendingArrivalAlarmRemoval)
        }
        set {
            id = newValue.id
            route = newValue.route
            arrivalAlarm = newValue.arrivalAlarm
            arrivalAlarmStops = newValue.arrivalAlarmStops
            arrivalAlarmRangStops = newValue.arrivalAlarmRangStops
            pendingArrivalAlarmRemoval = newValue.pendingArrivalAlarmRemoval
        }
    }
}

/// `live-ride.json` in the App Group, next to `arrival-alarm.json`.
@MainActor
@Observable
public final class LiveRideStore: PersistentStore {
    public static let fileName = "live-ride.json"

    @ObservationIgnored public let storage: FileBackedStore<LiveRide>

    public init(directory: URL?) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: LiveRide())
    }

    public static func appGroup() -> LiveRideStore { LiveRideStore(directory: AppGroup.containerURL) }

    public var ride: LiveRide { storage.value }

    public func update(_ body: (inout LiveRide) -> Void) throws {
        try storage.update(body)
    }

    /// RN's `root.ride`. After a native change the native ride stays; only the ride count takes the higher of the two.
    @discardableResult
    public func importLegacy(_ legacy: LiveRide) async throws -> ImportOutcome {
        try await storage.importLegacy(legacy) { native, imported in
            var merged = native
            merged.rideCount = max(native.rideCount, imported.rideCount)
            return merged
        }
    }
}
