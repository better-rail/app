import Foundation
import Observation

extension RecurringRide: SyncRecordValue {
    public var syncID: String { id }
}

/// The device's recurring rides (`useRecurringRidesStore`). One-time rides whose train left are dropped on load.
@MainActor
@Observable
public final class RecurringRidesStore: PersistentStore {
    public static let fileName = "recurring-rides.json"

    @ObservationIgnored public let storage: FileBackedStore<SyncedList<RecurringRide>>
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(directory: URL?, now: @escaping @Sendable () -> Date = Date.init) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: SyncedList(),
            prepare: { list in
                let now = now()
                list.setValues(RecurringRidesState(loading: list.values, now: now).rides, at: now)
            })
        self.now = now
    }

    public static func appGroup() -> RecurringRidesStore { RecurringRidesStore(directory: AppGroup.containerURL) }

    public var rides: [RecurringRide] { storage.value.values }
    public var state: RecurringRidesState { RecurringRidesState(rides: rides) }

    public func save(_ ride: RecurringRide) throws {
        try change { $0.save(ride, now: $1) }
    }

    /// `save`, then waits until it's on disk: the ride only auto-starts once it's kept
    public func saveDurably(_ ride: RecurringRide) async throws {
        try save(ride)
        try await storage.save()
    }

    public func setEnabled(id: String, _ enabled: Bool) throws {
        try change { state, _ in state.setEnabled(id: id, enabled) }
    }

    public func remove(id: String) throws {
        try change { state, _ in state.remove(id: id) }
    }

    /// Drops one-time rides whose train left. Returns whether anything changed: unchanged rides don't re-sync.
    @discardableResult
    public func pruneExpired() throws -> Bool {
        let now = now()
        return try storage.update(nativeEdit: false) { list in
            var state = RecurringRidesState(rides: list.values)
            let changed = state.pruneExpired(now: now)
            list.setValues(state.rides, at: now)
            return changed
        }
    }

    /// The saved rides for the device sync. Loads them first and throws rather than reading as empty.
    public func loadedRides() async throws -> [RecurringRide] {
        await load()
        switch status {
        case .ready: return rides
        case .notLoaded: throw StoreError.notLoaded
        case .unreadable: throw StoreError.unreadable
        case .unavailable: throw StoreError.unavailable
        }
    }

    /// RN's `root.recurringRides.rides`. After a native change, RN rides the rider never had here (live or deleted)
    /// follow theirs, up to the server's limit, as on Android.
    @discardableResult
    public func importLegacy(_ rides: [RecurringRide]) async throws -> ImportOutcome {
        let now = now()
        let imported = SyncedList(values: RecurringRidesState(loading: rides, now: now).rides, at: now)
        return try await storage.importLegacy(imported) { native, imported in
            var merged = native.merging(imported.values, at: now)
            merged.setValues(Array(merged.values.prefix(RecurringRidesState.maxRides)), at: now)
            return merged
        }
    }

    private func change(_ body: (inout RecurringRidesState, Date) -> Void) throws {
        let now = now()
        try storage.update { list in
            var state = RecurringRidesState(rides: list.values)
            body(&state, now)
            list.setValues(state.rides, at: now)
        }
    }
}
