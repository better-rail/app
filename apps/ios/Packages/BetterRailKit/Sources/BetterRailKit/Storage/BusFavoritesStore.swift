import Foundation
import Observation

/// The bus lines the rider starred at each train station's stops, in the order starred: route details shows only these.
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

    /// Stars the row's line at its stop, or unstars it; `buses` are the ones the row is from. Returns whether it's starred
    /// now.
    @discardableResult
    public func toggle(_ row: BoardRow, in buses: StationBuses) throws -> Bool {
        let station = String(buses.stationId)
        return try storage.update { stations in
            let next = BusLines.toggle(stations[station] ?? [], row: row, in: buses)
            stations[station] = next.isEmpty ? nil : next
            return next.contains { $0.rowId == row.id }
        }
    }
}
