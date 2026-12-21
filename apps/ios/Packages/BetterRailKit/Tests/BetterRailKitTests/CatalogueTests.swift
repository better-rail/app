import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// A catalogue server: the manifest and the parts it has, and the paths it was asked for
private final class CatalogueTransport: HTTPTransport {
    let manifest = Mutex<String>("")
    let parts = Mutex<[String: String]>([:])
    let asked = Mutex<[String]>([])
    /// The paths asked for past the URL cache
    let uncached = Mutex<[String]>([])

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let name = url.lastPathComponent
        asked.withLock { $0.append(name + (url.query().map { "?\($0)" } ?? "")) }
        if request.cachePolicy == .reloadIgnoringLocalCacheData { uncached.withLock { $0.append(name) } }
        let body: String? = name == "catalogue" ? manifest.withLock { $0 } : parts.withLock { $0[name] }
        let response = try #require(
            HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil))
        return (Data((body ?? "").utf8), response)
    }
}

private func line(_ id: String, _ stationIds: [String]) -> RailLine {
    RailLine(
        id: id, color: "#000000", textColor: "#FFFFFF", name: StatusText(he: id, en: id, ru: id, ar: id),
        stationIds: stationIds)
}

private let stationsPart = #"{"stations":[{"id":"9000","hebrew":"חדשה","english":"New Station","russian":"Новая","arabic":"جديدة","alias":[],"lat":32,"lon":35}]}"#
private let linesPart = """
    {"lines":[{"id":"51","color":"#123456","textColor":"#FFFFFF","name":{"he":"א","en":"A","ru":"A","ar":"A"},"stationIds":["9000"]}],
     "patterns":{"weekday":{"lines":["51"],"irregular":[],"terminals":[],"skipped":[{"lineId":"51","stationId":"1"}]},
                 "holiday":{"lines":[],"irregular":[],"terminals":[],"skipped":[]}},
     "retired":{"5":["51"]}}
    """

@Suite struct CatalogueTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "catalogue-\(UUID().uuidString)")
    private let shipped = CatalogueManifest(parts: [
        "stations": .init(version: "s1"), "lines": .init(version: "l1"), "network": .init(version: "n1"),
        "serviceLines": .init(version: "p1"),
    ])

    private func cache(shipped: CatalogueManifest? = nil) -> CatalogueCache {
        CatalogueCache(directory: directory, shipped: shipped ?? self.shipped)
    }

    private func refresher(_ transport: CatalogueTransport, tracksRead: Bool = true) -> CatalogueRefresher {
        CatalogueRefresher(
            client: APIClient(configuration: .local, transport: transport), cache: cache(),
            tracksRead: { _, _ in tracksRead }, shippedTracks: { _ in Data("shipped".utf8) })
    }

    private func manifest(_ versions: [String: String], schema: Int = 1) -> String {
        let parts = versions.map { #""\#($0)":{"version":"\#($1)"}"# }.joined(separator: ",")
        return #"{"schemaVersion":\#(schema),"parts":{\#(parts)}}"#
    }

    // MARK: The bundle

    @Test func theBundledCatalogueReads() throws {
        let catalogue = RailCatalogue.load(cache: nil)
        #expect(try catalogue.stations.get()["3700"]?.english == "Tel Aviv - Savidor Center")
        #expect(catalogue.lines.lines.count > 10)
        #expect(catalogue.lines.pattern(for: .weekday).lines.count > 10)
        #expect(!catalogue.search.search("Haifa").isEmpty)
        // The manifest names every part this build ships
        let manifest = try #require(CatalogueManifest.bundled)
        #expect(manifest.schemaVersion == CatalogueManifest.supportedSchema)
        for part in CataloguePart.allCases { #expect(manifest.version(of: part) != nil) }
    }

    // MARK: Lines

    @Test func aLinesPartReadsWithWhatThisBuildKnows() throws {
        let lines = try LineCatalogue(data: Data(linesPart.utf8))
        #expect(lines.lines.map(\.id) == ["51"])
        #expect(lines.line("51")?.name.en == "A")
        #expect(lines.pattern(for: .weekday).skipped == [LineStation(lineId: "51", stationId: "1")])
        // A day type the file lacks runs nothing; one this build doesn't know is left out
        #expect(lines.pattern(for: .night).lines.isEmpty)
        #expect(lines.retired == ["5": ["51"]])
        #expect(lines.lineInForce("5")?.id == "51")
        #expect(lines.lineInForce("51")?.id == "51")
        #expect(lines.lineInForce("77") == nil)
    }

    /// The server's `linesInForce` cases (`lines-in-force.test.ts`)
    @Test func retiredLinesGiveWayToTheLinesThatTookOver() {
        let catalogue = LineCatalogue(
            lines: [line("1", ["100", "200", "300"]), line("51", ["100", "200"]), line("52", ["200", "300"])],
            retired: ["5": ["51", "52"], "9": [], "4": ["5"]])
        #expect(catalogue.linesInForce(nil, at: "100") == nil)
        #expect(catalogue.linesInForce(["1", "51"], at: "100") == ["1", "51"])
        #expect(catalogue.linesInForce(["52"], at: "100") == ["52"])

        #expect(catalogue.linesInForce(["5"], at: "100") == ["51"])
        #expect(catalogue.linesInForce(["5"], at: "300") == ["52"])
        #expect(catalogue.linesInForce(["5"], at: "200") == ["51", "52"])
        #expect(catalogue.linesInForce(["1", "5", "51"], at: "100") == ["1", "51"])
        #expect(catalogue.linesInForce(["4"], at: "300") == ["52"])

        #expect(catalogue.linesInForce(["9"], at: "100") == nil)
        #expect(catalogue.linesInForce(["nope"], at: "100") == nil)
        #expect(catalogue.linesInForce(["1", "9"], at: "100") == ["1"])

        let looping = LineCatalogue(lines: catalogue.lines, retired: ["a": ["b"], "b": ["a", "1"]])
        #expect(looping.linesInForce(["a"], at: "100") == ["1"])
        #expect(looping.lineInForce("a")?.id == "1")
    }

    @Test func followedStationsMoveToTheLinesInForce() {
        let catalogue = LineCatalogue(
            lines: [line("1", ["100"]), line("51", ["100"])], retired: ["5": ["51"], "9": []])
        let alerts = [
            StationAlert(stationId: "100", lineIds: ["5"], dayTypes: [.weekday]),
            StationAlert(stationId: "100", lineIds: ["9"]),
            StationAlert(stationId: "200", lineIds: ["1"]),
            StationAlert(stationId: "300"),
        ]
        #expect(
            alerts.inForce(in: catalogue) == [
                StationAlert(stationId: "100", lineIds: ["51"], dayTypes: [.weekday]),
                StationAlert(stationId: "100"),
                StationAlert(stationId: "200", lineIds: ["1"]),
                StationAlert(stationId: "300"),
            ])
        // Nothing retired: the list as it was
        #expect(Array(alerts.suffix(2)).inForce(in: catalogue) == Array(alerts.suffix(2)))
    }

    // MARK: The cache

    @Test func aDownloadedPartCountsUntilTheAppShipsAnother() throws {
        let cache = cache()
        #expect(cache.version(of: .stations) == "s1")
        #expect(cache.data(of: .stations) == nil)

        try cache.commit([.stations: ("s2", Data(stationsPart.utf8))])
        #expect(cache.version(of: .stations) == "s2")
        #expect(cache.data(of: .stations) == Data(stationsPart.utf8))
        #expect(cache.version(of: .lines) == "l1")
        #expect(try RailCatalogue.load(cache: cache).stations.get().all.map(\.id) == ["9000"])

        // A later download replaces the file
        try cache.commit([.stations: ("s3", Data(stationsPart.utf8))])
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        #expect(files == ["index.json", "stations-s3.json"])

        // An app update ships its own stations: the download is of an older build's time
        var updated = shipped
        updated.parts["stations"] = .init(version: "s4")
        #expect(self.cache(shipped: updated).data(of: .stations) == nil)
        #expect(self.cache(shipped: updated).version(of: .stations) == "s4")
        // A build without a manifest never prefers a download
        #expect(CatalogueCache(directory: directory, shipped: nil).data(of: .stations) == nil)

        try cache.commit([:], dropping: [.stations])
        #expect(cache.version(of: .stations) == "s1")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["index.json"])
    }

    @Test func aDownloadedPartThatDoesNotReadGivesWayToTheBundle() throws {
        let cache = cache()
        try cache.commit([.stations: ("s2", Data("{}".utf8)), .lines: ("l2", Data(#"{"lines":[],"patterns":{}}"#.utf8))])
        let catalogue = RailCatalogue.load(cache: cache)
        #expect(try catalogue.stations.get()["3700"] != nil)
        #expect(catalogue.lines.lines.count > 10)
    }

    // MARK: Refreshing

    @Test func refreshDownloadsThePartsTheServerChanged() async throws {
        let transport = CatalogueTransport()
        transport.manifest.withLock {
            $0 = manifest(["stations": "s2", "lines": "l2", "network": "n1", "serviceLines": "p1", "fares": "f1"])
        }
        transport.parts.withLock { $0 = ["stations": stationsPart, "lines": linesPart] }

        let changed = try await refresher(transport).refresh()
        #expect(changed == [.stations, .lines])
        #expect(transport.asked.withLock { $0 } == ["catalogue", "stations?v=s2", "lines?v=l2"])
        // The manifest is never a cached one; a part under its version never changes, so it may be
        #expect(transport.uncached.withLock { $0 } == ["catalogue"])
        let catalogue = RailCatalogue.load(cache: cache())
        #expect(try catalogue.stations.get()["9000"]?.english == "New Station")
        #expect(catalogue.lines.lineInForce("5")?.id == "51")

        // Up to date: only the manifest is asked for
        transport.asked.withLock { $0 = [] }
        #expect(try await refresher(transport).refresh().isEmpty)
        #expect(transport.asked.withLock { $0 } == ["catalogue"])

        // The server is back on what the app ships: the download goes
        transport.manifest.withLock {
            $0 = manifest(["stations": "s1", "lines": "l2", "network": "n1", "serviceLines": "p1"])
        }
        #expect(try await refresher(transport).refresh() == [.stations])
        #expect(cache().data(of: .stations) == nil)
        #expect(cache().version(of: .lines) == "l2")
    }

    @Test func refreshLeavesAloneWhatItCannotRead() async throws {
        let transport = CatalogueTransport()
        // A newer schema: nothing is downloaded
        transport.manifest.withLock { $0 = manifest(["stations": "s2"], schema: 2) }
        #expect(try await refresher(transport).refresh().isEmpty)
        #expect(transport.asked.withLock { $0 } == ["catalogue"])

        // A part that doesn't read is not taken in; the one beside it is
        transport.manifest.withLock { $0 = manifest(["stations": "s2", "lines": "l2"]) }
        transport.parts.withLock { $0 = ["stations": #"{"stations":[]}"#, "lines": linesPart] }
        #expect(try await refresher(transport).refresh() == [.lines])
        #expect(cache().version(of: .stations) == "s1")

        // A part the server doesn't have fails the refresh, and the cache stays as it was
        transport.manifest.withLock { $0 = manifest(["stations": "s3", "lines": "l3"]) }
        transport.parts.withLock { $0 = ["lines": linesPart] }
        await #expect(throws: APIError.self) { try await refresher(transport).refresh() }
        #expect(cache().version(of: .lines) == "l2")
    }

    @Test func theTracksGoInAsAPairOrNotAtAll() async throws {
        let transport = CatalogueTransport()
        transport.manifest.withLock { $0 = manifest(["network": "n2", "serviceLines": "p2"]) }
        transport.parts.withLock { $0 = ["network": "tracks", "serviceLines": "paths"] }

        #expect(try await refresher(transport, tracksRead: false).refresh().isEmpty)
        #expect(cache().url(of: .network) == nil)

        #expect(try await refresher(transport).refresh() == [.network, .serviceLines])
        #expect(cache().data(of: .network) == Data("tracks".utf8))
        #expect(cache().data(of: .serviceLines) == Data("paths".utf8))

        // Only the paths change: they are checked against the tracks in use
        let pairs = Mutex<[[String]]>([])
        transport.manifest.withLock { $0 = manifest(["network": "n2", "serviceLines": "p3"]) }
        transport.parts.withLock { $0["serviceLines"] = "newer paths" }
        var checking = refresher(transport)
        checking.tracksRead = { network, serviceLines in
            pairs.withLock { $0.append([String(decoding: network, as: UTF8.self), String(decoding: serviceLines, as: UTF8.self)]) }
            return true
        }
        #expect(try await checking.refresh() == [.serviceLines])
        #expect(pairs.withLock { $0 } == [["tracks", "newer paths"]])
    }
}
