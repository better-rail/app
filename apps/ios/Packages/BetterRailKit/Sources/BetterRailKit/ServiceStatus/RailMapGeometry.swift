import Foundation

/// A step of a lane's path with its bends rounded, in map units: what the TS reference writes as SVG path data, in a
/// form a native path takes directly.
public enum MapPathCommand: Sendable, Hashable {
    case move(MapPoint)
    case line(MapPoint)
    /// The bend at `corner`: an arc of `radius` from the current point (on the segment into the corner) to `end` (on
    /// the segment out of it), tangent to both. SVG's `A r r 0 0 sweep end`; Core Graphics'
    /// `addArc(tangent1End: corner, tangent2End: end, radius:)`. `sweep` is true for a right turn on screen.
    case arc(corner: MapPoint, end: MapPoint, radius: Double, sweep: Bool)
    case close

    /// Where the step ends
    public var end: MapPoint? {
        switch self {
        case .move(let p), .line(let p): p
        case .arc(_, let end, _, _): end
        case .close: nil
        }
    }
}

/// The geometry helpers of `map-model.ts` the renderer needs.
public enum RailMapGeometry {
    /// Map units rounded to three decimals, as the path data and rail-lines.json write them (`round3`). JS's
    /// `Math.round` rounds halves up, so -0.5 goes to 0.
    public static func round3(_ n: Double) -> Double {
        (n * 1000 + 0.5).rounded(.down) / 1000
    }

    /// A number as JS prints it after `round3`: no trailing ".0", and no "-0"
    public static func format(_ n: Double) -> String {
        let r = round3(n)
        if r == 0 { return "0" }
        if r == r.rounded(), abs(r) < 1e15 { return String(Int(r)) }
        return "\(r)"
    }

    static let eps = 1e-6

    /// Straight segments through `points` (`polylineD`)
    public static func polyline(_ points: [MapPoint]) -> [MapPathCommand] {
        points.enumerated().map { $0.offset == 0 ? .move($0.element) : .line($0.element) }
    }

    /// The path through `points` with every bend an arc (`roundedPathD`). The radius on the centre lane is `radius`;
    /// a vertex drawn at a lane offset gets a radius shifted by it so parallel lanes bend concentrically. Radii shrink
    /// where a neighbouring segment is too short.
    public static func roundedPath(
        _ points: [MapPoint], offsets: [Double]? = nil, radius: Double, close: Bool = false
    ) -> [MapPathCommand] {
        let n = points.count
        if n < 3 { return polyline(points) }

        func corner(_ i: Int) -> (s: MapPoint, e: MapPoint, r: Double, sweep: Bool)? {
            let a = points[(i - 1 + n) % n]
            let v = points[i]
            let b = points[(i + 1) % n]
            let din = MapPoint(x: v.x - a.x, y: v.y - a.y)
            let dout = MapPoint(x: b.x - v.x, y: b.y - v.y)
            let l1 = hypot(din.x, din.y)
            let l2 = hypot(dout.x, dout.y)
            if l1 < eps || l2 < eps { return nil }
            let u1 = MapPoint(x: din.x * (1 / l1), y: din.y * (1 / l1))
            let u2 = MapPoint(x: dout.x * (1 / l2), y: dout.y * (1 / l2))
            let turn = u1.x * u2.y - u1.y * u2.x
            let dot = u1.x * u2.x + u1.y * u2.y
            if abs(turn) < 1e-4 && dot > 0 { return nil }
            // Deflection angle; the tangent length from the vertex is r·tan(φ/2)
            let phi = atan2(abs(turn), dot)
            let tan = Foundation.tan(phi / 2)
            let offset = offsets.flatMap { i < $0.count ? $0[i] : nil } ?? 0
            // A lane on the outside of the bend gets a larger radius: right turns (turn > 0) have the east lanes outside
            var r = max(0.35, radius + offset * (turn > 0 ? 1 : -1))
            let room = min(l1, l2) / 2
            if r * tan > room { r = room / tan }
            let t = r * tan
            return (
                MapPoint(x: v.x - u1.x * t, y: v.y - u1.y * t), MapPoint(x: v.x + u2.x * t, y: v.y + u2.y * t), r,
                turn > 0
            )
        }

        var commands: [MapPathCommand] = []
        let first = close ? 0 : 1
        let last = close ? n - 1 : n - 2
        if !close { commands.append(.move(points[0])) }
        for i in first...last {
            let move = commands.isEmpty
            guard let c = corner(i) else {
                commands.append(move ? .move(points[i]) : .line(points[i]))
                continue
            }
            commands.append(move ? .move(c.s) : .line(c.s))
            commands.append(.arc(corner: points[i], end: c.e, radius: c.r, sweep: c.sweep))
        }
        commands.append(close ? .close : .line(points[n - 1]))
        return commands
    }

    /// SVG path data for the commands, written as the TS reference writes it
    public static func svgPathData(_ commands: [MapPathCommand]) -> String {
        func pt(_ p: MapPoint) -> String { "\(format(p.x)) \(format(p.y))" }
        return commands.map { command in
            switch command {
            case .move(let p): "M\(pt(p))"
            case .line(let p): "L\(pt(p))"
            case .arc(_, let end, let radius, let sweep):
                "A\(format(radius)) \(format(radius)) 0 0 \(sweep ? 1 : 0) \(pt(end))"
            case .close: "Z"
            }
        }
        .joined(separator: " ")
    }

    /// The distance from `p` to the segment `a`–`b` (`segmentDistance`)
    public static func segmentDistance(_ p: MapPoint, _ a: MapPoint, _ b: MapPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSq = dx * dx + dy * dy
        let t = lengthSq == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// The box a name of `size` fills when anchored at `anchor` on `side` (`labelBox`)
    public static func labelBox(anchor: MapPoint, side: LabelSide, size: MapSize) -> MapBox {
        switch side {
        case .left:
            MapBox(
                left: anchor.x - size.width, top: anchor.y - size.height / 2, right: anchor.x,
                bottom: anchor.y + size.height / 2)
        case .right:
            MapBox(
                left: anchor.x, top: anchor.y - size.height / 2, right: anchor.x + size.width,
                bottom: anchor.y + size.height / 2)
        case .above:
            MapBox(
                left: anchor.x - size.width / 2, top: anchor.y - size.height, right: anchor.x + size.width / 2,
                bottom: anchor.y)
        case .below:
            MapBox(
                left: anchor.x - size.width / 2, top: anchor.y, right: anchor.x + size.width / 2,
                bottom: anchor.y + size.height)
        }
    }
}

/// The station names as the map sets them (`isRtlScript`, `nameFontSize`, `mapStationName`).
public enum RailMapText {
    /// Hebrew or Arabic letters (`isRtlScript`)
    public static func isRtlScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0590...0x06FF).contains($0.value) }
    }

    /// The size a name is set at, scaled down for Latin/Cyrillic script (`nameFontSize`)
    public static func nameFontSize(_ text: String, constants: RailMapConstants) -> Double {
        constants.labelFontSize * (isRtlScript(text) ? 1 : constants.latinScale)
    }

    /// The name shown on the map: the app's own name for the station, less the city inside a city frame
    /// ("Tel Aviv - HaShalom" → "HaShalom") (`mapStationName`). A slash may break a line ("North/University"), which
    /// needs a zero-width space after it.
    public static func mapStationName(_ name: String, stationNameOnly: Bool) -> String {
        var text = name.replacingOccurrences(of: "/", with: "/\u{200B}").trimmingCharacters(in: .whitespacesAndNewlines)
        if stationNameOnly {
            let parts = text.split(separator: /\s+[-–]\s+/, omittingEmptySubsequences: false)
            if parts.count > 1 { text = parts.dropFirst().joined(separator: " - ") }
        }
        return text
    }

    /// A two-part name ("Petah Tikva - Segula") is set as two lines without the dash when it doesn't fit on one, as
    /// the Tube map wraps its names (`wrappedName`): the name's parts, or nil for a name of one part.
    public static func nameParts(_ text: String) -> [String]? {
        guard text.contains(/\s[-–]\s/) else { return nil }
        return text.split(separator: /\s+[-–]\s+/, omittingEmptySubsequences: false).map(String.init)
    }
}

extension RailMapModel {
    /// The station's name as the map shows it (the airport's shortened), less the city inside a city frame
    /// (`labelText`)
    public func labelText(stationId: String, stationNameOnly: Bool, language: AppLanguage, stations: Stations?) -> String {
        let name =
            layout.mapNameOverrides[stationId]?[language] ?? stations?[stationId]?.name(in: language) ?? stationId
        return RailMapText.mapStationName(name, stationNameOnly: stationNameOnly)
    }

    /// The tick beside a lone line's stop, reaching out from the line's edge towards the name (`tickFor`)
    public func tick(for mark: StationMark, side: LabelSide) -> (from: MapPoint, to: MapPoint) {
        let dir = side.direction
        let p = mark.lanes[0].point
        let half = constants.lineStroke / 2
        let from = MapPoint(x: p.x + dir.x * half, y: p.y + dir.y * half)
        return (from, MapPoint(x: from.x + dir.x * constants.tickLength, y: from.y + dir.y * constants.tickLength))
    }

    /// A lane's whole path, bends rounded
    public func path(of line: MapLinePath) -> [MapPathCommand] {
        RailMapGeometry.roundedPath(line.vertices, offsets: line.offsets, radius: constants.cornerRadius)
    }

    /// The path of the stretch of `line` between two of its stations, in either order, its bends rounded the same
    /// way as the whole line so it lies exactly on it (`linePathBetween`)
    public func path(of line: MapLinePath, from: String, to: String) -> [MapPathCommand]? {
        guard let a = line.stationIndex[from], let b = line.stationIndex[to] else { return nil }
        let range = min(a, b)...max(a, b)
        return RailMapGeometry.roundedPath(
            Array(line.vertices[range]), offsets: Array(line.offsets[range]), radius: constants.cornerRadius)
    }

    /// The stretch of `line` between two of its stations, `extra` stations further at each end where the line goes on
    /// (`lineStretch`)
    public func stretch(of line: MapLinePath, from: String, to: String, extra: Int = 0) -> LineStretch? {
        let order = line.stationOrder
        guard let a = order.firstIndex(of: from), let b = order.firstIndex(of: to) else { return nil }
        let first = max(0, min(a, b) - extra)
        let last = min(order.count - 1, max(a, b) + extra)
        let vertices = line.vertices(between: order[first], and: order[last])
        func at(_ index: Int) -> Int { line.stationIndex[order[index]] ?? 0 }
        // Out from an end station: halfway along the lane to the next one, else a little past it, away from the stretch
        func beyond(_ end: Int, _ next: Int, inward: MapPoint) -> MapPoint {
            if next >= 0 && next < order.count { return Self.halfwayAlong(line.vertices, from: at(end), to: at(next)) }
            let p = line.vertices[at(end)]
            let room = constants.endStationRoom
            return MapPoint(x: p.x, y: p.y + (p.y >= inward.y ? room : -room))
        }
        let framed =
            vertices.isEmpty
            ? []
            : [beyond(first, first - 1, inward: vertices[vertices.count - 1])] + vertices
                + [beyond(last, last + 1, inward: vertices[0])]
        return LineStretch(
            vertices: vertices, framed: framed, stationIds: Array(order[first...last]),
            before: Array(order[0..<first].reversed()), after: Array(order[(last + 1)...]))
    }

    /// The point halfway along `vertices` from index `from` to index `to`
    static func halfwayAlong(_ vertices: [MapPoint], from: Int, to: Int) -> MapPoint {
        let step = to > from ? 1 : -1
        var total = 0.0
        var i = from
        while i != to {
            total += hypot(vertices[i + step].x - vertices[i].x, vertices[i + step].y - vertices[i].y)
            i += step
        }
        var left = total / 2
        i = from
        while i != to {
            let a = vertices[i]
            let b = vertices[i + step]
            let d = hypot(b.x - a.x, b.y - a.y)
            if left <= d {
                let t = d == 0 ? 0 : left / d
                return MapPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            left -= d
            i += step
        }
        return vertices[to]
    }

    /// The station whose marker is closest to `p` within `tolerance` map units, for tap selection (`nearestStation`)
    public func nearestStation(to p: MapPoint, tolerance: Double) -> StationMark? {
        var best: (mark: StationMark, distance: Double)?
        for mark in marks {
            let calling = mark.lanes.filter(\.calls)
            guard let first = calling.first, let last = calling.last else { continue }
            let distance = RailMapGeometry.segmentDistance(p, first.point, last.point)
            if distance <= tolerance && (best == nil || distance < best!.distance) { best = (mark, distance) }
        }
        return best?.mark
    }

    /// The line closest to `p` within `tolerance` map units, for tap selection (`nearestLine`)
    public func nearestLine(to p: MapPoint, tolerance: Double) -> MapLinePath? {
        var best: (line: MapLinePath, distance: Double)?
        for line in lines {
            for (a, b) in zip(line.vertices, line.vertices.dropFirst()) {
                let distance = RailMapGeometry.segmentDistance(p, a, b)
                if distance <= tolerance && (best == nil || distance < best!.distance) { best = (line, distance) }
            }
        }
        return best?.line
    }

    /// Where the station sits on the map: the middle of its marker; nil when no line calls there (`stationPoint`)
    public func stationPoint(_ stationId: String) -> MapPoint? {
        mark(stationId)?.centre
    }
}

extension MapLinePath {
    /// The vertices along the stretch between two of the line's stations, in either order; empty when either station
    /// is not on the line. The stretch a disruption map frames (`lineVerticesBetween`).
    public func vertices(between from: String, and to: String) -> [MapPoint] {
        guard let a = stationIndex[from], let b = stationIndex[to] else { return [] }
        return Array(vertices[min(a, b)...max(a, b)])
    }

    /// Where the given stations sit on the line; stations not on it are skipped (`lineStationPoints`)
    public func points(at stationIds: [String]) -> [MapPoint] {
        stationIds.compactMap { stationIndex[$0].map { vertices[$0] } }
    }
}

/// A stretch of a line widened by some stations at each end, with the stations past either end, walking outward
/// (`LineStretch`)
public struct LineStretch: Sendable, Hashable {
    public var vertices: [MapPoint]
    /// What a picture of the stretch takes in: its vertices, out to halfway to the next station where the line goes
    /// on (so the picture's edge cuts the line between stations), or a little past an end station
    public var framed: [MapPoint]
    /// The stations on the widened stretch, in the lane's order
    public var stationIds: [String]
    /// Past the stretch's first and last stations, nearest first; empty where the line ends
    public var before: [String]
    public var after: [String]
}
