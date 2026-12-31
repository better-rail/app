import Foundation
import Synchronization

/// The downloaded pictures of the stations' buildings, by name
public final class StationPictureFolder: Sendable {
    /// The files on the server
    private struct Contents: Decodable {
        var pictures: [String: String]

        static func read(_ data: Data) throws -> [String: String] { try JSONDecoder().decode(Contents.self, from: data).pictures }
    }

    private let folder: PictureFolder

    /// - Parameter server: where the list and the pictures are
    public init(directory: URL, server: URL, transport: any HTTPTransport = URLSessionTransport()) {
        folder = PictureFolder(
            directory: directory, server: server, transport: transport,
            lists: [PictureFolder.list: { try Array(Contents.read($0).values) }])
    }

    public func pictures() -> [String: URL] {
        (folder.list(PictureFolder.list).flatMap { try? Contents.read($0) } ?? [:]).compactMapValues(folder.file)
    }

    /// Downloads the ones of `names` that the server changed or that aren't here yet, all or none
    public func refresh(names: Set<String>) async throws {
        try await folder.refresh(PictureFolder.list) { try Contents.read($0).filter { names.contains($0.key) }.map(\.value) }
    }
}

/// The pictures of the stations' buildings, which the app downloads instead of shipping them. A station without its pictures
/// yet shows as one the app has no model of. The Android app's are in `data/pictures/StationPictures.kt`.
public final class StationPictures: Sendable {
    public static let shared = StationPictures(
        folder: StationPictureFolder(
            directory: .applicationSupportDirectory.appending(path: "Stations", directoryHint: .isDirectory),
            server: URL(string: "https://assets.better-rail.co.il/stations")!))

    private let folder: StationPictureFolder
    private let held = Mutex<[String: URL]?>(nil)
    private let checks = PictureChecks<Bool>()

    public init(folder: StationPictureFolder) {
        self.folder = folder
    }

    /// The downloaded ones, by name
    public var current: [String: URL] {
        held.withLock { held in
            if let held { return held }
            let pictures = folder.pictures()
            held = pictures
            return pictures
        }
    }

    /// Downloads the ones of `names` that are missing or changed, when it's time to look
    @MainActor public func refresh(names: Set<String>) async {
        await checks.check(true) { [self] in
            try await folder.refresh(names: names)
            let pictures = await read()
            held.withLock { $0 = pictures }
        }
    }

    @concurrent private func read() async -> [String: URL] { folder.pictures() }
}
