import Foundation

/// The railway's service lines over the track network (`packages/railways/lines.json`): each line's way along the
/// tracks, and the lane it takes where lines share one. A map draws them side by side as one ribbon, which takes a
/// zoom: lanes are a fixed width on screen, so how far apart they are on the ground depends on the scale. The tracks
/// are rounded off for the zoom too, the way a transit map draws them: curves, not every set of points.
public struct ServiceLines: Sendable {
    public struct Line: Sendable, Identifiable {
        public let id: String
        /// As the line catalogue gives it: "#RRGGBB"
        public let color: String
        /// The stations the line calls at that are on the network, in order
        public let stations: [Int]
        fileprivate var steps: [Step]
        /// The track it runs, end to end
        fileprivate let track: Track
    }

    /// One edge of the network as the line runs it
    fileprivate struct Step: Sendable {
        let edge: Int
        /// Against the edge's stored direction
        let reversed: Bool
        /// The line's place across the track, in half lanes to the left of its travel direction
        var halfLanes: Double
        /// Where the edge starts and ends along the line's track, in meters
        var start = 0.0
        var end = 0.0
    }

    /// A line on an edge: which line, and which of its steps
    private struct User: Sendable {
        let line: Int
        let step: Int
    }

    /// A line as drawn at one zoom
    public struct Path: Sendable, Identifiable {
        public let id: String
        public let color: String
        public let coordinates: [TrackCoordinate]
        private let points: [Point]
        /// Where each of the line's stations is along the path: a segment's index plus how far along it
        fileprivate let stops: [Int: Double]

        fileprivate init(line: Line, points: [Point], stations: [(id: Int, point: Point)]) {
            id = line.id
            color = line.color
            self.points = points
            coordinates = points.map(\.coordinate)
            stops = Dictionary(
                stations.map { ($0.id, ServiceLines.nearest(on: points, to: $0.point).position) },
                uniquingKeysWith: { first, _ in first })
        }

        /// The station's spot on this line's own lane; nil for a station the line doesn't call at
        public func coordinate(ofStation id: Int) -> TrackCoordinate? {
            stops[id].map { point(at: $0).coordinate }
        }

        /// The line between two of its stations, in the path's direction whichever is given first
        public func coordinates(from: Int, to: Int) -> [TrackCoordinate]? {
            guard let first = stops[from], let second = stops[to], first != second else { return nil }
            return slice(min(first, second), max(first, second))
        }

        /// The line without the stretches between these pairs of its stations: what is left of it, piece by piece.
        /// A pair the line doesn't have both stations of takes nothing out.
        public func coordinates(outside stretches: [(from: Int, to: Int)]) -> [[TrackCoordinate]] {
            guard points.count > 1 else { return [] }
            let gaps = stretches.compactMap { stretch -> ClosedRange<Double>? in
                guard let first = stops[stretch.from], let second = stops[stretch.to], first != second else { return nil }
                return min(first, second)...max(first, second)
            }.sorted { $0.lowerBound < $1.lowerBound }
            var pieces: [[TrackCoordinate]] = []
            var start = 0.0
            for gap in gaps {
                if gap.lowerBound > start { pieces.append(slice(start, gap.lowerBound)) }
                start = max(start, gap.upperBound)
            }
            let end = Double(points.count - 1)
            if start < end { pieces.append(slice(start, end)) }
            return pieces
        }

        /// The path between two positions along it, the first before the second
        private func slice(_ low: Double, _ high: Double) -> [TrackCoordinate] {
            var stretch = [point(at: low)]
            let (after, upTo) = (Int(low.rounded(.down)) + 1, min(Int(high.rounded(.down)), points.count - 1))
            if after <= upTo { stretch += points[after...upTo] }
            let end = point(at: high)
            if stretch.last != end { stretch.append(end) }
            return stretch.map(\.coordinate)
        }

        /// How far a place is from the line, in meters
        public func distance(to coordinate: TrackCoordinate) -> Double {
            ServiceLines.nearest(on: points, to: Point(coordinate)).distance
        }

        private func point(at position: Double) -> Point {
            let index = min(Int(position.rounded(.down)), points.count - 2)
            let fraction = position - Double(index)
            let (from, to) = (points[index], points[index + 1])
            return Point(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction)
        }

        /// The station's spot on the line's lane and which way the line runs there, taken over `reach` meters either
        /// side so a kink at the platform doesn't turn it
        fileprivate func lane(ofStation id: Int, reach: Double) -> (point: Point, heading: Point)? {
            guard let position = stops[id], points.count > 1 else { return nil }
            let (before, after) = (walk(from: position, by: -reach), walk(from: position, by: reach))
            let length = hypot(after.x - before.x, after.y - before.y)
            guard length > 0 else { return nil }
            return (point(at: position), Point(x: (after.x - before.x) / length, y: (after.y - before.y) / length))
        }

        /// The point `meters` along the path from a position, back when negative; the path's end if it runs out
        private func walk(from position: Double, by meters: Double) -> Point {
            var (here, left) = (point(at: position), abs(meters))
            var index = min(Int(position.rounded(.down)), points.count - 2) + (meters > 0 ? 1 : 0)
            while points.indices.contains(index) {
                let next = points[index]
                let length = hypot(next.x - here.x, next.y - here.y)
                if length >= left, length > 0 {
                    return Point(x: here.x + (next.x - here.x) * left / length, y: here.y + (next.y - here.y) * left / length)
                }
                (here, left) = (next, left - length)
                index += meters > 0 ? 1 : -1
            }
            return here
        }
    }

    /// A station as a map marks it: a bar across the lanes of the lines that call there, square to the track
    public struct StationMark: Sendable, Identifiable {
        public struct Lane: Sendable {
            public let line: String
            /// How far the lane is from the mark's middle, in meters to the left of the track's direction
            public let offset: Double
        }

        public let id: Int
        /// The calling lines' lanes, from one side of the track to the other
        public let lanes: [Lane]
        private let middle: Point
        /// Across the track
        private let normal: Point

        init(id: Int, lanes: [Lane], middle: Point, normal: Point) {
            self.id = id
            self.lanes = lanes.sorted { $0.offset < $1.offset }
            self.middle = middle
            self.normal = normal
        }

        /// The middle of the calling lines' lanes
        public var coordinate: TrackCoordinate { middle.coordinate }

        /// The place `offset` meters across the track from the middle
        public func coordinate(across offset: Double) -> TrackCoordinate {
            Point(x: middle.x + normal.x * offset, y: middle.y + normal.y * offset).coordinate
        }

        /// The bars to draw when only `lines` count (nil for every calling line): one for each run of neighbouring
        /// lanes, from its first to its last. Lanes more than `gap` meters apart have a line between them that
        /// doesn't call here, which is left uncovered.
        public func runs(of lines: Set<String>? = nil, gap: Double) -> [ClosedRange<Double>] {
            var runs: [ClosedRange<Double>] = []
            for lane in lanes where lines?.contains(lane.line) ?? true {
                if let last = runs.last, lane.offset - last.upperBound <= gap {
                    runs[runs.count - 1] = last.lowerBound...max(last.upperBound, lane.offset)
                } else {
                    runs.append(lane.offset...lane.offset)
                }
            }
            return runs
        }
    }

    /// Where the lines as drawn have each station: its mark across their lanes. `reach` is how far along the track,
    /// in meters, its direction is read over.
    public func marks(on paths: [Path], reach: Double) -> [StationMark] {
        stations.compactMap { station in
            let lanes = paths.compactMap { path in path.lane(ofStation: station.id, reach: reach).map { (path.id, $0) } }
            guard let first = lanes.first?.1 else { return nil }
            // Lines run the track either way: turned to agree with the first before their directions are averaged
            var heading = Point(x: 0, y: 0)
            for (_, lane) in lanes {
                let sign = lane.heading.x * first.heading.x + lane.heading.y * first.heading.y < 0 ? -1.0 : 1.0
                heading = Point(x: heading.x + sign * lane.heading.x, y: heading.y + sign * lane.heading.y)
            }
            let length = hypot(heading.x, heading.y)
            guard length > 0 else { return nil }
            let normal = Point(x: -heading.y / length, y: heading.x / length)
            let mean = Point(
                x: lanes.map(\.1.point.x).reduce(0, +) / Double(lanes.count),
                y: lanes.map(\.1.point.y).reduce(0, +) / Double(lanes.count))
            let offsets = lanes.map { ($0.1.point.x - mean.x) * normal.x + ($0.1.point.y - mean.y) * normal.y }
            let centre = ((offsets.min() ?? 0) + (offsets.max() ?? 0)) / 2
            return StationMark(
                id: station.id,
                lanes: zip(lanes, offsets).map { StationMark.Lane(line: $0.0, offset: $1 - centre) },
                middle: Point(x: mean.x + normal.x * centre, y: mean.y + normal.y * centre), normal: normal)
        }
    }

    public enum Failure: Error {
        /// The lines were built over another network than the one given: their edge numbers mean nothing on it
        case networkMismatch
        case malformed
    }

    public let lines: [Line]
    private let network: RailwayNetwork
    /// The lines on each edge
    private let users: [Int: [User]]

    /// The kit's generated `service-lines.json` over the bundled network; nil if either is missing or they don't match
    public static let bundled: ServiceLines? = {
        guard let network = RailwayNetwork.bundled,
            let url = Bundle.module.url(forResource: "service-lines", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? ServiceLines(data: data, network: network)
    }()

    public init(data: Data, network: RailwayNetwork) throws {
        struct File: Decodable {
            struct Line: Decodable {
                var id: String
                var color: String
                var stations: [String]
                var path: [Int]
            }
            var network: String
            var lines: [Line]
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.network == network.timestamp else { throw Failure.networkMismatch }
        self.network = network
        lines = try file.lines.map { line in
            guard line.path.count.isMultiple(of: 3) else { throw Failure.malformed }
            let steps = try stride(from: 0, to: line.path.count, by: 3).map { index in
                let edge = line.path[index]
                guard (0..<network.edgeCount).contains(edge) else { throw Failure.malformed }
                return Step(edge: edge, reversed: line.path[index + 1] != 0, halfLanes: Double(line.path[index + 2]))
            }
            // The edges end to end, each joint once
            var points: [Point] = []
            var ends: [Int] = []
            for step in steps {
                let shape = network.coordinates(ofEdge: step.edge).map(Point.init)
                for point in step.reversed ? shape.reversed() : shape where points.last != point { points.append(point) }
                ends.append(max(0, points.count - 1))
            }
            let track = Track(points)
            var start = 0.0
            let measured = zip(steps, ends).map { step, end in
                var step = step
                (step.start, step.end) = (start, track.along.isEmpty ? 0 : track.along[end])
                start = step.end
                return step
            }
            return Line(
                id: line.id, color: line.color, stations: line.stations.compactMap(Int.init), steps: measured, track: track)
        }
        users = Self.users(of: lines)
    }

    private init(lines: [Line], network: RailwayNetwork) {
        self.lines = lines
        self.network = network
        users = Self.users(of: lines)
    }

    private static func users(of lines: [Line]) -> [Int: [User]] {
        var users: [Int: [User]] = [:]
        for (index, line) in lines.enumerated() {
            for (step, taken) in line.steps.enumerated() { users[taken.edge, default: []].append(User(line: index, step: step)) }
        }
        return users
    }

    /// These lines without the others: they keep their order across a track they share and close up over the lanes
    /// left empty, centered on it again
    public func only(_ ids: Set<String>) -> ServiceLines {
        var kept = lines.filter { ids.contains($0.id) }
        for users in Self.users(of: kept).values {
            // Lines run the edge either way: their lanes are compared from one side of it
            func place(_ user: User) -> Double {
                let step = kept[user.line].steps[user.step]
                return step.reversed ? -step.halfLanes : step.halfLanes
            }
            let places = Set(users.map(place)).sorted()
            let moved = users.map { user -> Double in
                let place = Double(2 * (places.firstIndex(of: place(user)) ?? 0) - (places.count - 1))
                return kept[user.line].steps[user.step].reversed ? -place : place
            }
            for (user, halfLanes) in zip(users, moved) { kept[user.line].steps[user.step].halfLanes = halfLanes }
        }
        return ServiceLines(lines: kept, network: network)
    }

    /// Every station a line calls at, once, where it sits on the track
    public var stations: [(id: Int, coordinate: TrackCoordinate)] {
        var seen = Set<Int>()
        return lines.flatMap(\.stations).compactMap { id in
            guard seen.insert(id).inserted, let coordinate = network.trackCoordinate(ofStation: id) else { return nil }
            return (id, coordinate)
        }
    }

    /// The lines for a map showing `metersPerPoint`, each `laneWidth` points from the next where they share a track.
    /// The bundle is centered on the track. A line leaving the others keeps its place beside them until its own track
    /// has carried it clear, so it peels off the ribbon's edge rather than cutting into it; one joining does the same
    /// the other way around.
    public func paths(metersPerPoint: Double, laneWidth: Double) -> [Path] {
        let halfLane = laneWidth / 2 * metersPerPoint
        let reach = max(Self.roundingPoints * metersPerPoint, Self.leastRounding)
        let spacing = max(Self.spacingPoints * metersPerPoint, Self.leastSpacing)
        let hold = Self.holdPoints * metersPerPoint
        let centres = lines.map { Centre($0.track, reach: reach, spacing: spacing) }
        return lines.indices.compactMap { index in
            let (line, centre) = (lines[index], centres[index])
            guard centre.points.count > 1 else { return nil }
            var lanes = [Double](repeating: 0, count: centre.points.count)
            var step = 0
            for sample in lanes.indices {
                while step + 1 < line.steps.count, line.steps[step].end <= centre.position(of: sample) { step += 1 }
                lanes[sample] = line.steps[step].halfLanes
            }
            for step in 0..<max(0, line.steps.count - 1) {
                let change = line.steps[step].halfLanes - line.steps[step + 1].halfLanes
                guard change != 0 else { continue }
                let joint = line.steps[step].end
                // Lines that part here come first: joining and parting at one joint is rare, and one side is enough
                var parted = false
                for ahead in [true, false] {
                    let (others, theirChange) = partings(from: index, after: step, ahead: ahead, centres: centres, within: hold)
                    guard !others.isEmpty else { continue }
                    parted = true
                    // How far the line is from the lane it has on its own, on the side it had beside the others
                    let shift = ahead ? change : -change
                    let (side, clear) = (shift < 0 ? -1.0 : 1.0, abs(shift))
                    let slack = Self.sameCorridorMeters / halfLane
                    var sample = ahead ? centre.sample(after: joint) : centre.sample(before: joint)
                    while lanes.indices.contains(sample) {
                        let away = abs(centre.position(of: sample) - joint)
                        // How far its own track has carried it from the others', in half lanes towards its side
                        let gone = side * Self.clearance(of: centre.points, at: sample, from: others) / halfLane
                        // Beside the others where it was, until they have made their own way over and its track is
                        // as far out as that: either side moving sooner would put one on the other. A track that
                        // leaves by the other side takes it across them instead, past a corridor's width of leeway.
                        let held = gone >= -slack ? min(clear, clear + theirChange - gone) : clear + 2 * slack + gone
                        guard held > 0, away < hold else { break }
                        lanes[sample] += side * held * min(1, (1 - away / hold) / 0.4)
                        sample += ahead ? 1 : -1
                    }
                    break
                }
                guard !parted else { continue }
                // Among the same lines it is a crossing: a slant across them, longer the more lanes it crosses
                let reach = abs(change) * Self.crossingPoints * metersPerPoint
                var sample = max(0, centre.sample(after: joint - reach))
                while sample < lanes.count, centre.position(of: sample) < joint + reach {
                    let position = centre.position(of: sample)
                    let done = (position - joint + reach) / (2 * reach)
                    lanes[sample] += position < joint ? -change * done : change * (1 - done)
                    sample += 1
                }
            }
            lanes = Self.mean(lanes, over: Int((Self.taperPoints * metersPerPoint / centre.spacing).rounded()))
            let moved = Self.offset(centre.points, lanes: lanes, halfLane: halfLane)
            // Detail under a fifth of a point can't be seen
            let points = Self.simplified(moved, tolerance: 0.2 * metersPerPoint)
            let stations = line.stations.compactMap { id in
                network.trackCoordinate(ofStation: id).map { (id: id, point: Point($0)) }
            }
            return Path(line: line, points: points, stations: stations)
        }
    }

    /// The lines beside `index` on one side of the joint after its step `step` and gone on the other: where each
    /// goes from there (`ahead`), or comes from, as the centre of its track, and the most half lanes any of them
    /// moves over for it. Lines taking one edge count once.
    private func partings(
        from index: Int, after step: Int, ahead: Bool, centres: [Centre], within reach: Double
    ) -> (tracks: [[Point]], change: Double) {
        let steps = lines[index].steps
        let (shared, other) = ahead ? (steps[step], steps[step + 1]) : (steps[step + 1], steps[step])
        let staying = Set((users[other.edge] ?? []).map(\.line))
        var ways: [Int: [Point]] = [:]
        var change = 0.0
        for user in users[shared.edge] ?? [] where user.line != index && !staying.contains(user.line) {
            let theirs = lines[user.line].steps
            // Their track goes on from the joint the way they travel, or back the way they came
            let forward = (theirs[user.step].reversed == shared.reversed) == ahead
            let next = forward ? user.step + 1 : user.step - 1
            // A line that ends at the joint goes nowhere to keep clear of
            guard theirs.indices.contains(next) else { continue }
            change = max(change, abs(theirs[user.step].halfLanes - theirs[next].halfLanes))
            guard ways[theirs[next].edge] == nil else { continue }
            let from = forward ? theirs[user.step].end : theirs[user.step].start
            ways[theirs[next].edge] = centres[user.line].points(from: forward ? from : from - reach, to: forward ? from + reach : from)
        }
        return (ways.values.filter { $0.count > 1 }, change)
    }

    /// Halfway along a line, by length
    public static func middle(of coordinates: [TrackCoordinate]) -> TrackCoordinate? {
        let points = coordinates.map(Point.init)
        guard var last = points.first else { return nil }
        var lengths: [Double] = []
        for point in points.dropFirst() {
            lengths.append(hypot(point.x - last.x, point.y - last.y))
            last = point
        }
        var left = lengths.reduce(0, +) / 2
        for (index, length) in lengths.enumerated() where length > 0 {
            if left <= length {
                let (from, to) = (points[index], points[index + 1])
                let fraction = left / length
                return Point(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction).coordinate
            }
            left -= length
        }
        return coordinates.first
    }

    /// The spot on a line nearest a point: its segment's index plus how far along the segment, and how far off it is
    static func nearest(on points: [Point], to target: Point) -> (position: Double, distance: Double) {
        var best = (position: 0.0, distance: Double.infinity)
        for index in 0..<max(0, points.count - 1) {
            let (from, to) = (points[index], points[index + 1])
            let (dx, dy) = (to.x - from.x, to.y - from.y)
            let lengthSquared = dx * dx + dy * dy
            let along =
                lengthSquared > 0
                ? min(1, max(0, ((target.x - from.x) * dx + (target.y - from.y) * dy) / lengthSquared)) : 0
            let distance = hypot(target.x - (from.x + along * dx), target.y - (from.y + along * dy))
            if distance < best.distance { best = (Double(index) + along, distance) }
        }
        return best
    }

    /// How far before and after a change of lane the line spends moving over, in points
    static let taperPoints = 8.0
    /// How far either way a track is averaged to round it off, in points: bends tighter than this open up, and what
    /// is smaller (points, a platform track's kink) goes
    static let roundingPoints = 9.0
    /// Rounding never goes under this many meters, however close the map: a station's platform tracks are that far apart
    static let leastRounding = 40.0
    /// How far apart a rounded track's points are, in points and at least in meters
    static let spacingPoints = 2.0
    static let leastSpacing = 3.0
    /// How far from a junction a line may still be keeping its place beside the lines it left, in points
    static let holdPoints = 240.0
    /// How far either way a line slants to cross half a lane, in points
    static let crossingPoints = 2.5
    /// Tracks this close are one corridor's: which of them a line is on says nothing of where it is heading
    static let sameCorridorMeters = 15.0

    /// How far a line's point is from other lines, to the left of the way it heads there (negative: to the right)
    fileprivate static func clearance(of points: [Point], at index: Int, from others: [[Point]]) -> Double {
        let point = points[index]
        var best = (distance: Double.infinity, foot: point)
        for other in others {
            let near = nearest(on: other, to: point)
            guard near.distance < best.distance else { continue }
            let segment = min(Int(near.position.rounded(.down)), other.count - 2)
            let fraction = near.position - Double(segment)
            let (from, to) = (other[segment], other[segment + 1])
            best = (near.distance, Point(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction))
        }
        let (before, after) = (points[max(0, index - 1)], points[min(points.count - 1, index + 1)])
        // The left of its heading is (-y, x)
        let left = -(after.y - before.y) * (point.x - best.foot.x) + (after.x - before.x) * (point.y - best.foot.y)
        return left < 0 ? -best.distance : best.distance
    }

    // MARK: - Geometry

    /// A point in meters on a flat map of Israel: at this size the error of an equirectangular projection is far
    /// below a lane's width
    struct Point: Equatable, Sendable {
        var x: Double
        var y: Double

        private static let origin = TrackCoordinate(latitude: 31.9, longitude: 34.9)
        private static let metersPerDegree = 111_320.0
        private static let longitudeScale = cos(origin.latitude * .pi / 180)

        init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }

        init(_ coordinate: TrackCoordinate) {
            x = (coordinate.longitude - Self.origin.longitude) * Self.metersPerDegree * Self.longitudeScale
            y = (coordinate.latitude - Self.origin.latitude) * Self.metersPerDegree
        }

        var coordinate: TrackCoordinate {
            TrackCoordinate(
                latitude: Self.origin.latitude + y / Self.metersPerDegree,
                longitude: Self.origin.longitude + x / (Self.metersPerDegree * Self.longitudeScale))
        }
    }

    /// Douglas-Peucker: the points a line needs to stay within `tolerance` of its shape. The ends always stay.
    static func simplified(_ points: [Point], tolerance: Double) -> [Point] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var spans = [(0, points.count - 1)]
        while let (first, last) = spans.popLast() {
            let (start, end) = (points[first], points[last])
            let (dx, dy) = (end.x - start.x, end.y - start.y)
            let lengthSquared = dx * dx + dy * dy
            var farthest = -1
            var gap = tolerance
            for index in (first + 1)..<max(first + 1, last) {
                let (px, py) = (points[index].x - start.x, points[index].y - start.y)
                let along = lengthSquared > 0 ? min(1, max(0, (px * dx + py * dy) / lengthSquared)) : 0
                let distance = hypot(px - along * dx, py - along * dy)
                if distance > gap {
                    gap = distance
                    farthest = index
                }
            }
            if farthest >= 0 {
                keep[farthest] = true
                spans.append((first, farthest))
                spans.append((farthest, last))
            }
        }
        return zip(points, keep).compactMap { $1 ? $0 : nil }
    }

    /// A line's track end to end, measured along itself
    struct Track: Sendable {
        let points: [Point]
        /// How far along the track each point is, in meters
        let along: [Double]
        /// The track's position summed along it up to each point: its mean over a stretch is a difference of two
        private let sums: [Point]

        var length: Double { along.last ?? 0 }

        init(_ points: [Point]) {
            self.points = points
            var along = [0.0]
            var sums = [Point(x: 0, y: 0)]
            for index in points.indices.dropFirst() {
                let (from, to) = (points[index - 1], points[index])
                let length = hypot(to.x - from.x, to.y - from.y)
                along.append(along[index - 1] + length)
                sums.append(
                    Point(x: sums[index - 1].x + (from.x + to.x) / 2 * length, y: sums[index - 1].y + (from.y + to.y) / 2 * length))
            }
            self.along = points.isEmpty ? [] : along
            self.sums = sums
        }

        /// The segment a position is on, and the point there
        private func locate(_ position: Double) -> (segment: Int, point: Point) {
            var (low, high) = (0, max(0, points.count - 2))
            while low < high {
                let middle = (low + high + 1) / 2
                if along[middle] <= position { low = middle } else { high = middle - 1 }
            }
            let (from, to) = (points[low], points[min(low + 1, points.count - 1)])
            let length = along[min(low + 1, along.count - 1)] - along[low]
            let fraction = length > 0 ? min(1, max(0, (position - along[low]) / length)) : 0
            return (low, Point(x: from.x + (to.x - from.x) * fraction, y: from.y + (to.y - from.y) * fraction))
        }

        private func sum(to position: Double) -> Point {
            let (segment, point) = locate(position)
            let length = max(0, position - along[segment])
            return Point(
                x: sums[segment].x + (points[segment].x + point.x) / 2 * length,
                y: sums[segment].y + (points[segment].y + point.y) / 2 * length)
        }

        /// The track rounded off: its mean from `reach` meters back to `reach` meters on. Near an end the reach
        /// shrinks to what track there is, so the ends stay where they are.
        func rounded(at position: Double, reach: Double) -> Point {
            let position = min(length, max(0, position))
            let reach = min(reach, position, length - position)
            guard reach > 1e-6 else { return locate(position).point }
            let (low, high) = (sum(to: position - reach), sum(to: position + reach))
            return Point(x: (high.x - low.x) / (2 * reach), y: (high.y - low.y) / (2 * reach))
        }
    }

    /// A track rounded off for one zoom, as points evenly spaced along the track
    fileprivate struct Centre {
        let points: [Point]
        /// Meters of track between two points
        let spacing: Double

        init(_ track: Track, reach: Double, spacing: Double) {
            guard track.points.count > 1, track.length > 0 else {
                (points, self.spacing) = ([], spacing)
                return
            }
            let count = max(1, Int((track.length / spacing).rounded(.up)))
            self.spacing = track.length / Double(count)
            points = (0...count).map { [spacing = self.spacing] in track.rounded(at: Double($0) * spacing, reach: reach) }
        }

        func position(of sample: Int) -> Double { Double(sample) * spacing }
        func sample(after position: Double) -> Int { Int((position / spacing).rounded(.down)) + 1 }
        func sample(before position: Double) -> Int { Int((position / spacing).rounded(.up)) - 1 }

        func points(from: Double, to: Double) -> [Point] {
            let (first, last) = (max(0, sample(before: from)), min(points.count - 1, sample(after: to)))
            return first < last ? Array(points[first...last]) : []
        }
    }

    /// Each value's mean with its `reach` neighbours either way; past an end the line keeps the value it has there
    static func mean(_ values: [Double], over reach: Int) -> [Double] {
        guard reach > 0, values.count > 1 else { return values }
        var sums = [0.0]
        for value in values { sums.append(sums[sums.count - 1] + value) }
        let (first, last) = (values[0], values[values.count - 1])
        return values.indices.map { index in
            let (low, high) = (index - reach, index + reach)
            var sum = sums[min(values.count, high + 1)] - sums[max(0, low)]
            if low < 0 { sum += first * Double(-low) }
            if high >= values.count { sum += last * Double(high - values.count + 1) }
            return sum / Double(2 * reach + 1)
        }
    }

    /// A rounded line moved sideways: each point `lanes` half lanes to the left of the way the line heads there. On
    /// the inside of a bend tighter than the move the points would pass each other and loop back: those are dropped,
    /// which leaves a corner.
    static func offset(_ points: [Point], lanes: [Double], halfLane: Double) -> [Point] {
        precondition(lanes.count == points.count)
        guard points.count > 1 else { return points }
        var moved: [Point] = []
        var normal = (x: 0.0, y: 0.0)
        for index in points.indices {
            let (before, after) = (points[max(0, index - 1)], points[min(points.count - 1, index + 1)])
            let (x, y) = (after.x - before.x, after.y - before.y)
            let length = hypot(x, y)
            // Points on one spot head nowhere: the heading before them stands
            if length > 1e-9 { normal = (-y / length, x / length) }
            let shift = lanes[index] * halfLane
            moved.append(Point(x: points[index].x + normal.x * shift, y: points[index].y + normal.y * shift))
        }
        var kept = [moved[0]]
        for index in 1..<moved.count {
            let last = kept[kept.count - 1]
            let (x, y) = (points[index].x - points[index - 1].x, points[index].y - points[index - 1].y)
            // The last point stays whatever came before it: it is the line's end
            if (moved[index].x - last.x) * x + (moved[index].y - last.y) * y > 0 || index == moved.count - 1 {
                kept.append(moved[index])
            }
        }
        return kept
    }
}
