import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

extension EnvironmentValues {
    /// A page of the service status stack in a sheet over the map, which shows its line: it needs no map of its own
    @Entry var isOverStatusMap = false
    /// The same in the card beside the unfolded Duo's map
    @Entry var isBesideStatusMap = false
    /// How much of the page is below the edge of the sheet over the map
    @Entry var heightBelowSheet: CGFloat = 0
    /// Where the sheet over the map is, for what it holds to draw it up
    @Entry var statusDetent: Binding<PresentationDetent>?
}

extension PresentationDetent {
    /// Half up over the status map: its sheet, and a station's card on it
    static var statusHalf: PresentationDetent { .fraction(0.5) }
    /// Out of the map's way, with no more than its name in view
    static var statusStrip: PresentationDetent { .fraction(StatusStrip.fraction) }
    /// The same with room for the switch at the foot of a route's stations
    static var statusStripWithSwitch: PresentationDetent { .custom(StatusStrip.WithSwitch.self) }

    var isStatusStrip: Bool { self == .statusStrip || self == .statusStripWithSwitch }
}

private enum StatusStrip {
    static let fraction = 0.2

    struct WithSwitch: CustomPresentationDetent {
        static func height(in context: Context) -> CGFloat? {
            context.maxDetentValue * fraction + RouteStationSwitch.room
        }
    }
}

/// The service status over a map, as Apple Maps has its cards: the map fills the screen, and the list of lines, a line
/// and a train are pages of one sheet over it that is drawn between three heights. The map is behind the whole stack, so
/// it stays while pages come and go, and goes to the line, the announced change or the station of the page that is open, or the
/// station whose card is.
struct ServiceStatusOverMap<Stack: View>: View {
    let path: [Route]
    /// The station whose card is open over the sheet
    let stationId: String?
    /// The station the open page is on, when that is of a route's two stations
    let pageStationId: String?
    /// A line tapped on the map
    let openLine: (String) -> Void
    @ViewBuilder let stack: Stack

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var status = QueryState<ServiceStatusSnapshot>(isFetching: true)
    @State private var detent = PresentationDetent.statusHalf
    /// Where the sheet was before it came down for the map to show a station or an announced change
    @State private var heights = StatusSheetHeights<Route, PresentationDetent>()
    /// The open announced change as it last was: one that is over or taken down stays while its page does
    @State private var update: ServiceUpdate?
    /// The open train as the status last had it: one that is over drops out of it while its page stays
    @State private var train: LineTrains.Entry?
    @State private var isShown = false
    @State private var sheet = SheetTracker()
    /// What the sheet covers half up, once it has been there: how much of a screen that is differs from one to another
    @State private var halfCovered: CGFloat?
    /// The screen under the status bar, about what the sheet has for its pages drawn up
    @State private var pageHeight: CGFloat = 0
    @State private var taps = 0

    /// The line whose page is open, or whose train's. Not the one an announced change was opened from: the map shows that.
    private var openLineId: String? {
        for route in path.reversed() {
            switch route {
            case .serviceLine(let lineId), .serviceLineTrain(let lineId, _):
                if let line = RailLines.lineInForce(lineId) { return line.id }
            case .serviceUpdate: return nil
            default: continue
            }
        }
        return nil
    }

    /// The train whose page is open, from the live status
    private var liveTrain: LineTrains.Entry? {
        guard case .serviceLineTrain(_, let number) = path.last, let openLineId else { return nil }
        return status.data?.line(openLineId)?.trainList.entries.first { $0.train.trainNumber == number }
    }

    /// The one to draw: never another page's
    private var openTrain: LineTrains.Entry? {
        guard case .serviceLineTrain(_, let number) = path.last else { return nil }
        return liveTrain ?? train.flatMap { $0.train.trainNumber == number ? $0 : nil }
    }

    /// The announced change whose page is open
    private func openUpdate(in snapshot: ServiceStatusSnapshot?) -> ServiceUpdate? {
        guard case .serviceUpdate(let id) = path.last else { return nil }
        return snapshot?.updates?.first { $0.id == id } ?? update.flatMap { $0.id == id ? $0 : nil }
    }

    private func select(_ lineIds: [String]) {
        // A train's line is not open: its page is. Nor is one under a station's card.
        let open: String? = if stationId == nil, case .serviceLine = path.last { openLineId } else { nil }
        guard let next = environment.lineToOpen(of: lineIds, open: open) else { return }
        taps += 1
        environment.telemetry.track("service_status_line_pressed", ["lineId": next, "source": "map"])
        // The sheet doesn't go back up over the map in use
        heights.forget()
        openLine(next)
    }

    /// What the clock of a folded Duo takes of a side
    private func sideInsets(of geometry: GeometryProxy) -> ServiceStatusMap.SideInsets {
        let (leading, trailing) = (geometry.safeAreaInsets.leading, geometry.safeAreaInsets.trailing)
        return layoutDirection == .leftToRight ? .init(left: leading, right: trailing) : .init(left: trailing, right: leading)
    }

    private var place: StatusSheetHeights<Route, PresentationDetent>.Place { .init(path: path, hasStation: stationId != nil) }

    private var strip: PresentationDetent { pageStationId == nil ? .statusStrip : .statusStripWithSwitch }

    private var isUpdateOpen: Bool { if case .serviceUpdate = path.last { true } else { false } }

    var body: some View {
        GeometryReader { geometry in
            let top = geometry.safeAreaInsets.top
            let height = geometry.size.height + top + geometry.safeAreaInsets.bottom
            let snapshot = status.bridged(by: environment.cachedServiceStatus).data
            let open = openUpdate(in: snapshot)
            let update = open.flatMap { $0.lines.isEmpty ? nil : $0 }
            ServiceStatusMap(
                lineIds: openLineId.map { [$0] } ?? update?.lines.map(\.id) ?? environment.userLineIds,
                train: openTrain, update: update, stationId: stationId ?? pageStationId ?? open?.loneStationId, status: snapshot,
                topInset: top, sideInsets: sideInsets(of: geometry), sheet: sheet, halfCovered: halfCovered ?? (height - top) / 2 + 10, onTap: select
            )
            .background(theme.colors.background)
            .ignoresSafeArea()
            .onChange(of: open, initial: true) { if let open { self.update = open } }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
        // The screen itself is put up without an animation (`Router.present`)
        .opacity(isShown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.25)) { isShown = true } }
        .presentationBackground(.clear)
        // With the map's fade, not in the unanimated presentation it would otherwise be part of
        .sheet(isPresented: $isShown) {
            stack
                .modifier(DrawnUpLayout(height: pageHeight))
                .tracksSheet(sheet)
                .environment(sheet)
                .environment(\.stationSheet, sheet)
                .environment(\.statusDetent, $detent)
                .environment(\.isOverStatusMap, true)
                // A presented controller takes its layout direction from UIKit, not the presenter's environment
                .appLanguage(environment.language)
                .preferredColorScheme(colorScheme)
                // With the one it is at, which the page that is opening may not have
                .presentationDetents([strip, .statusHalf, .large, detent], selection: $detent)
                .presentationDragIndicator(.visible)
                // Plain glass lets the map's colours and lines through, under text to be read
                .presentationBackground {
                    Color.clear.glassEffect(.regular.tint(theme.colors.background.color.opacity(0.8)), in: .rect)
                }
                .presentationBackgroundInteraction(.enabled(upThrough: .statusHalf))
                .interactiveDismissDisabled()
        }
        .haptic(.impactLight, trigger: taps)
        // Behind a station's card it is pushed back a little
        .onChange(of: sheet.resting) { if detent == .statusHalf, stationId == nil { halfCovered = sheet.resting } }
        // Out from behind it, for the card to be drawn down off the map
        .onChange(of: sheet.card?.isUp == true) { _, isUp in if isUp, stationId != nil { detent = strip } }
        .onChange(of: liveTrain, initial: true) { if let liveTrain { train = liveTrain } }
        .onChange(of: place) { old, new in
            let opensPage = new.path != old.path
            // A page to read or set things on needs more than the strip, where the sheet also is behind a station's card, and is as
            // high as the card it is opened from
            let height: PresentationDetent =
                if opensPage, old.hasStation, sheet.isCardUp { .large } else if opensPage || old.hasStation, detent.isStatusStrip { .statusHalf } else { detent }
            detent = heights.move(from: old, to: new, isOnMap: isUpdateOpen, height: height, lowered: .statusHalf) ?? height
        }
        .task {
            for await state in await environment.observeServiceStatus() {
                status = state
                environment.cachedServiceStatus = state
            }
        }
    }
}

/// Lays a sheet's pages out as tall as it gets, wherever it is; they keep clear of what is below its edge (`aboveSheetEdge`).
/// The sheet goes up and down as pages come and go, and UIKit has a page keep the height it came in with until it is there:
/// laid out for the sheet half up, a page come back to would be cut off there, and its rest pop in once the sheet is up.
private struct DrawnUpLayout: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        GeometryReader { sheet in
            let height = max(height, sheet.size.height)
            content
                // A page has the screen's own inset at its foot, also there
                .environment(\.heightBelowSheet, max(0, height - sheet.size.height - sheet.safeAreaInsets.bottom))
                .frame(height: height, alignment: .top)
        }
    }
}

extension View {
    /// Put on each page of a stack: what it scrolls ends, and what it has at its foot is, above the sheet's edge
    func aboveSheetEdge() -> some View { modifier(AboveSheetEdge()) }
}

private struct AboveSheetEdge: ViewModifier {
    @Environment(\.heightBelowSheet) private var heightBelowSheet

    func body(content: Content) -> some View { content.safeAreaPadding(.bottom, heightBelowSheet) }
}

/// The rider's lines in their colours, side by side where they share a track, over the rest of the network in grey;
/// without any of their own, every line.
struct ServiceStatusMap: View {
    /// The lines in front; empty for the whole network
    let lineIds: [String]
    /// The one train to show of the line in front: its route, in grey where it doesn't run
    var train: LineTrains.Entry?
    /// The announced change the lines in front are those of, drawn as they run while it lasts: cut where it cuts them,
    /// with the stations it closes
    var update: ServiceUpdate?
    /// The station the map is on, ringed and named, rather than on all of the lines
    var stationId: String?
    let status: ServiceStatusSnapshot?
    /// What covers the map: the lines are framed in the rest of it, and stay in it as the sheet is drawn up and down
    let topInset: CGFloat
    /// The same for a station's halls, whose entrances could be under it
    let sideInsets: SideInsets
    let sheet: SheetTracker
    /// About what the sheet covers half up, where it opens. Drawn up farther it counts as that: the map behind it is
    /// seen again once it comes down.
    let halfCovered: CGFloat
    /// The lines under a finger, the nearest first
    let onTap: ([String]) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = MapCameraPosition.automatic
    @State private var picture: Picture?
    /// What the camera was last put to show
    @State private var framed: Framing?
    /// The camera is on its way to other lines, and leaves the sheet be until it is there
    @State private var flight: Flight?
    @State private var camera = Camera()
    @State private var modelCamera = StationModelCamera()
    /// The zoom the lines are laid out for, in thirds of an octave, once the rider has changed it
    @State private var zoomStep: Int?

    struct SideInsets: Hashable {
        var left: CGFloat = 0
        var right: CGFloat = 0
    }

    fileprivate struct Track: Sendable {
        let id: String
        let whole: [CLLocationCoordinate2D]
        /// Where trains run on it
        let running: [[CLLocationCoordinate2D]]
        let ends: [End]
        /// Where the train runs through without calling
        let passed: [End]
        /// The station the map is on, when the line has it
        let focus: End?
        /// One up each time the line is laid out anew for other lines in front, another station or another zoom
        var version = 0

        /// Of the line as it is laid out: the map draws another layout as another line, and the two fade over
        var key: String { "\(id)#\(version)" }

        func isLaidOut(as other: Track) -> Bool {
            func isSame(_ a: [CLLocationCoordinate2D], _ b: [CLLocationCoordinate2D]) -> Bool {
                a.elementsEqual(b) { $0.latitude == $1.latitude && $0.longitude == $1.longitude }
            }
            return isSame(whole, other.whole) && running.elementsEqual(other.running, by: isSame)
        }
    }

    /// A line behind the ones in front
    fileprivate struct Backdrop: Identifiable, Sendable {
        let id: String
        let whole: [CLLocationCoordinate2D]
    }

    fileprivate struct End: Sendable {
        let stationId: String
        let coordinate: CLLocationCoordinate2D
        let isRunning: Bool
    }

    fileprivate struct Drawing: Sendable {
        let network: [Backdrop]
        var tracks: [Track]
        /// What the map is on: what the lines span, or a station
        let bounds: MKMapRect
        let minSpan: Double
        /// The station's buildings, when it is one that has a model
        let model: StationModel?
        let lineWidth: CGFloat
    }

    private struct Picture {
        let drawing: Drawing
        let endpoints: [MapEndpoint]
        /// The picture before the lines in front or the station last changed: what is no longer there fades out
        let before: Before?
        /// One up each time they change
        let fadeStep: Double
    }

    private struct Before {
        let tracks: [Track]
        let endpoints: [MapEndpoint]
        let lineWidth: CGFloat
    }

    /// Where the camera is, also on its way: not observed, or the map would be drawn anew with its every move
    private final class Camera {
        /// How much of the world the map shows
        var width: Double?
    }

    /// What there is to draw of a line, by its stations
    fileprivate struct Shown: Hashable, Sendable {
        /// All of it, or as far as the train goes
        let route: [String]
        /// Where trains run, or the train does without passing stations it was due at
        let running: [[String]]
        /// The stations ringed and named
        let ends: [String]
        /// The ones the train runs through without calling, though it was due there
        var passed: [String] = []
        /// The stretches an announced change closes, as the map is framed on them, and the stations it does
        var cuts: [[String]] = []
        var closed: Set<String> = []
    }

    /// Israel's rail network bounds (Nahariya to Dimona) so MapKit mounts immediately on a cold open
    private static var israelBounds: MKMapRect {
        let nw = MKMapPoint(CLLocationCoordinate2D(latitude: 33.1, longitude: 34.35))
        let se = MKMapPoint(CLLocationCoordinate2D(latitude: 30.8, longitude: 35.55))
        return MKMapRect(x: min(nw.x, se.x), y: min(nw.y, se.y), width: abs(se.x - nw.x), height: abs(se.y - nw.y))
    }

    init(
        lineIds: [String], train: LineTrains.Entry? = nil, update: ServiceUpdate? = nil, stationId: String? = nil,
        status: ServiceStatusSnapshot?,
        topInset: CGFloat, sideInsets: SideInsets = .init(), sheet: SheetTracker, halfCovered: CGFloat, onTap: @escaping ([String]) -> Void
    ) {
        self.lineIds = lineIds
        self.train = train
        self.update = update
        self.stationId = stationId
        self.status = status
        self.topInset = topInset
        self.sideInsets = sideInsets
        self.sheet = sheet
        self.halfCovered = halfCovered
        self.onTap = onTap
        let cached = train == nil && update == nil
            ? ServiceStatusMapCache.shared.latest(lineIds: lineIds, stationId: stationId, generatedAt: status?.generatedAt)
            : nil
        _picture = State(
            initialValue: cached.map { Picture(drawing: $0.drawing, endpoints: $0.endpoints, before: nil, fadeStep: 0) })
        _position = State(
            initialValue: cached.map { $0.goal.position(covered: halfCovered, in: $0.framing.size) } ?? .rect(Self.israelBounds))
        _framed = State(initialValue: cached?.framing)
    }

    /// What the map is put to show
    fileprivate enum Goal {
        /// The lines or a station's surroundings, from straight above, with room at the map's foot for the sheet
        case flat(MKMapRect)
        /// A station's halls
        case halls(StationHallsView)

        /// - Parameter covered: the room at the foot of the map
        func position(covered: CGFloat, in size: CGSize) -> MapCameraPosition {
            switch self {
            case .flat(let region): .rect(region)
            case .halls(let view): .camera(view.camera(clear: CGRect(x: 0, y: 0, width: size.width, height: size.height - covered)))
            }
        }

        /// The same view of the map, with `room` at its foot rather than `covered`
        func with(room: CGFloat, insteadOf covered: CGFloat, in height: CGFloat?) -> Goal {
            guard case .flat(let region) = self else { return self }
            return .flat(region.with(room: room, insteadOf: covered, in: height))
        }

        func isAbout(_ other: Goal) -> Bool {
            switch (self, other) {
            case (.flat(let region), .flat(let other)): region.isAbout(other)
            case (.halls(let view), .halls(let other)): view.isAbout(other)
            default: false
            }
        }

        /// The map is there
        func isReached(by context: MapCameraUpdateContext, covered: CGFloat, in size: CGSize) -> Bool {
            switch self {
            case .flat(let region): context.camera.pitch < 1 && context.rect.isAbout(region)
            case .halls(let view):
                context.camera.isAbout(view.camera(clear: CGRect(x: 0, y: 0, width: size.width, height: size.height - covered)))
            }
        }
    }

    private struct Flight: Equatable {
        let id = UUID()
        /// What it goes to, with `room` at the map's foot
        let goal: Goal
        /// The room the map keeps for the sheet until it is there: MapKit cuts a flight short when that changes
        let room: CGFloat
        /// The lines to show once it is there, when that isn't at once
        var arriving: Picture?

        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }

    fileprivate struct Framing: Hashable {
        let routes: [String: [String]]
        let update: ServiceUpdate.MapFocus?
        let stationId: String?
        let size: CGSize
        let sideInsets: SideInsets
    }

    fileprivate struct Key: Hashable {
        let framing: Framing
        let shown: [String: Shown]
        let language: AppLanguage
        let catalogue: Int
        let zoomStep: Int?
    }

    var body: some View {
        GeometryReader { geometry in
            MapReader { proxy in
                CrossFade(step: picture?.fadeStep ?? 0) { map(picture, fade: $0, on: proxy) }
                    .onTapGesture { point in
                        if let drawing = picture?.drawing { onTap(lines(at: point, of: drawing, on: proxy)) }
                    }
            }
            .task(id: key(size: geometry.size)) { await draw(in: geometry.size) }
            .task(id: flight) {
                // The map doesn't tell of its arrival where it already was, or once the sheet leaves it other room
                guard let flight, (try? await Task.sleep(for: .seconds(modelCamera.isUnderway ? 3 : 1.5))) != nil, flight == self.flight else { return }
                land()
            }
        }
        .readsEntrances(of: stationId, for: modelCamera)
        .accessibilityHidden(true)
    }

    /// - Parameter fade: how far the lines that came in front have faded in, and the ones that left it out
    private func map(_ picture: Picture?, fade: Double, on proxy: MapProxy) -> some View {
        let isDark = colorScheme == .dark
        let grey = Color.closedTrack(isDark: isDark)
        let drawing = picture?.drawing
        let before = fade < 1 ? picture?.before : nil
        let current = drawing?.tracks ?? []
        let previous = before?.tracks ?? []
        let (currentIds, previousIds) = (Set(current.map(\.id)), Set(previous.map(\.id)))
        let (currentKeys, previousKeys) = (Set(current.map(\.key)), Set(previous.map(\.key)))
        // In one list with the ones that stay, for the map to keep what it has of them and only change its colour
        let tracks = previous.filter { !currentKeys.contains($0.key) } + current
        func opacity(_ track: Track) -> Double {
            guard before != nil else { return 1 }
            guard currentKeys.contains(track.key) else {
                // Laid out anew it stays until that is drawn, or the line would be gone for a moment
                return currentIds.contains(track.id) ? min(1, (1 - fade) * 4) : 1 - fade
            }
            if previousKeys.contains(track.key) { return 1 }
            return previousIds.contains(track.id) ? min(1, fade * 2) : fade
        }
        func width(_ track: Track) -> CGFloat {
            guard let width = drawing?.lineWidth else { return 0 }
            guard let before, previousIds.contains(track.id) else { return width }
            return currentIds.contains(track.id) ? before.lineWidth + (width - before.lineWidth) * fade : before.lineWidth
        }
        func stroke(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
        return Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(drawing?.network ?? []) { line in
                MapPolyline(coordinates: line.whole)
                    .stroke(
                        Color(white: isDark ? 0.38 : 0.78).opacity(previousIds.contains(line.id) ? fade : 1),
                        style: stroke(1))
                    .mapOverlayLevel(level: .aboveRoads)
            }
            // Under every line, though it only shows where a part of it is closed: the map puts what's added later on
            // top, where the grey of a closure that comes with the status would cover the lines
            ForEach(tracks, id: \.key) { track in
                MapPolyline(coordinates: track.whole)
                    .stroke(grey.opacity(opacity(track)), style: stroke(width(track) - 0.4))
                    .mapOverlayLevel(level: .aboveRoads)
            }
            ForEach(tracks, id: \.key) { track in
                ForEach(Array(track.running.enumerated()), id: \.offset) { _, run in
                    MapPolyline(coordinates: run)
                        .stroke(
                            (RailLines.line(track.id)?.fill.color ?? grey).opacity(opacity(track)),
                            style: stroke(width(track)))
                        .mapOverlayLevel(level: .aboveRoads)
                }
            }
            MapEndpointsLayer(
                endpoints: picture.map { endpoints(of: $0, before: before, fade: fade) } ?? [], isDark: isDark,
                camera: modelCamera)
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {}
        // Keeps Apple's credit over the sheet
        .safeAreaInset(edge: .bottom, spacing: 0) { SheetRoom(sheet: sheet, halfCovered: halfCovered, held: flight?.room, onChange: follow) }
        .onMapCameraChange(frequency: .continuous) { context in
            camera.width = context.rect.width
            modelCamera.moved(to: context.camera, proxy: proxy)
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            camera.width = context.rect.width
            // Also told of where a flight to somewhere else was cut short
            if let flight,
                position.positionedByUser || flight.goal.isReached(by: context, covered: flight.room, in: framed?.size ?? .zero)
            {
                land()
            }
            // The lanes are laid out on the ground: another zoom needs them closer together or farther apart
            guard position.positionedByUser, let size = framed?.size, size.width > 0 else { return }
            let perMeter = MKMapPointsPerMeterAtLatitude(context.region.center.latitude)
            // Tilted, what it shows is wider at the top than where the lines are
            let metersPerPoint =
                context.camera.pitch > 1
                ? context.camera.distance / TiltedView.focalLength(height: size.height) : context.rect.width / size.width / perMeter
            zoomStep = Int((log2(metersPerPoint) * 3).rounded())
        }
    }

    /// The ends of the lines in front, and those of the ones on their way out
    private func endpoints(of picture: Picture, before: Before?, fade: Double) -> [MapEndpoint] {
        guard let before else { return picture.endpoints }
        func faded(_ endpoints: [MapEndpoint], without others: [MapEndpoint], to opacity: Double) -> [MapEndpoint] {
            let ids = Set(others.map(\.id))
            return endpoints.filter { !ids.contains($0.id) }.map { endpoint in
                var endpoint = endpoint
                endpoint.opacity = opacity
                return endpoint
            }
        }
        let staying = picture.endpoints.compactMap { endpoint in
            before.endpoints.first { $0.id == endpoint.id }.map { endpoint.coming(from: $0, progress: fade) }
        }
        return faded(before.endpoints, without: picture.endpoints, to: 1 - fade)
            + staying
            + faded(picture.endpoints, without: before.endpoints, to: fade)
    }

    // MARK: Taps

    /// The lines a finger could mean, the nearest first: those in front, or the ones behind them where none of those is
    private func lines(at point: CGPoint, of drawing: Drawing, on proxy: MapProxy) -> [String] {
        guard let place = proxy.convert(point, from: .local).map(MKMapPoint.init),
            let beside = proxy.convert(CGPoint(x: point.x + 20, y: point.y), from: .local).map(MKMapPoint.init)
        else { return [] }
        /// Map points to a point on screen
        let scale = place.distanceOnMap(to: beside) / 20
        func near(_ lines: [(id: String, path: [CLLocationCoordinate2D])]) -> [(id: String, distance: Double)] {
            lines.map { (id: $0.id, distance: place.distanceOnMap(toPath: $0.path) / scale) }
                .filter { $0.distance < 22 }.sorted { $0.distance < $1.distance }
        }
        let front = near(drawing.tracks.map { (id: $0.id, path: $0.whole) })
        let behind = near(drawing.network.map { (id: $0.id, path: $0.whole) })
        guard let nearest = (front + behind).min(by: { $0.distance < $1.distance })?.distance else { return [] }
        // With the ones it can't be told from, a few lanes over
        return (front + behind).filter { $0.distance <= nearest + 10 || $0.id == front.first?.id }.map(\.id)
    }

    // MARK: Camera

    /// The height the sheet covers, as far as the map is concerned
    private var covered: CGFloat { sheet.covered(upTo: halfCovered) }

    /// The lines, or the station's halls, in the room the sheet leaves
    private func goal(of drawing: Drawing, in size: CGSize, covered: CGFloat) -> Goal? {
        let room = CGRect(
            x: sideInsets.left, y: topInset, width: size.width - sideInsets.left - sideInsets.right, height: size.height - covered - topInset)
        if let halls = StationHallsView(of: drawing.model, in: room, of: size, language: language) { return .halls(halls) }
        return StillMapFrame(
            fitting: drawing.bounds, in: CGSize(width: size.width, height: size.height - covered), topInset: topInset,
            minSpan: drawing.minSpan
        ).map { .flat($0.region) }
    }

    /// Where the lines are in the room the sheet leaves now, unless the rider moved the map
    private var goalOverSheet: Goal? {
        guard let picture, let framed, !position.positionedByUser else { return nil }
        return goal(of: picture.drawing, in: framed.size, covered: covered)
    }

    /// The sheet moved: the lines grow and shrink with the room over it
    private func follow() {
        guard flight == nil, let framed, let goal = goalOverSheet else { return }
        position = goal.position(covered: covered, in: framed.size)
    }

    /// MapKit takes about a second to fly, whatever the animation says, and SwiftUI has it for done at once. The position
    /// set again meanwhile, even to the same place, would cut the flight short with a jump to its end.
    /// - Parameter covered: what the sheet covers of the map as `goal` has it
    private func fly(to goal: Goal, covered: CGFloat, arriving: Picture? = nil) {
        guard let framed else { return }
        let room = flight?.room ?? self.covered
        let goal = goal.with(room: room, insteadOf: covered, in: framed.size.height)
        flight = Flight(goal: goal, room: room, arriving: arriving)
        modelCamera.send(to: goal.position(covered: room, in: framed.size)) { next, isFirst in
            guard isFirst || !position.positionedByUser else { return }
            withAnimation(.smooth) { position = next }
        }
    }

    /// The flight is over: on to where the sheet came to rest meanwhile
    private func land() {
        // Stopped by the rider, the map has the lines laid out for where it is first (`draw`)
        guard let flight, flight.arriving == nil || !position.positionedByUser else { return }
        if let arriving = flight.arriving { fade(to: arriving) }
        if let framed, let goal = goalOverSheet {
            guard goal.with(room: flight.room, insteadOf: covered, in: framed.size.height).isAbout(flight.goal) else {
                return fly(to: goal, covered: covered)
            }
            position = goal.position(covered: covered, in: framed.size)
        }
        self.flight = nil
    }

    // MARK: Drawing

    /// The picture and its fade at once: between the two, the ones on their way out would be gone for a frame
    private func fade(to next: Picture) { withAnimation(.easeOut(duration: 0.35)) { picture = next } }

    private var shown: [String: Shown] {
        let lines = lineIds.isEmpty ? RailLines.all : lineIds.compactMap(RailLines.line)
        return Dictionary(lines.map { ($0.id, shown(of: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    private func shown(of line: RailLine) -> Shown {
        func ends(_ ids: [String]) -> [String] { [ids.first, ids.last].compactMap(\.self) }
        if let train {
            let (route, running) = (train.route(on: line), train.runningSegments(on: line))
            let calling = train.callingSegments(on: line)
            // A lone stop amid stations it passes has no track in the line's colour to show it
            let lone = calling.filter { $0.count == 1 }.flatMap(\.self)
            return Shown(
                route: route, running: calling, ends: running.isEmpty ? ends(route) : running.flatMap(ends) + lone,
                passed: train.passedStops(on: line))
        }
        if let update {
            return Shown(
                route: line.stationIds, running: update.runningSegments(on: line), ends: update.markedStations(on: line),
                cuts: update.focusStretches(on: line),
                closed: Set(update.closedStationIds).intersection(line.stationIds))
        }
        return Shown(
            route: line.stationIds, running: status?.line(line.id)?.runningSegments(on: line) ?? [line.stationIds],
            ends: ends(line.stationIds))
    }

    private func framing(size: CGSize) -> Framing {
        Framing(routes: shown.mapValues(\.route), update: update?.mapFocus, stationId: stationId, size: size, sideInsets: sideInsets)
    }

    private func key(size: CGSize) -> Key {
        Key(
            framing: framing(size: size), shown: shown, language: language, catalogue: environment.catalogueRevision,
            zoomStep: zoomStep)
    }

    private func draw(in size: CGSize) async {
        let currentKey = key(size: size)
        let framing = currentKey.framing
        let isOther =
            framed.map {
                $0.routes != framing.routes || $0.update != framing.update || $0.stationId != framing.stationId
            } ?? true
        let moves = isOther || (framed != framing && !position.positionedByUser)
        let zoom = moves ? nil : zoomStep.map { pow(2, Double($0) / 3) }
        let visible = CGSize(width: size.width, height: size.height - halfCovered)
        let station = framing.stationId.flatMap { environment.stations[$0] }
        guard size.width >= 150, visible.height > topInset else { return }

        var drawing: Drawing
        let labelledEndpoints: [MapEndpoint]
        if train == nil, update == nil, let cached = ServiceStatusMapCache.shared.exact(for: currentKey) {
            drawing = cached.drawing
            labelledEndpoints = cached.endpoints
        } else {
            guard
                let (computed, frame) = await Self.drawing(
                    currentKey.shown, station: station, showsNetwork: !lineIds.isEmpty, size: visible,
                    topInset: topInset, metersPerPoint: zoom),
                !Task.isCancelled
            else { return }
            drawing = computed
            labelledEndpoints = frame.labelled(
                Self.endpoints(of: computed.tracks, lineIds: lineIds, station: station, language: language),
                clearOf: computed.tracks.map(\.whole), top: topInset)
            if train == nil, update == nil, let goal = goal(of: computed, in: size, covered: halfCovered) {
                ServiceStatusMapCache.shared.store(
                    ServiceStatusMapCache.Entry(
                        key: currentKey, lineIds: lineIds, stationId: stationId, generatedAt: status?.generatedAt, framing: framing,
                        drawing: computed, endpoints: labelledEndpoints, goal: goal))
            }
        }
        let isFirst = picture == nil
        // Another page brings the sheet back up to half
        let room = isOther ? halfCovered : covered
        let goal = moves ? goal(of: drawing, in: size, covered: room) : nil
        // From up close the lines stay as they are until the map is there: lanes for a whole country are far off the track
        // up close, and MapKit is late to draw new lines while it zooms out, which leaves it without any
        let isFarther = if case .flat(let region) = goal, let width = camera.width { region.width > width * 3 } else { false }
        let waits = isFarther && !isFirst && !reduceMotion
        // Only news of the lines the map is on its way to
        let isArriving = !moves && flight?.arriving != nil
        let fades =
            waits || isArriving || picture.map {
                Set($0.drawing.tracks.map(\.id)) != Set(drawing.tracks.map(\.id)) || framed?.stationId != framing.stationId
                    || framed?.update != framing.update
            } ?? false
        for index in drawing.tracks.indices {
            guard let shown = picture?.drawing.tracks.first(where: { $0.id == drawing.tracks[index].id }) else { continue }
            drawing.tracks[index].version = shown.version + (fades && !drawing.tracks[index].isLaidOut(as: shown) ? 1 : 0)
        }
        let next = Picture(
            drawing: drawing,
            endpoints: labelledEndpoints,
            before: fades
                ? picture.map {
                    Before(tracks: $0.drawing.tracks, endpoints: $0.endpoints, lineWidth: $0.drawing.lineWidth)
                } : picture?.before,
            fadeStep: (picture?.fadeStep ?? 0) + (fades ? 1 : 0))
        if isArriving, !position.positionedByUser {
            flight?.arriving = next
            return
        }
        if isArriving { flight = nil }
        if !waits { if fades { fade(to: next) } else { picture = next } }
        guard moves else { return }
        framed = framing
        zoomStep = nil
        guard let goal else { return }
        if isFirst || reduceMotion {
            flight = nil
            position = goal.position(covered: room, in: size)
        } else {
            fly(to: goal, covered: room, arriving: waits ? next : nil)
        }
    }

    /// The ends of the lines and the station the map is on, one for a station where several end
    fileprivate static func endpoints(
        of tracks: [Track], lineIds: [String], station: Station?, language: AppLanguage
    ) -> [MapEndpoint] {
        guard let stations = try? Stations.current.get() else { return [] }
        var found: [MapEndpoint] = []
        for track in tracks {
            // Nothing marks the station twice: it may be an end, or one the train passes
            let passed = Set(track.passed.map(\.stationId))
            let focus = track.focus.flatMap { passed.contains($0.stationId) ? nil : $0 }
            // Every line's ends would crowd the map, which has the cities' names on it already
            let ends = lineIds.isEmpty ? [] : track.ends.filter { $0.stationId != focus?.stationId }
            for end in [focus].compactMap(\.self) + ends {
                if let index = found.firstIndex(where: { $0.id == end.stationId }) {
                    if end.isRunning { found[index].ring = .shared }
                } else if let name = stations[end.stationId]?.shortName(in: language) {
                    let color = RailLines.line(track.id)?.fill.color
                    found.append(
                        MapEndpoint(
                            id: end.stationId, text: name, coordinate: end.coordinate,
                            ring: end.isRunning ? color.map(MapEndpoint.Ring.line) ?? .shared : .closed))
                }
            }
        }
        // After the ends, which choose the places of their names first
        for stop in tracks.flatMap(\.passed) where !found.contains(where: { $0.id == stop.stationId }) {
            guard let name = stations[stop.stationId]?.shortName(in: language) else { continue }
            found.append(MapEndpoint(id: stop.stationId, text: name, coordinate: stop.coordinate, ring: .passed))
        }
        // On none of the lines in front
        if let station, !found.contains(where: { $0.id == station.id }) {
            found.append(
                MapEndpoint(
                    id: station.id, text: station.shortName(in: language),
                    coordinate: CLLocationCoordinate2D(latitude: station.lat, longitude: station.lon), ring: .shared))
        }
        for index in found.indices where found[index].id == station?.id { found[index].isFocused = true }
        return found
    }

    /// The lines along their tracks, laid out side by side for the zoom, or the one that fits them all or the station
    @concurrent fileprivate static func drawing(
        _ shown: [String: Shown], station: Station?, showsNetwork: Bool, size: CGSize, topInset: CGFloat, metersPerPoint: Double?
    ) async -> (Drawing, StillMapFrame)? {
        guard let source = ServiceLines.current else { return nil }
        // On the track itself, one over the other: about the zoom of a country on a phone
        let centred = source.paths(metersPerPoint: 500, laneWidth: 0)
        /// The line between the first and the last of some of its stations
        func stretch(_ ids: [String], of path: ServiceLines.Path) -> [CLLocationCoordinate2D] {
            guard let from = ids.first.flatMap(Int.init), let to = ids.last.flatMap(Int.init) else { return [] }
            return (path.coordinates(from: from, to: to) ?? []).map(\.location)
        }
        // Of an announced change that closes something, that part: whole lines would leave it a speck
        let closed = centred.flatMap { path -> [CLLocationCoordinate2D] in
            guard let shown = shown[path.id] else { return [] }
            let stations = shown.closed.compactMap { Int($0).flatMap(path.coordinate(ofStation:))?.location }
            return shown.cuts.flatMap { stretch($0, of: path) } + stations
        }
        let routes = closed.isEmpty
            ? centred.flatMap { path in shown[path.id].map { stretch($0.route, of: path) } ?? [] } : closed
        let place = station.map { [CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)] }
        let model = station.flatMap { StationModel[$0.id] }
        let minSpan = model == nil ? StillMapFrame.minSpanMetres : 0
        guard
            let bounds = model?.surroundings ?? MKMapRect(around: place ?? routes),
            let frame = StillMapFrame(fitting: bounds, in: size, topInset: topInset, minSpan: minSpan)
        else { return nil }
        // As the Duo's map draws them: fine with the country on screen, broader up close, a sliver of map between two.
        // A little bolder, for the few lines this map is about, and more so for one alone; with every line up they
        // overlap instead, or the ribbon through Tel Aviv would be wider than the city.
        // The lines take up to half as much room again with the sheet down. They are laid out for the middle of that and
        // stay so: laid out anew they would flicker as the sheet moves.
        let zoom = metersPerPoint ?? frame.metersPerPoint / 1.2
        let isCrowded = shown.count > 5
        let bolder = isCrowded ? 0.4 : shown.count == 1 ? 1.8 : 0.8
        let lineWidth = ServiceMapModel.Stroke(metersPerPoint: zoom).width + bolder
        let paths = source.only(Set(shown.keys))
            .paths(metersPerPoint: zoom, laneWidth: isCrowded ? lineWidth * 0.8 : lineWidth + 0.4)
        let tracks = paths.compactMap { path -> Track? in
            guard let shown = shown[path.id] else { return nil }
            // A train and its replacement may end and start at one station
            var seen = Set<String>()
            func mark(_ id: String) -> End? {
                Int(id).flatMap(path.coordinate(ofStation:)).map { coordinate in
                    End(
                        stationId: id, coordinate: coordinate.location,
                        isRunning: !shown.closed.contains(id) && shown.running.contains { $0.contains(id) })
                }
            }
            func marks(_ ids: [String]) -> [End] { ids.filter { seen.insert($0).inserted }.compactMap(mark) }
            let ends = marks(shown.ends)
            return Track(
                id: path.id, whole: stretch(shown.route, of: path),
                running: shown.running.map { stretch($0, of: path) }.filter { $0.count > 1 }, ends: ends,
                passed: marks(shown.passed), focus: station.flatMap { shown.route.contains($0.id) ? mark($0.id) : nil })
        }
        let network = showsNetwork ? centred.filter { shown[$0.id] == nil }.map { Backdrop(id: $0.id, whole: $0.coordinates.map(\.location)) } : []
        return (Drawing(network: network, tracks: tracks, bounds: frame.bounds, minSpan: minSpan, model: model, lineWidth: lineWidth), frame)
    }
}

/// Draws its content anew along an animation each time the step goes up, from 0 to 1
private struct CrossFade<Content: View>: View, @MainActor Animatable {
    let step: Double
    var animatableData: Double
    let content: (Double) -> Content

    init(step: Double, @ViewBuilder content: @escaping (Double) -> Content) {
        self.step = step
        animatableData = step
        self.content = content
    }

    var body: some View { content(min(1, max(0, 1 - (step - animatableData)))) }
}

/// The room the sheet takes at the foot of the map. A view of its own, for the sheet's every move to be news to it and
/// not to the map with all its lines.
private struct SheetRoom: View {
    let sheet: SheetTracker
    let halfCovered: CGFloat
    /// In place of what the sheet takes
    let held: CGFloat?
    let onChange: () -> Void

    var body: some View {
        let covered = sheet.covered(upTo: halfCovered)
        Color.clear
            .frame(height: held ?? covered)
            .allowsHitTesting(false)
            .onChange(of: covered) { onChange() }
    }
}

extension SheetTracker {
    /// The height the sheet, and a card over it, covers as far as the map is concerned: half the screen until it is up, and at most
    fileprivate func covered(upTo half: CGFloat) -> CGFloat {
        isUp ? min(max(covered, card?.covered ?? 0, half * 0.3), half) : half
    }
}

extension MKMapRect {
    /// The same view of a map `height` points high, as far down as leaves it `room` at its foot rather than `covered`
    fileprivate func with(room: CGFloat, insteadOf covered: CGFloat, in height: CGFloat?) -> MKMapRect {
        guard let height, height > covered else { return self }
        return MKMapRect(x: minX, y: minY, width: width, height: self.height * (height - room) / (height - covered))
    }

    /// The same to the eye: no more than a few points off on a phone's screen
    fileprivate func isAbout(_ other: MKMapRect) -> Bool {
        let slack = other.width / 100
        return abs(width - other.width) < slack && abs(midX - other.midX) < slack && abs(midY - other.midY) < slack
    }
}

extension MKMapPoint {
    fileprivate func distanceOnMap(to other: MKMapPoint) -> Double { hypot(x - other.x, y - other.y) }

    /// To the nearest place on a path, in map points
    fileprivate func distanceOnMap(toPath path: [CLLocationCoordinate2D]) -> Double {
        let points = path.map(MKMapPoint.init)
        return zip(points, points.dropFirst()).map { from, to in
            let (dx, dy) = (to.x - from.x, to.y - from.y)
            let length = dx * dx + dy * dy
            let part = length > 0 ? min(1, max(0, ((x - from.x) * dx + (y - from.y) * dy) / length)) : 0
            return hypot(x - from.x - part * dx, y - from.y - part * dy)
        }.min() ?? .infinity
    }
}

/// Keeps the last computed status map drawing in memory so reopening Service Status draws on frame 0 without
/// waiting for track routing or label placement (mirrors Android's `StatusMapPictureCache`).
@MainActor
final class ServiceStatusMapCache {
    static let shared = ServiceStatusMapCache()

    fileprivate struct Entry {
        let key: ServiceStatusMap.Key
        let lineIds: [String]
        let stationId: String?
        let generatedAt: String?
        let framing: ServiceStatusMap.Framing
        let drawing: ServiceStatusMap.Drawing
        let endpoints: [MapEndpoint]
        let goal: ServiceStatusMap.Goal
    }

    private var last: Entry?

    fileprivate func exact(for key: ServiceStatusMap.Key) -> Entry? {
        last?.key == key ? last : nil
    }

    fileprivate func latest(lineIds: [String], stationId: String?, generatedAt: String?) -> Entry? {
        // A previous drawing can itself contain a closure from an expired snapshot.
        guard let last, last.lineIds == lineIds, last.stationId == stationId, last.generatedAt == generatedAt else { return nil }
        return last
    }

    fileprivate func store(_ entry: Entry) {
        last = entry
    }
}
