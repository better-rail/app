import Foundation
import Synchronization

/// A point on the track, in degrees
public struct TrackCoordinate: Sendable, Hashable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Israel's active heavy-rail tracks from OpenStreetMap (`packages/railways`), with each station projected onto a track.
/// Shortest paths along it draw a train's line between its stops. A station it doesn't cover has no path: callers
/// decide how to bridge it rather than getting a straight line across land.
public final class RailwayNetwork: Sendable {
    private struct Connection {
        let node: Int
        let edge: Int
        let length: Double
    }

    private struct Edge {
        let from: Int
        let to: Int
        let coordinates: [TrackCoordinate]
    }

    /// The OSM extract's replication time, which the service lines built over these edges carry too
    let timestamp: String?
    private let stations: [Int: Int]
    private let vertices: [TrackCoordinate]
    private let edges: [Edge]
    private let connections: [[Connection]]
    private let paths = Mutex<[Pair: [TrackCoordinate]?]>([:])

    private struct Pair: Hashable {
        let from: Int
        let to: Int
    }

    /// The kit's generated `railway-network.json`, decoded on first use; nil if the resource is missing or unreadable
    public static let bundled: RailwayNetwork? = {
        guard let url = Bundle.module.url(forResource: "railway-network", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? RailwayNetwork(data: data)
    }()

    public init(data: Data) throws {
        struct File: Decodable {
            struct Edge: Decodable {
                var from: Int
                var to: Int
                var length: Double
                var coordinates: [[Double]]
            }
            var timestamp: String?
            var stations: [String: Int]
            var vertices: [[Double]]
            var edges: [Edge]
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        let point = { (pair: [Double]) in TrackCoordinate(latitude: pair[0], longitude: pair[1]) }
        timestamp = file.timestamp
        stations = Dictionary(uniqueKeysWithValues: file.stations.compactMap { key, value in Int(key).map { ($0, value) } })
        vertices = file.vertices.map(point)
        edges = file.edges.map { Edge(from: $0.from, to: $0.to, coordinates: $0.coordinates.map(point)) }
        var connections = [[Connection]](repeating: [], count: vertices.count)
        for (index, edge) in file.edges.enumerated() {
            connections[edge.from].append(Connection(node: edge.to, edge: index, length: edge.length))
            connections[edge.to].append(Connection(node: edge.from, edge: index, length: edge.length))
        }
        self.connections = connections
    }

    var edgeCount: Int { edges.count }

    /// Every point along one edge, in its stored direction
    func coordinates(ofEdge index: Int) -> [TrackCoordinate] { edges[index].coordinates }

    /// Where the station sits on the track, or nil if the network doesn't cover it
    public func trackCoordinate(ofStation id: Int) -> TrackCoordinate? {
        stations[id].map { vertices[$0] }
    }

    /// The track between two stations, from the first to the second, or nil if either isn't on the network. Cached.
    public func path(from: Int, to: Int) -> [TrackCoordinate]? {
        let key = Pair(from: from, to: to)
        if let cached = paths.withLock({ $0[key] }) { return cached }
        let result = shortestPath(from: from, to: to)
        paths.withLock {
            $0[key] = result
            $0[Pair(from: to, to: from)] = result.map { $0.reversed() }
        }
        return result
    }

    /// One line through consecutive stops: the track between each pair, or a straight segment between that pair's track
    /// positions (else its given coordinates) where the network can't route it.
    public func line(through stops: [(id: Int, coordinate: TrackCoordinate)]) -> [TrackCoordinate] {
        var line: [TrackCoordinate] = []
        for (index, stop) in stops.enumerated() {
            let position = trackCoordinate(ofStation: stop.id) ?? stop.coordinate
            guard index > 0 else {
                line.append(position)
                continue
            }
            let previous = stops[index - 1]
            let segment = path(from: previous.id, to: stop.id) ?? [line[line.count - 1], position]
            // Each segment starts where the last one ended
            line.append(contentsOf: segment.first == line.last ? segment.dropFirst() : segment[...])
        }
        return line
    }

    private func shortestPath(from fromStation: Int, to toStation: Int) -> [TrackCoordinate]? {
        guard let from = stations[fromStation], let to = stations[toStation] else { return nil }
        if from == to { return [vertices[from]] }

        var distances = [Double](repeating: .infinity, count: vertices.count)
        var via = [Int](repeating: -1, count: vertices.count)
        var previous = [Int](repeating: -1, count: vertices.count)
        var frontier = Frontier()
        distances[from] = 0
        frontier.push(node: from, distance: 0)
        while let (node, distance) = frontier.pop() {
            if distance != distances[node] { continue }
            if node == to { break }
            for connection in connections[node] {
                let next = distance + connection.length
                guard next < distances[connection.node] else { continue }
                distances[connection.node] = next
                previous[connection.node] = node
                via[connection.node] = connection.edge
                frontier.push(node: connection.node, distance: next)
            }
        }
        guard distances[to].isFinite else { return nil }

        var steps: [(edge: Int, reversed: Bool)] = []
        var node = to
        while node != from {
            let edge = via[node]
            steps.append((edge, edges[edge].from == node))
            node = previous[node]
        }
        var result: [TrackCoordinate] = []
        for step in steps.reversed() {
            let shape = edges[step.edge].coordinates
            let ordered = step.reversed ? Array(shape.reversed()) : shape
            result.append(contentsOf: result.isEmpty ? ordered[...] : ordered.dropFirst())
        }
        return result
    }
}

/// A binary min-heap of nodes by distance
private struct Frontier {
    private var items: [(node: Int, distance: Double)] = []

    mutating func push(node: Int, distance: Double) {
        items.append((node, distance))
        var index = items.count - 1
        while index > 0 {
            let parent = (index - 1) / 2
            guard items[parent].distance > items[index].distance else { break }
            items.swapAt(parent, index)
            index = parent
        }
    }

    mutating func pop() -> (node: Int, distance: Double)? {
        guard let first = items.first else { return nil }
        let last = items.removeLast()
        guard !items.isEmpty else { return first }
        items[0] = last
        var index = 0
        while true {
            let left = index * 2 + 1
            guard left < items.count else { break }
            var child = left
            if left + 1 < items.count, items[left + 1].distance < items[left].distance { child = left + 1 }
            guard items[child].distance < items[index].distance else { break }
            items.swapAt(child, index)
            index = child
        }
        return first
    }
}
