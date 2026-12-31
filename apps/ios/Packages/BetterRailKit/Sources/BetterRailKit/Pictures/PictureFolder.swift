import CryptoKit
import Foundation
import Synchronization

public enum PictureError: Error {
    /// A file isn't the one its name says
    case broken(String)
}

/// Pictures the app downloads instead of shipping them, in a folder with the lists they were downloaded by. A picture's name has the
/// start of its hash, so it never changes. The Android app's is in `data/pictures/PictureFolder.kt`.
final class PictureFolder: Sendable {
    /// Which files a list has in use; throws where it isn't one
    typealias Reader = @Sendable (_ list: Data) throws -> [String]

    private let directory: URL
    private let server: URL
    private let client: APIClient
    /// The names the server's list is kept under, each with how to read it
    private let lists: [String: Reader]
    /// Every file in use since the app started: a screen may still draw from the ones replaced since
    private let used = Mutex<Set<String>>([])

    /// The shape of the list this build reads; another one gets a file of its own
    static let list = "v1.json"

    init(directory: URL, server: URL, transport: any HTTPTransport, lists: [String: Reader]) {
        self.directory = directory
        self.server = server
        self.lists = lists
        client = APIClient(transport: transport)
    }

    /// The list the pictures were last downloaded by
    func list(_ name: String) -> Data? { try? Data(contentsOf: directory.appending(path: name)) }

    /// A picture that is here
    func file(_ name: String) -> URL? { isDownloaded(name) ? directory.appending(path: name) : nil }

    /// Downloads the server's list and, of the files in it, the ones that are `wanted` and aren't here yet. The new list
    /// counts once all of them are here; until then the pictures stay as they are, and a download that was cut short goes on
    /// from the file it got to.
    @concurrent func refresh(_ list: String, wanted: Reader) async throws {
        let data = try await download(Self.list)
        let names = try wanted(data)
        try makeDirectory()
        markUsed()
        for name in names where !isDownloaded(name) {
            let content = try await download(name)
            guard name.contains(".\(Self.hash(content)).") else { throw PictureError.broken(name) }
            try content.write(to: directory.appending(path: name), options: .atomic)
        }
        try data.write(to: directory.appending(path: list), options: .atomic)
        markUsed()
        let kept = used.withLock { $0 }
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) where !kept.contains(name) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    /// The start of its SHA-256, as `pictures/r2.py` in the train-models repo has it
    static func hash(_ content: Data) -> String {
        SHA256.hash(data: content).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    private func markUsed() {
        for (name, files) in lists {
            let files = list(name).flatMap { try? files($0) } ?? []
            used.withLock { $0.formUnion(files + [name]) }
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

/// Looks for new pictures one at a time, and not soon after a look that went well. Offline, or with nothing new, they stay as
/// they are.
@MainActor
final class PictureChecks<Key: Hashable> {
    private var checked: [Key: ContinuousClock.Instant] = [:]
    /// The latest look, which the next one waits for: they share the folder
    private var looking: Task<Void, Never>?

    private static var checkEvery: Duration { .seconds(6 * 60 * 60) }

    nonisolated init() {}

    func check(_ key: Key, look: @escaping @MainActor () async throws -> Void) async {
        let check = Task { [looking] in
            await looking?.value
            if let last = checked[key], ContinuousClock.now - last < Self.checkEvery { return }
            guard (try? await look()) != nil else { return }
            checked[key] = .now
        }
        looking = check
        await check.value
    }
}
