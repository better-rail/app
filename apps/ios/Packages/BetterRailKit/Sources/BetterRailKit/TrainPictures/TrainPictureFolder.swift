import CryptoKit
import Foundation
import Synchronization

/// A downloaded picture of a train's car. The Android app's is in `data/trainpictures/TrainPictures.kt`.
public struct TrainPicture: Sendable, Hashable {
    public var file: URL
    /// What sticks out of the car's front end, in metres
    public var ahead: Double
    /// In metres
    public var width: Double

    public init(file: URL, ahead: Double, width: Double) {
        self.file = file
        self.ahead = ahead
        self.width = width
    }
}

/// The pictures on the server, by name. A file's name has the start of its hash, so it never changes.
struct TrainPictureList: Decodable {
    /// One for a train that runs left and one for right, as mirroring would flip the lettering
    struct Picture: Decodable {
        var ahead: Double
        var width: Double
        var left: String
        var right: String

        func file(runsLeft: Bool) -> String { runsLeft ? left : right }
    }

    var pictures: [String: Picture]
}

public enum TrainPictureError: Error {
    /// A file isn't the one its name says
    case broken(String)
}

/// The downloaded pictures in a folder, with the list they were downloaded by: one for each way the train runs, as the
/// other way's pictures may be of an older list.
public final class TrainPictureFolder: Sendable {
    private let directory: URL
    private let server: URL
    private let client: APIClient
    /// Every file in use since the app started: a screen may still draw from the ones replaced since
    private let used = Mutex<Set<String>>([])

    /// The shape of the list this build reads; another one gets a file of its own
    private static let list = "v1.json"

    /// - Parameter server: where the list and the pictures are
    public init(directory: URL, server: URL, transport: any HTTPTransport = URLSessionTransport()) {
        self.directory = directory
        self.server = server
        client = APIClient(transport: transport)
    }

    /// The ones that are here, by name
    public func pictures(runsLeft: Bool) -> [String: TrainPicture] {
        (list(runsLeft: runsLeft)?.pictures ?? [:]).compactMapValues { picture in
            let name = picture.file(runsLeft: runsLeft)
            return isDownloaded(name)
                ? TrainPicture(file: directory.appending(path: name), ahead: picture.ahead, width: picture.width) : nil
        }
    }

    /// Downloads the ones of `names` that the server changed or that aren't here yet. The new list counts once all of its
    /// files are here; until then the pictures stay as they are, and a download that was cut short goes on from the file
    /// it got to.
    @concurrent public func refresh(names: Set<String>, runsLeft: Bool) async throws {
        let data = try await download(Self.list)
        let pictures = try JSONDecoder().decode(TrainPictureList.self, from: data).pictures
        try makeDirectory()
        markUsed()
        for picture in pictures.filter({ names.contains($0.key) }).values {
            let name = picture.file(runsLeft: runsLeft)
            if isDownloaded(name) { continue }
            let content = try await download(name)
            guard name.contains(".\(Self.hash(content)).") else { throw TrainPictureError.broken(name) }
            try content.write(to: directory.appending(path: name), options: .atomic)
        }
        try data.write(to: listURL(runsLeft: runsLeft), options: .atomic)
        markUsed()
        let kept = used.withLock { $0 }
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) where !kept.contains(name) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    /// The start of its SHA-256, as `pictures/publish.py` in the train-models repo has it
    static func hash(_ content: Data) -> String {
        SHA256.hash(data: content).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    private func listURL(runsLeft: Bool) -> URL { directory.appending(path: runsLeft ? "left.json" : "right.json") }

    private func list(runsLeft: Bool) -> TrainPictureList? {
        guard let data = try? Data(contentsOf: listURL(runsLeft: runsLeft)) else { return nil }
        return try? JSONDecoder().decode(TrainPictureList.self, from: data)
    }

    private func markUsed() {
        for runsLeft in [true, false] {
            let files = list(runsLeft: runsLeft)?.pictures.values.map { $0.file(runsLeft: runsLeft) } ?? []
            used.withLock { $0.formUnion(files + [listURL(runsLeft: runsLeft).lastPathComponent]) }
        }
    }

    private func isDownloaded(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: name).path)
    }

    /// Out of the backups, as it can all be downloaded again
    private func makeDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var directory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
    }

    private func download(_ name: String) async throws -> Data {
        // Never a list out of the URL cache, which would hide a change
        try await client.send(
            URLRequest(url: server.appending(path: name), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: client.timeout))
    }
}
