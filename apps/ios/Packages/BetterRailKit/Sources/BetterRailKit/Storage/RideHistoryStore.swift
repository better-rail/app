import Foundation
import Observation

/// Every live ride taken on this device, in `ride-history.json`. Nothing shows it yet: it's kept for the statistics
/// screen. It never leaves the device through the app.
///
/// Recording never waits, throws or fails for the caller, so the history can't hold up the live ride. The file is
/// written about twice per ride (its start and its end, see `RideRecord.isCovered`) and first read when there's something to record, not at launch.
@MainActor
@Observable
public final class RideHistoryStore: PersistentStore {
    public static let fileName = "ride-history.json"

    @ObservationIgnored public let storage: FileBackedStore<RideHistory>
    /// What isn't in the store yet, with the store's generation when it was reported: "Delete all data" since drops it
    @ObservationIgnored private var pending: [(generation: Int, change: (inout RideHistory) -> Void)] = []
    @ObservationIgnored private var flushing: Task<Void, Never>?

    public init(directory: URL?) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: RideHistory())
    }

    public var rides: [RideRecord] { storage.value.rides }

    /// Adds the ride, or what this sighting of it knows
    public func record(_ ride: RideRecord) {
        enqueue { $0.record(ride) }
    }

    /// The ride's final delay, as the server reported its arrival
    public func recordArrival(rideId: String, delay: Int) {
        enqueue { $0.recordArrival(rideId: rideId, delay: delay) }
    }

    /// Stores what a locked phone or a failed write kept back; nothing to do otherwise
    public func retry() {
        guard !pending.isEmpty || storage.writeError != nil else { return }
        flush()
    }

    /// Waits until everything recorded so far was handled, for tests
    func settle() async {
        while let flushing { await flushing.value }
    }

    private func enqueue(_ change: @escaping (inout RideHistory) -> Void) {
        pending.append((storage.generation, change))
        flush()
    }

    private func flush() {
        guard flushing == nil else { return }
        flushing = Task {
            await load()
            // No suspension from here to the update: a reset either already dropped these, or erases them
            let changes = pending.filter { $0.generation == storage.generation }
            do {
                try storage.update { history in changes.forEach { $0.change(&history) } }
                pending = []
            } catch StoreError.unreadable, StoreError.resetting {
                pending = []
            } catch {
                // Not readable yet: kept for `retry` or the next ride
                pending = changes
            }
            flushing = nil
            try? await save()
        }
    }
}
