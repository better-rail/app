import Foundation
import Testing

@testable import BetterRailKit

/// What they share with the trains' is in `TrainPicturesTests`. The Android app's are `StationPicturesTest`.
final class StationPicturesTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "stations-\(UUID().uuidString)")
    private let server = PictureTransport()

    deinit { try? FileManager.default.removeItem(at: directory) }

    /// Another one each time, as after the app starts again
    private var folder: StationPictureFolder {
        StationPictureFolder(directory: directory, server: URL(string: "https://pictures.test/stations")!, transport: server)
    }

    private func file(_ name: String, _ version: String) -> String {
        "\(name).\(PictureFolder.hash(Data("\(name) \(version)".utf8))).webp"
    }

    private func publish(_ pictures: [String: String]) {
        let entries = pictures.map { "\"\($0)\":\"\(file($0, $1))\"" }.joined(separator: ",")
        server.files.withLock { files in
            files["v1.json"] = "{\"pictures\":{\(entries)},\"covers\":{\"hall\":{\"corners\":[[32.07,34.79]]}}}"
            for (name, version) in pictures { files[file(name, version)] = "\(name) \(version)" }
        }
    }

    private func pictures() throws -> [String: String] {
        try folder.pictures().mapValues { try String(contentsOf: $0, encoding: .utf8) }
    }

    @Test func downloadsTheOnesThisBuildDrawsAndAgainWhenTheyChange() async throws {
        publish(["hall": "a", "hall-closed": "a", "tower": "a"])
        #expect(try pictures().isEmpty)
        try await folder.refresh(names: ["hall", "hall-closed"])
        #expect(try pictures() == ["hall": "hall a", "hall-closed": "hall-closed a"])
        _ = server.downloads()

        publish(["hall": "b", "hall-closed": "a", "tower": "a"])
        try await folder.refresh(names: ["hall", "hall-closed"])
        #expect(try pictures() == ["hall": "hall b", "hall-closed": "hall-closed a"])
        #expect(server.downloads() == [file("hall", "b")])
    }

    @Test func keepsTheOnesItHasUntilAllTheNewOnesAreHere() async throws {
        publish(["hall": "a", "hall-closed": "a"])
        try await folder.refresh(names: ["hall", "hall-closed"])
        publish(["hall": "b", "hall-closed": "b"])
        server.files.withLock { $0[file("hall-closed", "b")] = nil }
        await #expect(throws: APIError.self) { try await self.folder.refresh(names: ["hall", "hall-closed"]) }
        #expect(try pictures() == ["hall": "hall a", "hall-closed": "hall-closed a"])
    }

    @MainActor @Test func areThereOnceDownloaded() async {
        publish(["hall": "a"])
        let pictures = StationPictures(folder: folder)
        #expect(pictures.current.isEmpty)
        await pictures.refresh(names: ["hall"])
        #expect(Array(pictures.current.keys) == ["hall"])
        #expect(Array(StationPictures(folder: folder).current.keys) == ["hall"])
    }
}
