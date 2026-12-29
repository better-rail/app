import Foundation

/// The pictures of the trains, which the app downloads instead of shipping them. A train without its pictures yet shows as
/// one the app has no picture of.
@MainActor
public final class TrainPictures {
    private let folder: TrainPictureFolder
    /// By whether the train runs left, which follows the language
    private var held: [Bool: [String: TrainPicture]] = [:]
    private var checked: [Bool: ContinuousClock.Instant] = [:]
    /// The latest look, which the next one waits for: they share the folder
    private var refreshing: Task<Void, Never>?

    private static let checkEvery = Duration.seconds(6 * 60 * 60)

    public init(folder: TrainPictureFolder) {
        self.folder = folder
    }

    public convenience init() {
        self.init(
            folder: TrainPictureFolder(
                directory: .applicationSupportDirectory.appending(path: "Trains", directoryHint: .isDirectory),
                server: URL(string: "https://assets.better-rail.co.il/trains")!))
    }

    /// The downloaded ones, by name
    public func current(runsLeft: Bool) -> [String: TrainPicture] {
        if let pictures = held[runsLeft] { return pictures }
        let pictures = folder.pictures(runsLeft: runsLeft)
        held[runsLeft] = pictures
        return pictures
    }

    /// Downloads the ones of `names` that are missing or changed, when it's time to look. Offline, or with nothing new, they
    /// stay as they are.
    public func refresh(names: Set<String>, runsLeft: Bool) async {
        let refresh = Task { [refreshing] in
            await refreshing?.value
            await look(names: names, runsLeft: runsLeft)
        }
        refreshing = refresh
        await refresh.value
    }

    private func look(names: Set<String>, runsLeft: Bool) async {
        if held[runsLeft] == nil {
            // Read here, before a trip needs them
            let pictures = await read(runsLeft: runsLeft)
            held[runsLeft] = held[runsLeft] ?? pictures
        }
        if let last = checked[runsLeft], ContinuousClock.now - last < Self.checkEvery { return }
        guard (try? await folder.refresh(names: names, runsLeft: runsLeft)) != nil else { return }
        held[runsLeft] = await read(runsLeft: runsLeft)
        checked[runsLeft] = .now
    }

    @concurrent private func read(runsLeft: Bool) async -> [String: TrainPicture] {
        folder.pictures(runsLeft: runsLeft)
    }
}
