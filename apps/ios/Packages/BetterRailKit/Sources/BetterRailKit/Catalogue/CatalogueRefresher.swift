import Foundation

/// Brings the downloaded catalogue up to the server's (`GET /catalogue`, `GET /catalogue/:part`). The app runs it when
/// it opens and when it comes back to the foreground.
///
/// Every part the server has in another version than the one in use is downloaded and checked, and they are taken in
/// together: the lines name stations and the lines' paths name tracks, so half a change must not land. A part that
/// doesn't read is left as it is, with the ones that lean on it.
public struct CatalogueRefresher: Sendable {
    public var client: APIClient
    public var cache: CatalogueCache
    /// Whether the tracks and the lines' paths over them read, and go together. The kit doesn't know the tracks'
    /// shape (`BetterRailTracks`), so the app says.
    public var tracksRead: @Sendable (_ network: Data, _ serviceLines: Data) -> Bool
    /// The app's own copy of a tracks part, for when only the other one of the pair changes
    public var shippedTracks: @Sendable (CataloguePart) -> Data?

    public init(
        client: APIClient, cache: CatalogueCache,
        tracksRead: @escaping @Sendable (_ network: Data, _ serviceLines: Data) -> Bool,
        shippedTracks: @escaping @Sendable (CataloguePart) -> Data?
    ) {
        self.client = client
        self.cache = cache
        self.tracksRead = tracksRead
        self.shippedTracks = shippedTracks
    }

    /// The parts that changed; none when the catalogue in use is the server's, or the server's can't be read by this
    /// build
    @discardableResult
    public func refresh() async throws -> Set<CataloguePart> {
        var asking = try client.makeRequest(method: "GET", path: "catalogue")
        // Always the server's own word: a manifest out of the URL cache would hide a change for as long as it is fresh
        asking.cachePolicy = .reloadIgnoringLocalCacheData
        let manifest = try await client.send(asking, as: CatalogueManifest.self)
        guard manifest.schemaVersion <= CatalogueManifest.supportedSchema else { return [] }

        var downloads: [CataloguePart: (version: String, data: Data)] = [:]
        var dropped = Set<CataloguePart>()
        for part in CataloguePart.allCases {
            guard let version = manifest.version(of: part), version != cache.version(of: part) else { continue }
            if version == cache.shipped?.version(of: part) {
                // The server is back on what this build ships: the download in its way goes
                dropped.insert(part)
                continue
            }
            let request = try client.makeRequest(
                method: "GET", path: "catalogue/\(part.rawValue)", query: [URLQueryItem(name: "v", value: version)])
            downloads[part] = (version, try await client.send(request))
        }

        if let data = downloads[.stations]?.data, RailCatalogue.stations(from: data) == nil { downloads[.stations] = nil }
        if let data = downloads[.lines]?.data, RailCatalogue.lines(from: data) == nil { downloads[.lines] = nil }
        // The tracks and the paths go in as a pair that reads, or not at all
        let tracks: [CataloguePart] = [.network, .serviceLines]
        if tracks.contains(where: { downloads[$0] != nil || dropped.contains($0) }) {
            func resulting(_ part: CataloguePart) -> Data? {
                if dropped.contains(part) { return shippedTracks(part) }
                return downloads[part]?.data ?? cache.data(of: part) ?? shippedTracks(part)
            }
            let read = resulting(.network).flatMap { network in
                resulting(.serviceLines).map { tracksRead(network, $0) }
            }
            if read != true {
                for part in tracks {
                    downloads[part] = nil
                    dropped.remove(part)
                }
            }
        }

        guard !downloads.isEmpty || !dropped.isEmpty else { return [] }
        try cache.commit(downloads, dropping: dropped)
        return Set(downloads.keys).union(dropped)
    }

}
