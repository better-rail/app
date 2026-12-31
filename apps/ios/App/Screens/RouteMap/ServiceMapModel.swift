import BetterRailKit
import BetterRailTracks
import MapKit
import Observation
import SwiftUI

/// What the card over the map shows
enum ServiceMapCard: Equatable {
    case station(Int)
    case line(String)
    /// Every line with how it's running
    case lineStatus
}

/// A station picked up from the map and carried to another, to plan a trip between them. It changes when the finger
/// comes onto a station or leaves one, not as it moves: where the finger is, is `ServiceMapModel.dragFinger`.
struct StationDrag: Equatable {
    var originId: Int
    /// The station under the finger, once there is one
    var targetId: Int?
}

/// The service lines over the map: their geometry at the map's zoom, the stations to tap and drag, and the live status
/// laid over them
@MainActor
@Observable
final class ServiceMapModel {
    struct Line: Identifiable, Sendable {
        let id: String
        /// Its id at one zoom step. The map puts what's new over what it has, so lines drawn for another step go in
        /// together, under another id, to keep their order.
        let drawId: String
        let color: Color
        /// A darker shade of its colour, for the edge that sets it off from the map
        let edge: Color
        /// The same two for a dark map, where the catalogue's colours glare: a little greyer and a touch dimmer
        let night: Color
        let nightEdge: Color
        /// A pale wash of its colour, for a stretch no train is running on, and the same for a dark map
        let ghost: Color
        let nightGhost: Color
        let coordinates: [CLLocationCoordinate2D]
        /// The stations it calls at, in order
        let stations: [Int]
        let path: ServiceLines.Path
    }

    /// A station on the lines as drawn
    struct Pin: Identifiable, Sendable {
        let id: Int
        /// Its id at one zoom step, like a line's
        let drawId: String
        /// Its middle: where a touch finds it and its name goes
        let coordinate: CLLocationCoordinate2D
        /// Across the lanes of the lines calling there; nil for a station no drawn line has, which isn't there for a
        /// finger either
        let mark: ServiceLines.StationMark?
        /// Drawn at this zoom. From far off the stations of a city would pile up: the ones more lines call at stay.
        var isShown = true
    }

    /// A piece of a line where trains run: the whole of it, or what is left around the stretches that are closed
    struct Running: Identifiable {
        /// Fresh whenever the lines or what is closed on them change, for the pieces to go in together and in order
        let id: String
        let line: Line
        let coordinates: [CLLocationCoordinate2D]
    }

    /// A station's mark as drawn: a pill across neighbouring lanes, a dot on one
    struct StationBar: Identifiable {
        let id: String
        let span: [CLLocationCoordinate2D]
        /// Behind what the map is showing: a route, or the lines a card is about
        let isBack: Bool
    }

    /// A stretch no train serves: cut out of its line and drawn in a pale wash of its colour
    struct Closure: Identifiable {
        /// Fresh for every drawing, like a line's
        let id: String
        let lineId: String
        let coordinates: [CLLocationCoordinate2D]
    }

    /// How the lines are drawn at a zoom, in points: broad and a little apart up close, fine and touching with a
    /// region on screen, and from farther still drawn over one another into a slim cord, where a ribbon as wide as
    /// its lines would tangle at every junction and leave a line stranded beside a lane nothing runs in yet
    struct Stroke: Sendable {
        /// A line's colour
        let width: Double
        /// Its darker edge, each side
        let edge: Double
        /// The map showing between two lines sharing a track
        let gap: Double
        /// A station's mark along the track; its outline is over that
        let station: Double
        let stationOutline: Double

        /// From one line's middle to the next's
        let pitch: Double

        init(metersPerPoint: Double) {
            // 0 with a region on screen, 1 with a few streets
            let close = min(1, max(0, log2(150 / metersPerPoint) / 5))
            // 0 until the map shows more than a region, 1 with the whole network on it
            let far = min(1, max(0, log2(metersPerPoint / 150) / 1.2))
            width = 2.4 + 3.6 * close - 0.8 * far
            edge = (0.25 + 0.15 * close) * (1 - far)
            gap = (0.9 + 0.5 * close) * (1 - far)
            // 0 until the map shows more than a region, 1 with the country small on it
            let squeeze = min(1, max(0, log2(metersPerPoint / 200) / 1.6))
            pitch = (width + 2 * edge + gap) * (1 - 0.55 * squeeze)
            station = width + 1 + close
            stationOutline = 0.8 + 0.4 * close
        }
    }

    /// The mark on a disrupted line that opens its card
    struct Badge: Identifiable {
        /// The line's id
        let id: String
        let coordinate: CLLocationCoordinate2D
        let level: ServiceStatusLevel
    }

    /// How much the map shows: the stations are marked from the region in, and named in a city
    enum Detail: Sendable {
        case country, region, city

        init(metersPerPoint: Double) {
            self = metersPerPoint > 150 ? .country : metersPerPoint > 45 ? .region : .city
        }
    }

    private(set) var lines: [Line] = []
    private(set) var pins: [Pin] = []
    private(set) var stroke = Stroke(metersPerPoint: 380)
    /// The zoom the lines were drawn for
    private(set) var drawnMetersPerPoint = 380.0
    /// Counts the changes to what is drawn over the lines, so the stations' marks go in again over it: the map puts
    /// what's new on top
    private(set) var overlayStep = 0
    private(set) var detail = Detail.country
    /// nil until the server answers, and on a server without the status routes
    private(set) var status: ServiceStatusSnapshot?
    private(set) var closures: [Closure] = []
    private(set) var running: [Running] = []
    private(set) var badges: [Badge] = []
    /// The marks of trouble in the way of the route the map shows alone
    private(set) var routeBadges: [Badge] = []

    /// The route of an open list of trains or an open route's details, which the map shows without the rest of the
    /// network. What isn't shown isn't there for a finger either.
    struct RouteScope {
        struct Leg {
            /// The stations the train calls at, in order
            let stops: [Int]
            /// The line from each to the next; empty where a station is unknown
            let stretches: [[CLLocationCoordinate2D]]
        }

        let legs: [Leg]
        let stops: Set<Int>

        init(legs: [Leg]) {
            self.legs = legs
            stops = Set(legs.flatMap(\.stops))
        }
    }

    private(set) var routeOnly: RouteScope?
    /// The lines between the planner's two stations and the ones of a ride under way, which the map shows without the
    /// others; nil until both stations are picked
    var tripLines: Set<String>?
    var card: ServiceMapCard?
    /// The cards one led to another through, for the way back. Good only while its last step ends at the card that's
    /// up: a tap on the map opens a card that no other led to.
    private var trail: [(from: ServiceMapCard, to: ServiceMapCard)] = []
    private(set) var drag: StationDrag?
    /// Where the finger carrying a station is, on screen. Only the line drawn to it reads this, so a moving finger
    /// draws that line again and nothing else: the map with everything on it would not keep up.
    private(set) var dragFinger: CGPoint?
    /// The way along the tracks to the station under the finger, once it is worked out, as fine as the map's zoom
    /// shows
    private(set) var dragTracks: [CLLocationCoordinate2D]?
    /// Counts the times the lines were put up, for what is drawn over them to go in again with them; see `Line.drawId`
    private(set) var generation = 0

    /// What a touch on the map came to
    enum Outcome {
        /// A station carried onto another
        case trip(originId: Int, destinationId: Int)
        /// A tap that opened a card about this place
        case opened(CLLocationCoordinate2D)
    }

    /// The line the card is about
    var cardLine: String? { if case .line(let id) = card { id } else { nil } }

    /// The service status is open beside the map: a tap is about lines, and about stations once the map marks them. From
    /// far off there is a station within a finger's reach of any place on a line.
    var isAboutLines = false
    /// The lines the last tap could have meant, the nearest first
    @ObservationIgnored private(set) var tappedLines: [String] = []

    /// The lines of the service status page open beside the map
    var pageLines: Set<String>?

    /// The announced change open in the list of lines, beside the map or in the card over it. The lines are drawn as they
    /// run while it lasts, not as they do now.
    var update: ServiceUpdate? {
        didSet { if update != oldValue { layStatus() } }
    }

    /// The line the card is about, or the page beside the map, drawn over the dimmed others
    var focusedLines: Set<String>? {
        switch card {
        case .line(let id): [id]
        case .lineStatus where update != nil: update.map { Set($0.lineIds) }
        case .lineStatus: status.map { Set($0.disruptedLines.map(\.lineId)) }.flatMap { $0.isEmpty ? nil : $0 }
        case .station, nil: pageLines
        }
    }

    /// The lines the map is to draw, nil for the whole network: the planned trip's, except while a station is carried,
    /// which may go to any other, while the service status is open beside the map, and with a card up about something
    /// the trip's lines don't have
    var wantedLines: Set<String>? {
        guard let tripLines, drag == nil, !isAboutLines else { return nil }
        let hasCard =
            switch card {
            case .line(let id): tripLines.contains(id)
            case .station(let id): tripLines.contains { RailLines.line($0)?.calls(at: String(id)) ?? false }
            case .lineStatus: false
            case nil: true
            }
        return hasCard ? tripLines : nil
    }

    /// The marks the map draws: every line's, and beside a route shown alone or a page about some lines, the ones of the
    /// lines a card or that page is about
    var badgesOnMap: [Badge] {
        guard routeOnly != nil || pageLines != nil else { return badges }
        return focusedLines.map { focus in badges.filter { focus.contains($0.id) } } ?? []
    }

    /// The marks drawn again over a route's line
    var badgesOverRoute: [Badge] {
        if let focus = focusedLines { return badges.filter { focus.contains($0.id) } }
        return routeOnly == nil ? badges : routeBadges
    }

    @ObservationIgnored private(set) var metersPerPoint = 380.0
    /// The lines laid out for one zoom step
    private struct Drawing: Sendable {
        let lines: [Line]
        let pins: [Pin]
        let stroke: Stroke
        let metersPerPoint: Double
        /// What the lines cover
        let bounds: Box
    }

    /// A part of the country, by its latitudes and longitudes
    private struct Box: Sendable {
        var south, north, west, east: Double

        init?(around coordinates: some Sequence<CLLocationCoordinate2D>) {
            var iterator = coordinates.makeIterator()
            guard let first = iterator.next() else { return nil }
            (south, north, west, east) = (first.latitude, first.latitude, first.longitude, first.longitude)
            while let next = iterator.next() {
                south = min(south, next.latitude)
                north = max(north, next.latitude)
                west = min(west, next.longitude)
                east = max(east, next.longitude)
            }
        }

        init(_ rect: MKMapRect) {
            let corner = MKMapPoint(x: rect.minX, y: rect.minY).coordinate
            let opposite = MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate
            (north, west, south, east) = (corner.latitude, corner.longitude, opposite.latitude, opposite.longitude)
        }

        func contains(_ other: Box) -> Bool {
            south <= other.south && north >= other.north && west <= other.west && east >= other.east
        }

        /// Whether the straight piece between two places may pass through it
        func meets(_ from: CLLocationCoordinate2D, _ to: CLLocationCoordinate2D) -> Bool {
            max(from.latitude, to.latitude) >= south && min(from.latitude, to.latitude) <= north
                && max(from.longitude, to.longitude) >= west && min(from.longitude, to.longitude) <= east
        }

        /// The pieces of a line that pass through it, each whole from the point before it comes in to the one after
        /// it leaves
        func pieces(of coordinates: [CLLocationCoordinate2D]) -> [[CLLocationCoordinate2D]] {
            var pieces: [[CLLocationCoordinate2D]] = []
            var start: Int?
            for index in coordinates.indices.dropLast() {
                if meets(coordinates[index], coordinates[index + 1]) {
                    start = start ?? index
                } else if let from = start {
                    pieces.append(Array(coordinates[from...index]))
                    start = nil
                }
            }
            if let start {
                // All of it, as it is
                if start == 0 { return [coordinates] }
                pieces.append(Array(coordinates[start...]))
            }
            return pieces
        }
    }

    /// What the map shows, and the part of the country the lines are drawn in: with a town on screen the map is
    /// given the lines around it only, a few hundred points of them for the thousands the whole network takes that
    /// close, which is what lets it draw them again within a frame of a pinch. Nil while everything is drawn.
    @ObservationIgnored private var visible: MKMapRect?
    @ObservationIgnored private var window: Box?
    @ObservationIgnored private var bounds: Box?

    /// The zoom step the map is at, in sixths of an octave of meters to a point, and the one whose lines are up.
    /// Lanes are laid out again only from one step to the next.
    @ObservationIgnored private var wanted: Int?
    @ObservationIgnored private var shown: Int?
    /// The steps laid out already, for a pinch to find each one ready as it gets there, and the ones being laid out
    @ObservationIgnored private var drawings: [Int: Drawing] = [:]
    @ObservationIgnored private var underway: Set<Int> = []
    @ObservationIgnored private var layouts: [Task<Void, Never>] = []
    /// The lines being laid out, nil for all of them
    @ObservationIgnored private var laidLines: Set<String>?
    /// Goes up when the lines to draw change, or the catalogue's lines or tracks: a step laid out before that is of
    /// the old ones
    @ObservationIgnored private var epoch = 0
    /// The epoch the lines that are up were laid out in
    @ObservationIgnored private var shownEpoch = 0
    @ObservationIgnored private var touch: Touch?
    @ObservationIgnored private var pickup: Task<Void, Never>?
    @ObservationIgnored private var tracking: Task<Void, Never>?

    private struct Touch {
        var began = Date.now
        var moved = false
        var location = CGPoint.zero
    }

    // MARK: Geometry

    /// The map moved: lanes keep their width on screen, so another zoom needs the lines drawn again
    func cameraChanged(_ proxy: MapProxy, visible: MKMapRect) {
        self.visible = visible
        // A hundred points across the middle of the map, which is as wide there however it is tilted
        guard let left = proxy.convert(CGPoint(x: 190, y: 250), from: .global),
            let right = proxy.convert(CGPoint(x: 290, y: 250), from: .global)
        else { return }
        let meters = MKMapPoint(left).distance(to: MKMapPoint(right))
        guard meters > 0 else { return }
        draw(metersPerPoint: meters / 100)
        // The lines are drawn a screen farther than the map shows on every side: once it has moved most of the way
        // there, they are drawn again around where it is now
        if let window, !window.contains(Box(visible.insetBy(dx: -visible.width / 4, dy: -visible.height / 4))) {
            generation += 1
            layStatus(drawnAgain: true)
        }
    }

    /// The lines for the whole country, if the map hasn't said how much it shows yet
    func drawIfNeeded() {
        if wanted == nil { draw(metersPerPoint: metersPerPoint) }
    }

    /// Draws these lines and no others, side by side with no room left for the ones that are gone; nil for all
    func draw(only lines: Set<String>?) {
        guard lines != laidLines else { return }
        laidLines = lines
        layOutAgain()
    }

    /// The app downloaded newer lines or tracks
    func catalogueChanged() { layOutAgain() }

    /// Every step is laid out again, and the map's own goes up when ready
    private func layOutAgain() {
        epoch += 1
        for layout in layouts { layout.cancel() }
        layouts = []
        drawings = [:]
        underway = []
        guard wanted != nil else { return }
        wanted = nil
        draw(metersPerPoint: metersPerPoint)
    }

    /// The steps there are: from a meter to a point, closer than which the lanes just spread with the map, out to
    /// the whole region around the country
    private static let steps = 0...84

    private func draw(metersPerPoint: Double) {
        self.metersPerPoint = metersPerPoint
        // Always the step just farther out than the map is: lanes are laid out on the ground, so drawn for a map
        // that shows more they sit a little wider apart on screen, never closer, and the gap between two lines
        // doesn't close up between steps
        let raw = Int((log2(metersPerPoint) * 6).rounded(.up))
        let step = min(max(raw, Self.steps.lowerBound), Self.steps.upperBound)
        guard step != wanted else { return }
        let isFirst = wanted == nil
        wanted = step
        if let drawing = drawings[step] { show(drawing, at: step) }
        prepare(step, priority: .userInitiated)
        guard isFirst else { return }
        // Every other step is laid out right away too, nearest the map first: about a second of work in all, off
        // the main thread, and some megabytes to keep, for a pinch to find each step there as it gets to it
        for other in Self.steps.sorted(by: { abs($0 - step) < abs($1 - step) }) {
            prepare(other, priority: .utility)
        }
    }

    /// Lays a step out off the main thread, unless it is there or on its way
    private func prepare(_ step: Int, priority: TaskPriority) {
        guard Self.steps.contains(step), drawings[step] == nil, underway.insert(step).inserted else { return }
        let (epoch, laidLines) = (epoch, laidLines)
        layouts.append(Task(priority: priority) {
            let drawing = await Self.build(step: step, epoch: epoch, only: laidLines)
            guard epoch == self.epoch else { return }
            underway.remove(step)
            guard let drawing else { return }
            drawings[step] = drawing
            // Up at once if it is the map's step, and also if it is only nearer to it than what is up: a pinch that
            // outruns the laying out still sees the lines follow it. Lines of an older epoch stay up until the map's
            // own step is ready, then give way to it.
            guard let wanted else { return }
            let isNearer = shown.map { abs(step - wanted) < abs($0 - wanted) } ?? true
            guard shownEpoch == epoch ? isNearer : step == wanted else { return }
            show(drawing, at: step)
        })
    }

    private func show(_ drawing: Drawing, at step: Int) {
        shown = step
        shownEpoch = epoch
        generation += 1
        lines = drawing.lines
        pins = drawing.pins
        stroke = drawing.stroke
        drawnMetersPerPoint = drawing.metersPerPoint
        detail = Detail(metersPerPoint: drawing.metersPerPoint)
        bounds = drawing.bounds
        layStatus(drawnAgain: true)
    }

    /// - Parameters:
    ///   - epoch: the one the lines are of. It is in the name they are drawn under, so the lines of a newer one go in
    ///     as new ones, together.
    ///   - only: the lines to lay out; all of them when nil, or when the tracks are missing one of these
    @concurrent private static func build(step: Int, epoch: Int, only: Set<String>?) async -> Drawing? {
        guard !Task.isCancelled, let network = ServiceLines.current else { return nil }
        let picked = only.map(network.only)
        let source = picked.flatMap { $0.lines.count == only?.count ? $0 : nil } ?? network
        let metersPerPoint = pow(2, Double(step) / 6)
        let stroke = Stroke(metersPerPoint: metersPerPoint)
        let laneWidth = stroke.pitch
        let stations = Dictionary(uniqueKeysWithValues: source.lines.map { ($0.id, $0.stations) })
        let paths = source.paths(metersPerPoint: metersPerPoint, laneWidth: laneWidth)
        let lines = paths.map { path in
            Line(
                id: path.id, drawId: "\(epoch).\(step)/\(path.id)", color: Color(hex: path.color),
                edge: Color(hex: path.color, shade: 0.55), night: Color(hex: path.color, shade: 0.9, mix: 0.22),
                nightEdge: Color(hex: path.color, shade: 0.5, mix: 0.22),
                ghost: Color(hex: path.color, mix: 0.62, toward: 0.97),
                nightGhost: Color(hex: path.color, mix: 0.6, toward: 0.2),
                coordinates: path.coordinates.map(\.location), stations: stations[path.id] ?? [], path: path)
        }
        var calls: [Int: Int] = [:]
        for line in lines { for station in line.stations { calls[station, default: 0] += 1 } }
        // Which way the track runs at a station is read over a few points of it either side
        let marks = Dictionary(
            source.marks(on: paths, reach: max(6 * metersPerPoint, 60)).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        // Every station, drawn or not: a card can be about any of them
        var pins = network.stations.map { station in
            Pin(
                id: station.id, drawId: "\(epoch).\(step)/\(station.id)",
                coordinate: (marks[station.id]?.coordinate ?? station.coordinate).location, mark: marks[station.id])
        }
        // Room between two stations' marks, in points; none needed once the map is close
        let room = Detail(metersPerPoint: metersPerPoint) == .city ? 0.0 : 5.0
        var shown: [MKMapPoint] = []
        for index in pins.indices.sorted(by: { calls[pins[$0].id, default: 0] > calls[pins[$1].id, default: 0] }) {
            let place = MKMapPoint(pins[index].coordinate)
            pins[index].isShown = pins[index].mark != nil && !shown.contains { $0.distance(to: place) < room * metersPerPoint }
            if pins[index].isShown { shown.append(place) }
        }
        guard let bounds = Box(around: lines.lazy.flatMap(\.coordinates)) else { return nil }
        return Drawing(lines: lines, pins: pins, stroke: stroke, metersPerPoint: metersPerPoint, bounds: bounds)
    }

    /// A line as drawn; nil for one the map doesn't show now
    func line(_ id: String) -> Line? { lines.first { $0.id == id } }

    /// Where a line's stations are, whether it is drawn or not
    func places(ofLine id: String) -> [CLLocationCoordinate2D] {
        RailLines.line(id)?.stationIds.compactMap { Int($0).flatMap(coordinate(ofStation:)) } ?? []
    }

    /// The stations' marks. Each is across the lines that call there and no others, and when a card is about some
    /// lines, across those alone: a dot on the one line it is about. The stations of the other lines step back.
    /// None with the whole country on screen, where they would crowd the lines.
    func stationBars(hidden: Set<Int>, recedes: Bool, focusedOnly: Bool) -> [StationBar] {
        guard detail != .country else { return [] }
        let focus = focusedLines
        if focusedOnly, focus == nil { return [] }
        // Lanes farther apart than this have another line between them
        let gap = stroke.pitch * drawnMetersPerPoint * 1.5
        // Never quite no length, which the round ends make a dot
        let hair = 0.05 * drawnMetersPerPoint
        return pins.flatMap { pin -> [StationBar] in
            guard pin.isShown, !hidden.contains(pin.id), let mark = pin.mark else { return [] }
            var runs = mark.runs(of: focus, gap: gap)
            var isBack = recedes && focus == nil
            if focus != nil, runs.isEmpty {
                if focusedOnly { return [] }
                (runs, isBack) = (mark.runs(gap: gap), true)
            }
            return runs.map { run in
                StationBar(
                    id: "\(pin.drawId)/\(overlayStep)/\(Int(run.lowerBound.rounded()))/\(Int(run.upperBound.rounded()))",
                    span: [
                        mark.coordinate(across: run.lowerBound - hair).location,
                        mark.coordinate(across: run.upperBound + hair).location,
                    ],
                    isBack: isBack)
            }
        }
    }

    // MARK: Cards

    /// The card that led to the one that's up
    var previousCard: ServiceMapCard? { trail.last.flatMap { $0.to == card ? $0.from : nil } }

    /// Opens a card from a row of the one that's up
    func step(to next: ServiceMapCard) {
        guard let card, card != next else { return self.card = next }
        if trail.last?.to != card { trail = [] }
        trail.append((card, next))
        self.card = next
    }

    func stepBack() {
        guard let previous = previousCard else { return }
        trail.removeLast()
        card = previous
    }

    /// The lines calling at a station, in the catalogue's order
    func lines(at stationId: Int) -> [Line] { lines.filter { $0.stations.contains(stationId) } }

    func coordinate(ofStation id: Int) -> CLLocationCoordinate2D? { pins.first { $0.id == id }?.coordinate }

    // MARK: Status

    /// Keeps the status fresh while the map is up, from the one copy the status screens read too. A server without
    /// the route (production, until it ships) just leaves the map without disruptions.
    func followStatus(_ environment: AppEnvironment) async {
        for await state in await environment.observeServiceStatus() {
            status = state.data
            layStatus()
        }
    }

    /// Where the status shows on the lines as drawn now
    /// - Parameter drawnAgain: The lines themselves changed, or the part of them that is drawn, so everything over
    ///   them goes in again with them
    private func layStatus(drawnAgain: Bool = false) {
        if drawnAgain {
            window = visible.flatMap { visible in
                let around = Box(visible.insetBy(dx: -visible.width, dy: -visible.height))
                return bounds.map(around.contains) ?? true ? nil : around
            }
        }
        /// A line, or a stretch of one, as the map is given it
        func drawn(_ coordinates: [CLLocationCoordinate2D]) -> [[CLLocationCoordinate2D]] {
            window?.pieces(of: coordinates) ?? [coordinates]
        }
        var closures: [Closure] = []
        var badges: [Badge] = []
        /// What is closed on each line: pairs of stations, or all of it
        var closed: [String: (stretches: [(from: Int, to: Int)], whole: Bool)] = [:]
        for (index, closure) in (update?.closures ?? []).enumerated() {
            guard let line = line(closure.lineId), let from = Int(closure.section.fromStationId),
                let to = Int(closure.section.toStationId), let stretch = line.path.coordinates(from: from, to: to)
            else { continue }
            for (part, piece) in drawn(stretch.map(\.location)).enumerated() {
                closures.append(
                    Closure(id: "\(generation)/\(line.id)/\(update?.id ?? "")/\(index)/\(part)", lineId: line.id, coordinates: piece))
            }
            closed[line.id, default: ([], false)].stretches.append((from, to))
        }
        for lineStatus in update == nil ? status?.lines ?? [] : [] {
            guard let line = line(lineStatus.lineId) else { continue }
            var worstStretch: [CLLocationCoordinate2D]?
            for disruption in lineStatus.disruptions {
                let ends = disruption.section.flatMap { section -> (from: Int, to: Int)? in
                    guard let from = Int(section.fromStationId), let to = Int(section.toStationId) else { return nil }
                    return (from, to)
                }
                let stretch = ends.flatMap { line.path.coordinates(from: $0.from, to: $0.to)?.map(\.location) }
                if disruption.id == lineStatus.disruptions.first?.id { worstStretch = stretch }
                guard disruption.kind.stopsService else { continue }
                let id = "\(generation)/\(line.id)/\(disruption.id)"
                if let stretch, let ends {
                    for (index, piece) in drawn(stretch).enumerated() {
                        closures.append(Closure(id: "\(id)/\(index)", lineId: line.id, coordinates: piece))
                    }
                    closed[line.id, default: ([], false)].stretches.append(ends)
                } else if disruption.section == nil, lineStatus.level == .suspended {
                    for (index, piece) in drawn(line.coordinates).enumerated() {
                        closures.append(Closure(id: "\(id)/\(index)", lineId: line.id, coordinates: piece))
                    }
                    closed[line.id, default: ([], false)].whole = true
                }
            }
            guard lineStatus.level.isDisrupted else { continue }
            let marked = (worstStretch ?? line.coordinates).map(TrackCoordinate.init)
            if let middle = ServiceLines.middle(of: marked) {
                badges.append(Badge(id: line.id, coordinate: middle.location, level: lineStatus.level))
            }
        }
        if drawnAgain || closures.map(\.id) != self.closures.map(\.id) { overlayStep += 1 }
        self.closures = closures
        self.badges = badges
        layRouteBadges()
        running = lines.flatMap { line -> [Running] in
            let pieces: [[CLLocationCoordinate2D]] =
                switch closed[line.id] {
                case nil: [line.coordinates]
                case let closed? where closed.whole: []
                case let closed?: line.path.coordinates(outside: closed.stretches).map { $0.map(\.location) }
                }
            return pieces.flatMap(drawn).enumerated().map { index, piece in
                Running(id: "\(line.drawId)/\(overlayStep)/\(index)", line: line, coordinates: piece)
            }
        }
    }

    /// Shows a route without the rest of the network, or the network again
    func show(routeOnly scope: RouteScope?) {
        routeOnly = scope
        layRouteBadges()
    }

    /// The trouble in the route's way, as the list of trains warns of it: on the lines its trains run on, where they
    /// take the rider. A mark goes in the middle of the part of the way it is about.
    private func layRouteBadges() {
        guard let routeOnly, let status else { return routeBadges = [] }
        var found: [Badge] = []
        for leg in routeOnly.legs {
            for trouble in UserLines.disruptions(in: status, calls: leg.stops.map(String.init)) {
                let ids = trouble.disruption.section?.stationIds ?? []
                // The calls inside the trouble's stretch; all of them when it isn't about a stretch
                let inside = leg.stops.indices.filter { ids.contains(String(leg.stops[$0])) }
                let first = min(inside.first ?? 0, leg.stretches.count - 1)
                let last = max(inside.last ?? leg.stretches.count, first + 1)
                let way = leg.stretches[max(first, 0)..<min(last, leg.stretches.count)].flatMap { $0 }
                // Worst first, one to a line, and one where two lines' marks would be on top of each other
                guard let middle = ServiceLines.middle(of: way.map(TrackCoordinate.init))?.location,
                    !found.contains(where: {
                        $0.id == trouble.status.lineId
                            || MKMapPoint($0.coordinate).distance(to: MKMapPoint(middle)) < 100
                    })
                else { continue }
                found.append(Badge(id: trouble.status.lineId, coordinate: middle, level: trouble.disruption.level))
            }
        }
        routeBadges = found
    }

    // MARK: Touches

    /// A finger on the map, in the screen's coordinates: the map places a point of its own (`.local`) wrong by the
    /// width of its safe-area padding. Resting on a station for a moment picks it up; moving first is the map's own pan.
    func touchChanged(_ value: DragGesture.Value, proxy: MapProxy) {
        if touch == nil {
            touch = Touch()
            if let coordinate = proxy.convert(value.startLocation, from: .global),
                let station = station(near: coordinate, within: 24)
            {
                pickup = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled, let self, let touch = self.touch, !touch.moved else { return }
                    self.card = nil
                    self.dragFinger = touch.location
                    self.drag = StationDrag(originId: station)
                }
            }
        }
        touch?.location = value.location
        guard let drag else {
            if hypot(value.translation.width, value.translation.height) > 10 {
                touch?.moved = true
                pickup?.cancel()
            }
            return
        }
        dragFinger = value.location
        guard let finger = proxy.convert(value.location, from: .global) else { return }
        let target = station(near: finger, within: 30).flatMap { $0 == drag.originId ? nil : $0 }
        // Only a change of station is a change to the drag: everything that reads it is drawn again
        guard target != drag.targetId else { return }
        let carried = StationDrag(originId: drag.originId, targetId: target)
        self.drag = carried
        dragTracks = nil
        tracking?.cancel()
        guard let target else { return }
        // The way along the tracks, off the main thread: the line goes straight to the station until it is there
        let finest = metersPerPoint
        tracking = Task { [weak self] in
            let tracks = await Self.tracks(from: carried.originId, to: target, finest: finest)
            guard !Task.isCancelled, let self, self.drag == carried else { return }
            self.dragTracks = tracks
        }
    }

    /// The finger lifted: the trip a drag joined two stations into, or the place a tap opened a card about. A touch
    /// that never moved is a tap.
    func touchEnded(_ value: DragGesture.Value, proxy: MapProxy) -> Outcome? {
        defer { endTouch() }
        if let drag {
            if let target = drag.targetId { return .trip(originId: drag.originId, destinationId: target) }
            // Held a moment too long for a tap, but carried nowhere: a tap on the station all the same
            guard hypot(value.translation.width, value.translation.height) <= 10,
                let place = coordinate(ofStation: drag.originId)
            else { return nil }
            card = .station(drag.originId)
            return .opened(place)
        }
        if let touch, !touch.moved, Date.now.timeIntervalSince(touch.began) < 0.5,
            let coordinate = proxy.convert(value.location, from: .global)
        {
            return tap(at: coordinate).map(Outcome.opened)
        }
        return nil
    }

    /// The system took the touch away (a second finger, an alert)
    func endTouch() {
        pickup?.cancel()
        pickup = nil
        tracking?.cancel()
        tracking = nil
        touch = nil
        drag = nil
        dragFinger = nil
        dragTracks = nil
    }

    /// Opens the card for what's under a tap, and says where that is; closes the card over empty map
    private func tap(at coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D? {
        let place = MKMapPoint(coordinate)
        let badges = routeOnly == nil ? badges : badgesOverRoute
        if let badge = badges.min(by: { distance($0.coordinate, place) < distance($1.coordinate, place) }),
            distance(badge.coordinate, place) < 20 * metersPerPoint
        {
            tappedLines = [badge.id]
            card = .line(badge.id)
            return badge.coordinate
        }
        tappedLines = isAboutLines ? linesHit(at: coordinate) : []
        if isAboutLines, detail == .country, let line = tappedLines.first {
            card = .line(line)
            return coordinate
        }
        if let station = station(near: coordinate, within: 24) {
            card = .station(station)
            return self.coordinate(ofStation: station) ?? coordinate
        }
        if let line = lineHit(at: coordinate) {
            card = .line(line)
            return coordinate
        }
        card = nil
        return nil
    }

    /// The station nearest a place, within so many points of it on screen
    private func station(near coordinate: CLLocationCoordinate2D, within points: Double) -> Int? {
        let place = MKMapPoint(coordinate)
        // A station being carried may go to any other, the ones whose lines are still on their way included
        let pins = pins.filter { pin in routeOnly.map { $0.stops.contains(pin.id) } ?? (drag != nil || pin.mark != nil) }
        guard let nearest = pins.min(by: { distance($0.coordinate, place) < distance($1.coordinate, place) }),
            distance(nearest.coordinate, place) < points * metersPerPoint
        else { return nil }
        return nearest.id
    }

    /// The nearest line, with the ones a finger can't tell it from
    private func linesHit(at coordinate: CLLocationCoordinate2D) -> [String] {
        let place = TrackCoordinate(coordinate)
        let near = lines.map { (id: $0.id, distance: $0.path.distance(to: place)) }
            .filter { $0.distance < 22 * metersPerPoint }.sorted { $0.distance < $1.distance }
        guard let nearest = near.first?.distance else { return [] }
        return near.filter { $0.distance <= nearest + 10 * metersPerPoint }.map(\.id)
    }

    private func lineHit(at coordinate: CLLocationCoordinate2D) -> String? {
        let place = TrackCoordinate(coordinate)
        let focus = focusedLines ?? []
        let lines = routeOnly == nil ? lines : lines.filter { focus.contains($0.id) }
        let nearest = lines.map { (id: $0.id, distance: $0.path.distance(to: place)) }.min { $0.distance < $1.distance }
        guard let nearest, nearest.distance < 14 * metersPerPoint else { return nil }
        return nearest.id
    }

    private func distance(_ coordinate: CLLocationCoordinate2D, _ place: MKMapPoint) -> Double {
        MKMapPoint(coordinate).distance(to: place)
    }

    /// The way along the tracks between two stations, with no two points closer than `finest` meters (a point of the
    /// map: finer than that doesn't show); nil when the network doesn't join them
    @concurrent private static func tracks(from originId: Int, to targetId: Int, finest: Double) async
        -> [CLLocationCoordinate2D]?
    {
        guard let network = RailwayNetwork.current, let origin = network.trackCoordinate(ofStation: originId),
            let target = network.trackCoordinate(ofStation: targetId)
        else { return nil }
        let line = network.line(through: [(originId, origin), (targetId, target)]).map(\.location)
        guard line.count > 1 else { return nil }
        var thinned = [line[0]]
        var last = MKMapPoint(line[0])
        for coordinate in line.dropFirst().dropLast() {
            let point = MKMapPoint(coordinate)
            guard point.distance(to: last) >= finest else { continue }
            thinned.append(coordinate)
            last = point
        }
        thinned.append(line[line.count - 1])
        return thinned
    }
}

extension TrackCoordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    init(_ location: CLLocationCoordinate2D) {
        self.init(latitude: location.latitude, longitude: location.longitude)
    }
}

extension Color {
    /// "#RRGGBB", as the line catalogue writes its colours; gray for anything else. `shade` under 1 darkens it, and
    /// `mix` blends in that much of a grey: mid grey softens a colour without dimming the dark ones, a near white
    /// washes it out.
    init(hex: String, shade: Double = 1, mix: Double = 0, toward level: Double = 0.5) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else {
            self = .gray
            return
        }
        let parts = [16, 8, 0].map { Double((value >> $0) & 0xFF) / 255 }
        let toned = parts.map { ($0 + (level - $0) * mix) * shade }
        self.init(red: toned[0], green: toned[1], blue: toned[2])
    }
}
