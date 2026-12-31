import Foundation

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

/// The downloaded pictures, with the list they were downloaded by: one for each way the train runs, as the other way's
/// pictures may be of an older list.
public final class TrainPictureFolder: Sendable {
    private let folder: PictureFolder

    /// - Parameter server: where the list and the pictures are
    public init(directory: URL, server: URL, transport: any HTTPTransport = URLSessionTransport()) {
        let lists = [true, false].map { runsLeft -> (String, PictureFolder.Reader) in
            (Self.list(runsLeft: runsLeft), { try Self.read($0).values.map { $0.file(runsLeft: runsLeft) } })
        }
        folder = PictureFolder(
            directory: directory, server: server, transport: transport, lists: Dictionary(uniqueKeysWithValues: lists))
    }

    /// The ones that are here, by name
    public func pictures(runsLeft: Bool) -> [String: TrainPicture] {
        (folder.list(Self.list(runsLeft: runsLeft)).flatMap { try? Self.read($0) } ?? [:]).compactMapValues { picture in
            folder.file(picture.file(runsLeft: runsLeft)).map { TrainPicture(file: $0, ahead: picture.ahead, width: picture.width) }
        }
    }

    /// Downloads the ones of `names` that the server changed or that aren't here yet, all or none
    public func refresh(names: Set<String>, runsLeft: Bool) async throws {
        try await folder.refresh(Self.list(runsLeft: runsLeft)) {
            try Self.read($0).filter { names.contains($0.key) }.map { $0.value.file(runsLeft: runsLeft) }
        }
    }

    private static func list(runsLeft: Bool) -> String { runsLeft ? "left.json" : "right.json" }

    private static func read(_ data: Data) throws -> [String: TrainPictureList.Picture] {
        try JSONDecoder().decode(TrainPictureList.self, from: data).pictures
    }
}
