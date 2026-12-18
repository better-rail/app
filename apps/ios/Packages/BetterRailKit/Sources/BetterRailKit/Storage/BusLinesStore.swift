import Foundation
import Observation

/// The bus lines the rider keeps for each train station, in the order they chose them. Route details lists a
/// station's lines under it, and the buses sheet puts them first. Native only: RN has no such data to import.
@MainActor
@Observable
public final class BusLinesStore: PersistentStore {
    public static let fileName = "bus-lines.json"

    /// By station id
    @ObservationIgnored public let storage: FileBackedStore<[String: [SavedBusLine]]>

    public init(directory: URL?) {
        storage = FileBackedStore(
            file: VersionedFile(directory: directory, name: Self.fileName, schema: StoreSchema(version: 1)),
            initial: [:])
    }

    public static func appGroup() -> BusLinesStore { BusLinesStore(directory: AppGroup.containerURL) }

    public func lines(stationId: Int) -> [SavedBusLine] { storage.value[String(stationId)] ?? [] }

    /// Saves the line for the station, or removes it when it's saved. Returns whether it's saved now.
    @discardableResult
    public func toggle(_ line: BusLine, stationId: Int) throws -> Bool {
        try storage.update { stations in
            let next = BusLines.toggle(stations[String(stationId)] ?? [], line: line)
            stations[String(stationId)] = next.isEmpty ? nil : next
            return next.contains { $0.id == line.id }
        }
    }
}
