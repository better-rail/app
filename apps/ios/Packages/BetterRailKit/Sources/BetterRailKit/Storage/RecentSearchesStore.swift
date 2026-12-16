import Foundation
import Observation

/// A station the rider picked in the station search (`RecentSearchEntry` in `recent-searches.ts`)
public struct RecentSearchEntry: SyncRecordValue, Identifiable {
    /// The station id
    public var id: String
    public var updatedAt: Date

    public init(id: String, updatedAt: Date) {
        self.id = id
        self.updatedAt = updatedAt
    }

    public var syncID: String { id }
}

/// Recently searched stations (`useRecentSearchesStore`), in the order first searched; sort by `updatedAt` to show.
@MainActor
@Observable
public final class RecentSearchesStore: PersistentStore {
    public static let fileName = "recent-searches.json"

    @ObservationIgnored public let storage: FileBackedStore<SyncedList<RecentSearchEntry>>
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(directory: URL?, now: @escaping @Sendable () -> Date = Date.init) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: SyncedList())
        self.now = now
    }

    public static func appGroup() -> RecentSearchesStore { RecentSearchesStore(directory: AppGroup.containerURL) }

    public var entries: [RecentSearchEntry] { storage.value.values }

    /// Stamps a station searched again in place, or adds it at the end.
    public func save(stationId: String) throws {
        let now = now()
        try storage.update { list in
            var entries = list.values
            if let index = entries.firstIndex(where: { $0.id == stationId }) {
                entries[index].updatedAt = now
            } else {
                entries.append(RecentSearchEntry(id: stationId, updatedAt: now))
            }
            list.setValues(entries, at: now)
        }
    }

    public func remove(stationId: String) throws {
        let now = now()
        try storage.update { list in list.setValues(list.values.filter { $0.id != stationId }, at: now) }
    }

    /// RN's `root.recentSearches.entries`; after a native change only stations never seen here are added.
    @discardableResult
    public func importLegacy(_ entries: [RecentSearchEntry]) async throws -> ImportOutcome {
        let now = now()
        return try await storage.importLegacy(SyncedList(values: entries, at: now)) { native, imported in
            native.merging(imported.values, at: now)
        }
    }
}
