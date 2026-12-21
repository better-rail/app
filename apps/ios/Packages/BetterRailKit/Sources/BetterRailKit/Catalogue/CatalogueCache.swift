import Foundation

/// A part of the railway catalogue (`packages/catalogue`): the app ships each one and downloads a newer one when the
/// server has it, so a change to the railway's stations, lines or tracks needs no release of the app.
public enum CataloguePart: String, Sendable, Hashable, CaseIterable {
    case stations
    /// The line catalogue, its service patterns and the retired lines
    case lines
    /// The tracks
    case network
    /// The lines' paths over the tracks: read together with `network`, which it is built for
    case serviceLines
}

/// The parts' versions: the server's (`GET /catalogue`), or the ones this build ships (`catalogue-manifest.json`)
public struct CatalogueManifest: Sendable, Hashable, Codable {
    /// The shape of the parts this build reads. A server that moved on answers with a higher number, and its parts
    /// are left alone.
    public static let supportedSchema = 1

    public struct Part: Sendable, Hashable, Codable {
        public var version: String

        public init(version: String) {
            self.version = version
        }
    }

    public var schemaVersion: Int
    /// By the part's name. A part this build doesn't know is kept and ignored.
    public var parts: [String: Part]

    public init(schemaVersion: Int = CatalogueManifest.supportedSchema, parts: [String: Part]) {
        self.schemaVersion = schemaVersion
        self.parts = parts
    }

    public func version(of part: CataloguePart) -> String? { parts[part.rawValue]?.version }

    /// The manifest of the parts in the kit's bundle
    public static let bundled: CatalogueManifest? = {
        guard let url = Bundle.module.url(forResource: "catalogue-manifest", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(CatalogueManifest.self, from: data)
    }()
}

/// The downloaded parts, in a folder of the App Group so the widgets and the intents read the same catalogue. A part is
/// one file, and `index.json` names the ones that count: it is written last, so a download that was cut short leaves
/// the catalogue as it was.
public struct CatalogueCache: Sendable {
    /// A part held here: its version, and the version the app shipped when it was downloaded. Once the app is updated
    /// the part it ships is no older than this one, so the held part stops counting until the server is asked again.
    struct Entry: Sendable, Hashable, Codable {
        var version: String
        var shipped: String?
    }

    public let directory: URL
    /// What this build ships; nil in a build without the manifest, which then never prefers a download
    public let shipped: CatalogueManifest?

    public init(directory: URL, shipped: CatalogueManifest? = .bundled) {
        self.directory = directory
        self.shipped = shipped
    }

    /// Nil without the App Group entitlement
    public static func appGroup() -> CatalogueCache? {
        AppGroup.containerURL.map { CatalogueCache(directory: $0.appending(path: "Catalogue", directoryHint: .isDirectory)) }
    }

    private var indexURL: URL { directory.appending(path: "index.json") }

    private func fileURL(_ part: CataloguePart, version: String) -> URL {
        directory.appending(path: "\(part.rawValue)-\(version).json")
    }

    func index() -> [String: Entry] {
        guard let data = try? Data(contentsOf: indexURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }

    /// The downloaded part's version, when it counts: downloaded over the part this build ships, and still on disk
    public func heldVersion(of part: CataloguePart) -> String? {
        guard let shipped, let entry = index()[part.rawValue], entry.shipped == shipped.version(of: part),
            FileManager.default.fileExists(atPath: fileURL(part, version: entry.version).path)
        else { return nil }
        return entry.version
    }

    /// Where the downloaded part is, when it counts
    public func url(of part: CataloguePart) -> URL? {
        heldVersion(of: part).map { fileURL(part, version: $0) }
    }

    public func data(of part: CataloguePart) -> Data? {
        url(of: part).flatMap { try? Data(contentsOf: $0) }
    }

    /// The version in use: the downloaded part's, else the shipped one's
    public func version(of part: CataloguePart) -> String? {
        heldVersion(of: part) ?? shipped?.version(of: part)
    }

    /// Takes the downloaded parts in and lets go of `dropped` ones (the shipped part is current again), all at once.
    public func commit(_ downloads: [CataloguePart: (version: String, data: Data)], dropping dropped: Set<CataloguePart> = [])
        throws
    {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        var index = index()
        for (part, download) in downloads {
            try download.data.write(to: fileURL(part, version: download.version), options: .atomic)
            index[part.rawValue] = Entry(version: download.version, shipped: shipped?.version(of: part))
        }
        for part in dropped { index[part.rawValue] = nil }
        try JSONEncoder().encode(index).write(to: indexURL, options: .atomic)

        // The files the index no longer names
        let kept = Set(
            CataloguePart.allCases.compactMap { part in
                index[part.rawValue].map { fileURL(part, version: $0.version).lastPathComponent }
            } + [indexURL.lastPathComponent])
        for name in (try? files.contentsOfDirectory(atPath: directory.path)) ?? [] where !kept.contains(name) {
            try? files.removeItem(at: directory.appending(path: name))
        }
    }
}
