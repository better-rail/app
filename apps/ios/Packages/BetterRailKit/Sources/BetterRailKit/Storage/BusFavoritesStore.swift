import Foundation
import Observation

/// The bus lines the rider starred at each train station, in the order starred: route details shows only these.
/// Native only: RN has no such data to import.
@MainActor
@Observable
public final class BusFavoritesStore: PersistentStore {
    public static let fileName = "bus-favorites.json"

    /// By station id
    @ObservationIgnored public let storage: FileBackedStore<[String: [FavoriteBusLine]]>

    public init(directory: URL?) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: [:])
    }

    public func lines(stationId: Int) -> [FavoriteBusLine] { storage.value[String(stationId)] ?? [] }

    /// Stars the line at the station, or unstars it. Returns whether it's starred now.
    @discardableResult
    public func toggle(_ line: BusLine, stationId: Int) throws -> Bool {
        try storage.update { stations in
            let next = BusLines.toggle(stations[String(stationId)] ?? [], line: line)
            stations[String(stationId)] = next.isEmpty ? nil : next
            return next.contains { $0.id == line.id }
        }
    }
}
