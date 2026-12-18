import Foundation
import Observation

/// The bus lines the rider opened lately at each train station, most recent first: route details names the ones
/// leaving soon beside the station's buses row. Native only: RN has no such data to import.
@MainActor
@Observable
public final class BusRecentsStore: PersistentStore {
    public static let fileName = "bus-recents.json"

    /// By station id
    @ObservationIgnored public let storage: FileBackedStore<[String: [RecentBusLine]]>

    public init(directory: URL?) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: [:])
    }

    public func lines(stationId: Int) -> [RecentBusLine] { storage.value[String(stationId)] ?? [] }

    /// Puts the line first among the station's recent ones
    public func remember(_ line: BusLine, stationId: Int) throws {
        try storage.update { stations in
            stations[String(stationId)] = BusLines.remember(stations[String(stationId)] ?? [], line: line)
        }
    }
}
