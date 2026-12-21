import Foundation
import Synchronization

/// The tracks and the service lines' paths over them, as the app draws them: the pair it shipped with, or a newer
/// pair it downloaded (the catalogue's `network` and `serviceLines` parts). `RailwayNetwork.current` and
/// `ServiceLines.current` read the pair in use.
public enum TracksCatalogue {
    struct Pair: Sendable {
        let network: RailwayNetwork?
        let serviceLines: ServiceLines?
    }

    private struct State {
        var network: URL?
        var serviceLines: URL?
        var pair: Pair?
    }

    private static let state = Mutex(State())

    /// Names the downloaded parts to read in place of the bundled ones; nil keeps the bundle's. They are decoded at
    /// the next look at the tracks, and a pair that doesn't read or doesn't go together gives way to the bundled one.
    public static func use(network: URL?, serviceLines: URL?) {
        state.withLock { state in
            guard state.network != network || state.serviceLines != serviceLines else { return }
            state.network = network
            state.serviceLines = serviceLines
            state.pair = nil
        }
    }

    static var current: Pair {
        state.withLock { state in
            if let pair = state.pair { return pair }
            let pair = load(network: state.network, serviceLines: state.serviceLines)
            state.pair = pair
            return pair
        }
    }

    /// The bundle's copy of a part: "railway-network" or "service-lines"
    public static func shipped(_ resource: String) -> Data? {
        Bundle.module.url(forResource: resource, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    /// Whether the two read and the paths were laid over these tracks
    public static func reads(network: Data, serviceLines: Data) -> Bool {
        guard let tracks = try? RailwayNetwork(data: network) else { return false }
        return (try? ServiceLines(data: serviceLines, network: tracks)) != nil
    }

    private static func load(network: URL?, serviceLines: URL?) -> Pair {
        if network != nil || serviceLines != nil,
            let networkData = network.flatMap({ try? Data(contentsOf: $0) }) ?? shipped("railway-network"),
            let linesData = serviceLines.flatMap({ try? Data(contentsOf: $0) }) ?? shipped("service-lines"),
            let tracks = try? RailwayNetwork(data: networkData),
            let lines = try? ServiceLines(data: linesData, network: tracks)
        {
            return Pair(network: tracks, serviceLines: lines)
        }
        return Pair(network: RailwayNetwork.bundled, serviceLines: ServiceLines.bundled)
    }
}

extension RailwayNetwork {
    /// The tracks in use: the bundled network, or a newer one the app downloaded
    public static var current: RailwayNetwork? { TracksCatalogue.current.network }
}

extension ServiceLines {
    /// The service lines in use, over `RailwayNetwork.current`
    public static var current: ServiceLines? { TracksCatalogue.current.serviceLines }
}
