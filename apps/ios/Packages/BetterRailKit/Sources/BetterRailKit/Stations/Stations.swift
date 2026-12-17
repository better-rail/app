import Foundation

public enum StationsError: Error, Sendable, Equatable {
    case resourceMissing
    case unreadable(String)
}

/// The station list with lookups by id (`data/stations.ts`). `Stations.current` is the one in use.
public struct Stations: Sendable {
    public let all: [Station]
    private let byId: [String: Station]

    public init(_ stations: [Station]) {
        all = stations
        byId = Dictionary(stations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// A station can outlive its entry (old favorites, "ghost" stations in API responses), so lookups are optional.
    public subscript(id: String) -> Station? { byId[id] }
    public subscript(id: Int) -> Station? { byId[String(id)] }

    public func name(of id: Int, in language: AppLanguage) -> String? { self[id]?.name(in: language) }

    /// The stations of the catalogue in use (`RailCatalogue.current`): the kit's `stations.json`, or a newer one the
    /// app downloaded
    public static var current: Result<Stations, StationsError> { RailCatalogue.current.stations }

    public static func load(from bundle: Bundle) throws(StationsError) -> Stations {
        guard let url = bundle.url(forResource: "stations", withExtension: "json") else { throw .resourceMissing }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw .unreadable(error.localizedDescription) }
        return try decode(data)
    }

    public static func decode(_ data: Data) throws(StationsError) -> Stations {
        struct File: Decodable { var stations: [Station] }
        do {
            return Stations(try JSONDecoder().decode(File.self, from: data).stations)
        } catch {
            throw .unreadable(String(describing: error))
        }
    }
}
