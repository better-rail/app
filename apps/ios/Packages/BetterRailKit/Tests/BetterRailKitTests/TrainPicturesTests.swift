import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// A server with the pictures' list and files, and the names it was asked for
final class PictureTransport: HTTPTransport {
    let files = Mutex<[String: String]>([:])
    let asked = Mutex<[String]>([])

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let name = url.lastPathComponent
        asked.withLock { $0.append(name) }
        let body = files.withLock { $0[name] }
        let response = try #require(
            HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil))
        return (Data((body ?? "").utf8), response)
    }

    /// The pictures asked for since the last time
    func downloads() -> Set<String> {
        asked.withLock {
            defer { $0 = [] }
            return Set($0.filter { $0 != "v1.json" })
        }
    }
}

/// What they share with the stations' too. The Android app's are `TrainPicturesTest`
final class TrainPicturesTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "trains-\(UUID().uuidString)")
    private let server = PictureTransport()

    deinit { try? FileManager.default.removeItem(at: directory) }

    /// Another one each time, as after the app starts again
    private var folder: TrainPictureFolder {
        TrainPictureFolder(directory: directory, server: URL(string: "https://pictures.test/trains")!, transport: server)
    }

    private func file(_ name: String, _ way: String, _ version: String) -> String {
        "\(name)-\(way).\(PictureFolder.hash(Data("\(name) \(way) \(version)".utf8))).webp"
    }

    /// Puts the cars on the server, each with a picture that is its name, way and version
    private func publish(_ cars: [String: String]) {
        let entries = cars.map { name, version in
            """
            "\(name)":{"ahead":0.5,"width":27.1,"left":"\(file(name, "left", version))","right":"\(file(name, "right", version))"}
            """
        }
        server.files.withLock { files in
            files["v1.json"] = #"{"pictures":{\#(entries.joined(separator: ","))}}"#
            for (name, version) in cars {
                for way in ["left", "right"] { files[file(name, way, version)] = "\(name) \(way) \(version)" }
            }
        }
    }

    private func pictures(runsLeft: Bool = true) throws -> [String: String] {
        try folder.pictures(runsLeft: runsLeft).mapValues { try String(contentsOf: $0.file, encoding: .utf8) }
    }

    @Test func downloadsTheCarsThisBuildDrawsForTheWayTheTrainRuns() async throws {
        publish(["cab": "a", "coach": "a", "tram": "a"])
        #expect(try pictures().isEmpty)

        try await folder.refresh(names: ["cab", "coach"], runsLeft: true)
        #expect(try pictures() == ["cab": "cab left a", "coach": "coach left a"])
        #expect(
            folder.pictures(runsLeft: true)["cab"]
                == TrainPicture(file: directory.appending(path: file("cab", "left", "a")), ahead: 0.5, width: 27.1))
        #expect(try pictures(runsLeft: false).isEmpty)
        #expect(server.downloads() == [file("cab", "left", "a"), file("coach", "left", "a")])

        try await folder.refresh(names: ["cab", "coach"], runsLeft: false)
        #expect(try pictures(runsLeft: false) == ["cab": "cab right a", "coach": "coach right a"])
        #expect(try pictures().count == 2)
        #expect(server.downloads() == [file("cab", "right", "a"), file("coach", "right", "a")])
    }

    @Test func downloadsOnlyWhatChangedAndKeepsTheReplacedFileForAScreenThatHasItOpen() async throws {
        publish(["cab": "a", "coach": "a"])
        let open = folder
        try await open.refresh(names: ["cab", "coach"], runsLeft: true)
        let old = try #require(open.pictures(runsLeft: true)["cab"]).file
        _ = server.downloads()

        for version in ["b", "c"] {
            publish(["cab": version, "coach": "a"])
            try await open.refresh(names: ["cab", "coach"], runsLeft: true)
            #expect(server.downloads() == [file("cab", "left", version)])
            #expect(try pictures()["cab"] == "cab left \(version)")
            #expect(try String(contentsOf: old, encoding: .utf8) == "cab left a")
        }

        try await folder.refresh(names: ["cab", "coach"], runsLeft: true)
        #expect(server.downloads().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(try pictures().count == 2)
    }

    @Test func keepsThePicturesItHasUntilAllTheNewOnesAreHereAndGoesOnFromThere() async throws {
        publish(["cab": "a", "coach": "a"])
        try await folder.refresh(names: ["cab", "coach"], runsLeft: true)
        publish(["cab": "b", "coach": "b"])
        server.files.withLock { $0[file("coach", "left", "b")] = nil }

        await #expect(throws: APIError.self) { try await self.folder.refresh(names: ["cab", "coach"], runsLeft: true) }
        #expect(try pictures() == ["cab": "cab left a", "coach": "coach left a"])

        publish(["cab": "b", "coach": "b"])
        try await folder.refresh(names: ["cab", "coach"], runsLeft: true)
        #expect(try pictures() == ["cab": "cab left b", "coach": "coach left b"])
    }

    @Test func aPictureThatCameBrokenIsAskedForAgain() async throws {
        publish(["cab": "a"])
        server.files.withLock { $0[file("cab", "left", "a")] = "<html>" }
        await #expect(throws: PictureError.self) { try await self.folder.refresh(names: ["cab"], runsLeft: true) }
        #expect(try pictures().isEmpty)

        publish(["cab": "a"])
        try await folder.refresh(names: ["cab"], runsLeft: true)
        #expect(try pictures() == ["cab": "cab left a"])
    }

    @Test func theHashIsTheOneThePicturesArePublishedWith() {
        #expect(PictureFolder.hash(Data("abc".utf8)) == "ba7816bf8f01")
    }

    @Test func aNewerListLeavesThePicturesOfTheOtherWayAsTheyAre() async throws {
        publish(["cab": "a"])
        try await folder.refresh(names: ["cab"], runsLeft: true)
        try await folder.refresh(names: ["cab"], runsLeft: false)
        publish(["cab": "b"])
        try await folder.refresh(names: ["cab"], runsLeft: true)
        #expect(try pictures() == ["cab": "cab left b"])
        #expect(try pictures(runsLeft: false) == ["cab": "cab right a"])
    }

    @Test func anAnswerThatIsntTheListChangesNothing() async throws {
        publish(["cab": "a"])
        try await folder.refresh(names: ["cab"], runsLeft: true)
        server.files.withLock { $0["v1.json"] = "<html>" }
        await #expect(throws: DecodingError.self) { try await self.folder.refresh(names: ["cab"], runsLeft: true) }
        #expect(try pictures() == ["cab": "cab left a"])
    }

    @MainActor @Test func looksAgainAfterAFailureAndNotSoonAfterASuccess() async throws {
        publish(["cab": "a"])
        let list = server.files.withLock { $0.removeValue(forKey: "v1.json") }
        let pictures = TrainPictures(folder: folder)
        await pictures.refresh(names: ["cab"], runsLeft: true)
        #expect(pictures.current(runsLeft: true).isEmpty)

        server.files.withLock { $0["v1.json"] = list }
        await pictures.refresh(names: ["cab"], runsLeft: true)
        #expect(pictures.current(runsLeft: true).count == 1)
        server.asked.withLock { $0 = [] }
        await pictures.refresh(names: ["cab"], runsLeft: true)
        #expect(server.asked.withLock { $0.isEmpty })
        await pictures.refresh(names: ["cab"], runsLeft: false)
        #expect(pictures.current(runsLeft: false).count == 1)
    }
}
