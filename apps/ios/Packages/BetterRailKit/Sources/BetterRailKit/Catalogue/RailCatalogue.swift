import Foundation
import Synchronization

/// The catalogue the app runs on: the stations and the lines, each from the downloaded part when there is a readable
/// one and from the bundle otherwise. `Stations.current`, `StationSearch.current`, `RailLines` and `ServicePatterns`
/// read the one in use.
public struct RailCatalogue: Sendable {
    public let stations: Result<Stations, StationsError>
    public let search: StationSearch
    public let lines: LineCatalogue

    public init(stations: Result<Stations, StationsError>, lines: LineCatalogue) {
        self.stations = stations
        search = StationSearch(stations: (try? stations.get().all) ?? [])
        self.lines = lines
    }

    /// The downloaded parts over the bundled ones. A downloaded part that doesn't read falls back to the bundle's.
    public static func load(cache: CatalogueCache?, bundle: Bundle? = nil) -> RailCatalogue {
        let bundle = bundle ?? .module
        let stations: Result<Stations, StationsError> =
            cache?.data(of: .stations).flatMap(Self.stations(from:)).map(Result.success)
            ?? Result { () throws(StationsError) in try Stations.load(from: bundle) }
        let bundledLines = bundle.url(forResource: "lines", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        let lines =
            cache?.data(of: .lines).flatMap(Self.lines(from:)) ?? bundledLines.flatMap(Self.lines(from:))
            ?? LineCatalogue(lines: [])
        return RailCatalogue(stations: stations, lines: lines)
    }

    /// A stations part that reads and has stations in it; nil for one that must not replace the catalogue in use
    public static func stations(from data: Data) -> Stations? {
        guard let stations = try? Stations.decode(data), !stations.all.isEmpty else { return nil }
        return stations
    }

    /// A lines part that reads and has lines in it
    public static func lines(from data: Data) -> LineCatalogue? {
        guard let lines = try? LineCatalogue(data: data), !lines.lines.isEmpty else { return nil }
        return lines
    }

    // MARK: The one in use

    private static let inUse = Mutex(load(cache: .appGroup()))

    /// The catalogue in use: read at the process' first look at it, and replaced when a refresh brings a newer one
    public static var current: RailCatalogue { inUse.withLock { $0 } }

    /// Puts the cache's catalogue in use, after a refresh changed it
    public static func reload(from cache: CatalogueCache?) {
        let catalogue = load(cache: cache)
        inUse.withLock { $0 = catalogue }
    }
}
