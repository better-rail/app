import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// The unfolded iPhone Duo's backdrop: Israel on Apple Maps, with the route whose details are open drawn on it, or
/// otherwise the planned trip's next train. During a ride on that route, the way the train has come is filled in.
struct RouteMapPane: View {
    /// The width the app's sheet covers on the leading edge, kept clear when framing a route
    var leadingInset: CGFloat = 0
    /// The height the app's sheet covers at the foot of the map where it spans the map's width (the Duo held upright),
    /// kept clear the same way
    var bottomInset: CGFloat = 0
    /// The sheet is drawn down to a strip at the foot of the map, out of the way of most of it
    var isSheetLowered = false
    /// The card's edge: leading, except in a right-to-left language on its side, where leading would put the card over
    /// the Duo's side strip
    var sheetEdge: HorizontalEdge = .leading

    private var sheetEdgeSet: Edge.Set { sheetEdge == .leading ? .leading : .trailing }
    @Environment(\.layoutDirection) private var layoutDirection

    /// Start Ride's corner on screen, across from the card, which the tooltip grows out of. A unit point doesn't flip
    /// for right-to-left, so this works out the physical side.
    private var startRideCorner: UnitPoint {
        let onRight = (sheetEdge == .leading) == (layoutDirection == .leftToRight)
        return onRight ? .bottomTrailing : .bottomLeading
    }
    @Environment(Router.self) private var router
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sideStrip) private var sideStrip
    @State private var position = MapCameraPosition.region(Self.israel)
    @State private var plannedRoute: RouteItem?
    @State private var cachedJourney: RouteMapJourney?
    @State private var showsSatellite = false
    @Environment(\.colorScheme) private var colorScheme
    /// Where the map is on screen
    @State private var mapFrame = CGRect.zero
    @State private var camera = CameraBox()
    /// The map was moved over for the lowered sheet and nothing has framed it since
    @State private var isSlid = false
    /// Why Start Ride is off, in a tooltip over it after a tap
    @State private var blockedRide: StartRideBlock?
    /// What the tooltip says, kept while it shrinks away
    @State private var tooltipBlock = StartRideBlock.future

    /// The rail network, Nahariya to Dimona
    private static let israel = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 31.95, longitude: 34.95),
        span: MKCoordinateSpan(latitudeDelta: 2.3, longitudeDelta: 1.2))

    var body: some View {
        let route =
            router.path.contains(.routeDetails) ? environment.navigationParams.routeDetails?.route : plannedRoute
        let key = route.map { RouteMapJourney.Key($0, language: language) }
        let journey = cachedJourney?.key == key ? cachedJourney : nil
        let color = theme.colors.primary.color
        // The ride is on the route drawn: its own copy of the route has the latest delays. The same calls as the
        // line was cut at, or the position would count other stretches.
        let ridden = environment.ride.route.flatMap { ride in
            route.map { RouteItem.isSameRoute(ride, $0) } == true
                && RouteMapJourney.Key(ride, language: language).legs == journey?.key.legs ? ride : nil
        }

        MapReader { proxy in
        Map(position: $position) {
            if let journey {
                // The route's line, stops and names are drawn over the map (`RouteMapLine`). The map is only told
                // where the names are, with nothing to show there, for it to keep its own names out from under them.
                ForEach(journey.stops) { stop in
                    if stop.isMajor {
                        Annotation("", coordinate: stop.coordinate) {
                            Color.clear.frame(width: RouteMapLine.nameRoom.width, height: RouteMapLine.nameRoom.height)
                        }
                        .annotationTitles(.hidden)
                    }
                }
                MapAnchorsLayer(camera: camera)
            }
        }
        .mapStyle(
            showsSatellite
                ? .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
                : .standard(pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
        // The station picker's keyboard would otherwise shrink the map and shift Israel out of frame
        .ignoresSafeArea(.keyboard)
        .safeAreaPadding(sheetEdgeSet, leadingInset)
        .safeAreaPadding(.bottom, bottomInset)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { mapFrame = $0 }
        .onMapCameraChange(frequency: .continuous) {
            camera.latest = $0.camera
            camera.visible = $0.rect
            // A hundred points down the middle of the map
            if let top = proxy.convert(CGPoint(x: mapFrame.midX, y: mapFrame.midY - 50), from: .global),
                let bottom = proxy.convert(CGPoint(x: mapFrame.midX, y: mapFrame.midY + 50), from: .global)
            {
                let meters = MKMapPoint(top).distance(to: MKMapPoint(bottom))
                if meters > 0 { camera.metersPerPoint = meters / 100 }
            }
            camera.moves += 1
            camera.anchor(to: journey)
        }
        .onChange(of: journey?.key) { camera.anchor(to: journey) }
        .overlay {
            if let journey {
                RouteMapLine(
                    journey: journey, ride: ridden, camera: camera, proxy: proxy, color: color,
                    fill: RouteColors.line(.inProgress, theme: theme).color,
                    isOnDark: colorScheme == .dark || showsSatellite, clear: framedArea)
            }
        }
        }
        .onChange(of: isSheetLowered) { slide() }
        // Turned, or the sheet across its foot drawn to another height: the map has other room, and what it was put
        // to show is framed again in it. A map a finger has moved since stays where it was moved to. Once the layout
        // has settled: partway through a turn the room is a sliver, and the map would zoom out to fit in it.
        .task(id: [bottomInset, mapFrame.width, mapFrame.height]) {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, !position.positionedByUser else { return }
            reframe(journey)
        }
        .task(id: planKey) { await loadPlannedRoute(planKey) }
        // Only a visible map with a route needs the track network. Keep the previous camera until the line is ready.
        .task(id: key) {
            guard let key, cachedJourney?.key != key else { return }
            let built = await RouteMapJourney.build(key, stations: environment.stations)
            guard !Task.isCancelled else { return }
            cachedJourney = built
            frame(built)
        }
        .onChange(of: route?.id, initial: true) {
            // Different departures can share the same line.
            if route == nil || journey != nil { frame(journey) }
        }
        // On the unfolded Duo, the bar's items stand in the strip beside the status bar: the sheet's screen's actions,
        // then the map's own
        // Above Apple's logo and legal link, where a map's credits go
        .overlay(alignment: sheetEdge == .leading ? .bottomLeading : .bottomTrailing) {
            if journey != nil { osmCredit.padding(sheetEdgeSet, leadingInset + 8).padding(.bottom, 30 + bottomInset) }
        }
        .overlay {
            if let startRide = sideStrip?.startRide {
                VStack(alignment: sheetEdge == .leading ? .trailing : .leading, spacing: Spacing[2]) {
                    if blockedRide != nil {
                        StartRideTooltip(block: tooltipBlock) { withAnimation(tooltipAnimation(closing: true)) { blockedRide = nil } }
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .scale(scale: 0.2, anchor: startRideCorner).combined(with: .offset(y: 44))
                                        .combined(with: .opacity))
                    }
                    StartRideButton(
                        isLoading: environment.ride.isLoading,
                        isDisabled: StartRideBlock.of(startRide.route, ride: environment.ride) != nil,
                        onStart: startRide.onStart,
                        onDisabledTap: {
                            // A second tap closes the note
                            guard blockedRide == nil else {
                                withAnimation(tooltipAnimation(closing: true)) { blockedRide = nil }
                                return
                            }
                            startRide.onDisabledTap()
                            guard let block = StartRideBlock.of(startRide.route, ride: environment.ride) else { return }
                            tooltipBlock = block
                            withAnimation(tooltipAnimation(closing: false)) { blockedRide = block }
                        },
                        hugsScreenCorner: true)
                }
                .transition(.opacity)
                // A popover can't show here: the map already presents the sheet, and presenting one dismisses it
                .task(id: blockedRide) {
                    guard blockedRide != nil else { return }
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { withAnimation(tooltipAnimation(closing: true)) { blockedRide = nil } }
                }
                .onChange(of: startRide.route.id) { blockedRide = nil }
                // In line with the side strip's buttons above it
                .padding(24)
                // Across from the card; with the card on the trailing edge, Apple's logo shares this corner
                .padding(.bottom, sheetEdge == .leading ? 0 : 28)
                .padding(.bottom, bottomInset)
                .frame(
                    maxWidth: .infinity, maxHeight: .infinity,
                    alignment: sheetEdge == .leading ? .bottomTrailing : .bottomLeading)
                .ignoresSafeArea()
            }
        }
        .toolbar {
            // The map's own control on top, then the screen's actions; items with no spacer between them share one
            // glass capsule
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    NativeStrings.string(showsSatellite ? "map.standard" : "map.satellite"),
                    systemImage: showsSatellite ? "map" : "globe.europe.africa"
                ) { showsSatellite.toggle() }
                .tint(.primary)
            }
            if let sideStrip, !sideStrip.actions.isEmpty {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ForEach(sideStrip.actions) { BarActionButton(item: $0).tint(.primary) }
                }
            }
        }
    }

    /// The track lines come from OpenStreetMap, whose license (ODbL) asks for this credit wherever they're shown
    private var osmCredit: some View {
        Link(destination: URL(string: "https://www.openstreetmap.org/copyright")!) {
            Text(verbatim: "© OpenStreetMap")
        }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.ultraThinMaterial, in: .capsule)
    }

    /// The tooltip springs up out of the button and slips back into it quicker than it came
    private static let tooltipIn = Animation.spring(response: 0.3, dampingFraction: 0.7)
    private static let tooltipOut = Animation.spring(response: 0.2, dampingFraction: 0.95)

    private func tooltipAnimation(closing: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        return closing ? Self.tooltipOut : Self.tooltipIn
    }

    /// The route, or back to Israel when none is picked. A rect and not `.automatic`, for `reframe` to put the same
    /// one in again.
    private func frame(_ journey: RouteMapJourney?) {
        guard let route = journey.flatMap({ Self.rect(around: $0.legs.flatMap { $0 }) }) else {
            return move(to: .region(Self.israel))
        }
        move(to: .rect(route))
    }

    /// Frames again what the map was put to show, in the room it has now. A position equal to the one it holds moves
    /// nothing, so the same rect goes in a hair wider every other time.
    private func reframe(_ journey: RouteMapJourney?) {
        let rect = journey.flatMap { Self.rect(around: $0.legs.flatMap { $0 }) } ?? Self.israelRect
        camera.isNudged.toggle()
        move(to: .rect(camera.isNudged ? rect.insetBy(dx: -1, dy: -1) : rect))
    }

    private func move(to next: MapCameraPosition) {
        isSlid = false
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.6)) { position = next }
    }

    /// Glides the map part of the way into the room the sheet leaves as it is drawn down, and back as it rises: far
    /// enough to sit in the middle of what shows, not so far that the strip left of the sheet covers the south. The
    /// camera moves and the map's own room doesn't, which the map redraws for with blank tiles and a jump.
    private func slide() {
        // Framed anew since it slid: it's where it belongs beside the risen sheet already
        guard isSheetLowered != isSlid, let from = camera.latest, leadingInset > 0 else { return }
        // Upright, the strip is most of the screen's width, and the map would only slide in behind it
        guard isSlid || mapFrame.width > mapFrame.height else { return }
        // On screen the sheet is on the left, except in a right-to-left language held upright
        let side: Double = (sheetEdge == .leading) == (layoutDirection == .leftToRight) ? 1 : -1
        let meters = leadingInset * 0.35 * camera.metersPerPoint * side * (isSheetLowered ? 1 : -1)
        // Along the screen, whichever way the map is turned
        let heading = from.heading * .pi / 180
        var center = from.centerCoordinate
        center.latitude -= meters * sin(heading) / 111_320
        center.longitude += meters * cos(heading) / (111_320 * cos(center.latitude * .pi / 180))
        guard CLLocationCoordinate2DIsValid(center) else { return }
        move(
            to: .camera(
                MapCamera(centerCoordinate: center, distance: from.distance, heading: from.heading, pitch: from.pitch)))
        isSlid = isSheetLowered
    }

    /// Where the map's camera is, for moving it from there. Not state: it changes with every frame of a pan.
    @Observable
    fileprivate final class CameraBox {
        @ObservationIgnored var latest: MapCamera?
        /// What the map shows
        @ObservationIgnored var visible: MKMapRect?
        /// At the zoom the map is at
        @ObservationIgnored var metersPerPoint = 380.0
        /// Which of the two rects `reframe` last put in
        @ObservationIgnored var isNudged = false
        /// Counts the map's words of moving, for what is drawn over it to follow. Read by `RouteMapLine` alone: the
        /// pane has no business drawing itself again for every frame of a pan.
        var moves = 0

        /// Two places on the route that the map shows, and the two before them while the map puts the new ones up:
        /// where it has its views there tells what it is showing this frame (`correction`)
        var anchors: [Anchor] = []
        @ObservationIgnored private var anchorViews: [Int: WeakView] = [:]

        struct Anchor: Identifiable {
            /// Its place among the points of the route
            let id: Int
            let coordinate: CLLocationCoordinate2D
        }

        private struct WeakView {
            weak var view: UIView?
            let since: TimeInterval
        }

        /// Picks the anchors again when the map has moved off them, or has zoomed out until they stand too close
        /// together to tell a zoom by
        func anchor(to journey: RouteMapJourney?) {
            guard let journey, let visible else {
                if !anchors.isEmpty { anchors = [] }
                return
            }
            let held = anchors.suffix(2).map { MKMapPoint($0.coordinate) }
            let shown = journey.anchorPoints.filter { visible.contains($0.point) }
            guard let first = shown.first, let last = shown.last, first.index != last.index else { return }
            if held.count == 2, anchors.suffix(2).allSatisfy({ journey.isAnchor($0.id, at: $0.coordinate) }),
                held.allSatisfy(visible.contains),
                held[0].distance(to: held[1]) > first.point.distance(to: last.point) / 4
            {
                return
            }
            // Well inside, to last a while as the map zooms in
            let inner = visible.insetBy(dx: visible.width * 0.2, dy: visible.height * 0.2)
            let inside = shown.filter { inner.contains($0.point) }
            let picked = inside.count > 1 ? [inside[0], inside[inside.count - 1]] : [first, last]
            let next = picked.map { Anchor(id: $0.index, coordinate: $0.point.coordinate) }
            anchors = anchors.suffix(2).filter { old in !next.contains { $0.id == old.id } } + next
        }

        func register(_ view: UIView, for id: Int) {
            anchorViews = anchorViews.filter { $0.value.view != nil }
            anchorViews[id] = WeakView(view: view, since: CACurrentMediaTime())
        }

        /// From where the map says places are to where it is showing them. It speaks of the camera it is about to
        /// draw, a frame ahead of the picture on screen; its own views it moves along with the picture.
        func correction(_ proxy: MapProxy) -> CGAffineTransform {
            let now = CACurrentMediaTime()
            let pairs = anchors.compactMap { anchor -> (said: CGPoint, shown: CGPoint)? in
                // One put up this moment isn't in its place yet
                guard let held = anchorViews[anchor.id], now - held.since > 0.05, let view = held.view,
                    view.window != nil, let said = proxy.convert(anchor.coordinate, to: .global)
                else { return nil }
                return (said, view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
            }
            guard let last = pairs.last else { return .identity }
            guard pairs.contains(where: { hypot($0.said.x - $0.shown.x, $0.said.y - $0.shown.y) > 0.25 }) else {
                return .identity
            }
            // The one farthest from it, for the turn and the zoom between the two
            let first = pairs.max {
                hypot($0.said.x - last.said.x, $0.said.y - last.said.y) < hypot($1.said.x - last.said.x, $1.said.y - last.said.y)
            }!
            let said = CGPoint(x: first.said.x - last.said.x, y: first.said.y - last.said.y)
            let shown = CGPoint(x: first.shown.x - last.shown.x, y: first.shown.y - last.shown.y)
            let length = said.x * said.x + said.y * said.y
            guard length > 100 else {
                return CGAffineTransform(translationX: last.shown.x - last.said.x, y: last.shown.y - last.said.y)
            }
            // Scale and turn as one complex number: shown / said
            let a = (shown.x * said.x + shown.y * said.y) / length
            let b = (shown.y * said.x - shown.x * said.y) / length
            return CGAffineTransform(
                a: a, b: b, c: -b, d: a, tx: last.shown.x - (a * last.said.x - b * last.said.y),
                ty: last.shown.y - (b * last.said.x + a * last.said.y))
        }
    }

    /// The part of the map the sheet leaves: all of it but the sheet's side, or the foot the sheet covers
    private var framedArea: CGRect {
        var area = mapFrame
        area.size.height -= bottomInset
        area.size.width -= leadingInset
        // On screen the sheet is on the left, except in a right-to-left language held upright
        if (sheetEdge == .leading) == (layoutDirection == .leftToRight) { area.origin.x += leadingInset }
        return area
    }

    /// The network's extent as a rect
    private static var israelRect: MKMapRect {
        let (center, span) = (israel.center, israel.span)
        let corner = MKMapPoint(
            CLLocationCoordinate2D(
                latitude: center.latitude + span.latitudeDelta / 2, longitude: center.longitude - span.longitudeDelta / 2))
        let opposite = MKMapPoint(
            CLLocationCoordinate2D(
                latitude: center.latitude - span.latitudeDelta / 2, longitude: center.longitude + span.longitudeDelta / 2))
        return MKMapRect(x: corner.x, y: corner.y, width: opposite.x - corner.x, height: opposite.y - corner.y)
    }

    private static func rect(around places: [CLLocationCoordinate2D]) -> MKMapRect? {
        guard let first = places.first else { return nil }
        let bounds = places.dropFirst().reduce(MKMapRect(origin: MKMapPoint(first), size: MKMapSize())) {
            $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize()))
        }
        // A trip between neighbouring stations still shows a few kilometers
        let room = max(bounds.width, bounds.height, 4000 * MKMapPointsPerMeterAtLatitude(first.latitude)) * 0.2
        return bounds.insetBy(dx: -room, dy: -room)
    }

    private struct PlanKey: Equatable {
        var originId: String?
        var destinationId: String?
        var time: Date
        var dateType: DateType
    }

    private var planKey: PlanKey {
        let plan = environment.settings.routePlan
        return PlanKey(
            originId: plan.originId, destinationId: plan.destinationId, time: environment.planner.date,
            dateType: environment.planner.dateType)
    }

    /// The planner's search, shared with its prefetch: the train the route list would open on
    private func loadPlannedRoute(_ key: PlanKey) async {
        guard let originId = key.originId, let destinationId = key.destinationId, originId != destinationId else {
            plannedRoute = nil
            return
        }
        let observation = await environment.routes.prefetchSearch(
            originId: originId, destinationId: destinationId, time: key.time)
        for await state in observation {
            guard let result = state.data else { continue }
            // The map draws the picked stations' line, so an open station's night trains are dropped before picking:
            // the closest train may be one of them, with none of the asked ones after it
            let data = RouteList.organize([result]).filter { item in
                if case .alternativeHeader = item { return false }
                return item.route?.alternative == nil
            }
            let start = RouteList.initialScrollIndex(data, time: key.time, dateType: key.dateType) ?? 0
            plannedRoute = data.dropFirst(start).lazy.compactMap(\.route).first
        }
        observation.cancel()
    }
}

/// Why Start Ride is off, in a glass bubble over the button rather than an alert; a tap dismisses it
private struct StartRideTooltip: View {
    let block: StartRideBlock
    let dismiss: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(block.title).font(.subheadline.weight(.semibold))
            if let message = block.message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            if block == .activitiesDisabled {
                Button(Localized.string("settings.title")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    dismiss()
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // Clear of the card held upright, where the map beside it is about 300pt wide
        .frame(maxWidth: 220, alignment: .leading)
        .padding(.horizontal, Spacing[4])
        .padding(.vertical, Spacing[3])
        // A material, not glass: glass jumps to its end state when it goes away, so it can't shrink back out
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .contentShape(.rect)
        .onTapGesture(perform: dismiss)
    }
}

/// Nothing to see: views of the map's own on the route, for `RouteMapLine` to tell by where the map is showing it
private struct MapAnchorsLayer: MapContent {
    let camera: RouteMapPane.CameraBox

    var body: some MapContent {
        ForEach(camera.anchors) { anchor in
            Annotation("", coordinate: anchor.coordinate, anchor: .center) {
                AnchorView(id: anchor.id, camera: camera).frame(width: 2, height: 2)
            }
            .annotationTitles(.hidden)
        }
    }

    private struct AnchorView: UIViewRepresentable {
        let id: Int
        let camera: RouteMapPane.CameraBox

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: UIView, context: Context) { camera.register(view, for: id) }
    }
}

/// The route on the map: its line, its stops and the names of the ones the rider boards, changes and gets off at, drawn
/// over the map and not by it. During a ride the line is in two
/// colours, split where the train is: the way it has come in the timeline's colour for the stretch under way, with
/// the stops it has reached, and the way ahead in the route's. The split moves for every frame.
///
/// The map can't draw this itself. It takes a moment to draw a line whose shape changed, it draws every line again,
/// tile by tile, when its zoom step changes, and in a pinch it scales the picture of a line it has: a line of its own
/// under one drawn over it shows at the edges. So all of the route is drawn here, in one pass, placed by the map
/// anew each time. Only the pieces on screen are drawn, no finer than the map shows.
private struct RouteMapLine: View {
    let journey: RouteMapJourney
    /// The ride on this route, when there is one
    let ride: RouteItem?
    let camera: RouteMapPane.CameraBox
    let proxy: MapProxy
    let color: Color
    let fill: Color
    /// The map under it is dark: the names are light on a dark edge
    let isOnDark: Bool
    /// The part of the screen the app's sheet leaves the map
    let clear: CGRect

    static let majorDot: CGFloat = 14
    static let minorDot: CGFloat = 8
    /// Around a stop with a name, the room the name can be in, whichever side of the dot it is put
    static let nameRoom = CGSize(width: 250, height: 70)

    /// The map moved a moment ago and may still be gliding to where it was sent
    @State private var isFollowing = true

    var body: some View {
        // Drawn for every frame while the map moves, and a while after its last word of moving: it says where it
        // is going at the start of a glide, not as it gets there. And for every frame of a ride, which moves the
        // split by itself. Otherwise it rests.
        TimelineView(.animation(paused: ride == nil && !isFollowing)) { timeline in
            GeometryReader { geometry in
                let frame = geometry.frame(in: .global)
                let position = ride?.ridePosition(at: timeline.date)
                let lines = lines(split: position)
                let reached = Set(position.flatMap { ride?.stationIds(reachedBy: $0) } ?? [])
                Canvas { context, _ in
                    // Where the map is showing its picture now, not where it says it will be
                    let place = camera.correction(proxy).concatenating(
                        CGAffineTransform(translationX: -frame.minX, y: -frame.minY))
                    func point(_ coordinate: CLLocationCoordinate2D) -> CGPoint? {
                        proxy.convert(coordinate, to: .global)?.applying(place)
                    }
                    func path(_ lines: [[CLLocationCoordinate2D]]) -> Path {
                        Path { path in
                            for line in lines {
                                let points = line.compactMap(point)
                                if points.count > 1 { path.addLines(points) }
                            }
                        }
                    }
                    let style = StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
                    context.stroke(path(lines.ahead), with: .color(color), style: style)
                    context.stroke(path(lines.behind), with: .color(fill), style: style)
                    let centers = journey.stops.map { point($0.coordinate) }
                    for (index, stop) in journey.stops.enumerated() {
                        guard let center = centers[index] else { continue }
                        let size = stop.isMajor ? Self.majorDot : Self.minorDot
                        if stop.isMajor {
                            // Towards the stops before and after: the ways the line leaves this one
                            let neighbours = [index - 1, index + 1].compactMap { centers.indices.contains($0) ? centers[$0] : nil }
                            drawName(
                                stop.name, at: center, awayFrom: neighbours,
                                within: clear.offsetBy(dx: -frame.minX, dy: -frame.minY), in: &context)
                        }
                        let dot = Path(
                            ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
                        context.drawLayer { layer in
                            layer.addFilter(.shadow(color: .black.opacity(0.2), radius: 1.5, y: 0.5))
                            layer.fill(dot, with: .color(reached.contains(stop.id) ? fill : color))
                            layer.stroke(dot, with: .color(.white), lineWidth: stop.isMajor ? 2.5 : 1.5)
                        }
                    }
                }
            }
        }
        // To the edges of the screen, as the map goes
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: camera.moves) { isFollowing = true }
        .task(id: camera.moves) {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { isFollowing = false }
        }
    }

    /// A stop's name beside its dot, on a side the line doesn't leave it by and the sheet doesn't cover, with an edge
    /// to read over the map
    private func drawName(
        _ name: String, at center: CGPoint, awayFrom neighbours: [CGPoint], within clear: CGRect,
        in context: inout GraphicsContext
    ) {
        let gap = Self.majorDot / 2 + 5
        // Below, as the map names a place, unless the line runs that way; then beside it, or above
        let sides: [(offset: CGSize, anchor: UnitPoint)] = [
            (CGSize(width: 0, height: gap), .top), (CGSize(width: gap, height: 0), .leading),
            (CGSize(width: -gap, height: 0), .trailing), (CGSize(width: 0, height: -gap), .bottom),
        ]
        func clearance(_ side: CGSize) -> Double {
            neighbours.map { neighbour -> Double in
                let (dx, dy) = (neighbour.x - center.x, neighbour.y - center.y)
                let length = hypot(dx, dy) * hypot(side.width, side.height)
                // The angle between the side and the way to the neighbour
                guard length > 0 else { return Double.pi }
                let cosine: Double = max(-1, min(1, (dx * side.width + dy * side.height) / length))
                return acos(cosine)
            }.min() ?? .pi
        }
        let text = Text(name).font(.system(size: 11, weight: .semibold))
        let edge = context.resolve(text.foregroundStyle(isOnDark ? Color.black.opacity(0.75) : Color.white.opacity(0.9)))
        let size = edge.measure(in: CGSize(width: 120, height: 60))
        func rect(_ side: (offset: CGSize, anchor: UnitPoint)) -> CGRect {
            CGRect(
                x: center.x + side.offset.width - size.width * side.anchor.x,
                y: center.y + side.offset.height - size.height * side.anchor.y, width: size.width, height: size.height)
        }
        // With the dot itself under the sheet or off the map, any side will do
        let open = clear.contains(center) ? sides.filter { clear.contains(rect($0)) } : sides
        let room = open.isEmpty ? sides : open
        // The first side well clear of the line, else the clearest
        let side = room.first { clearance($0.offset) > .pi / 3 } ?? room.max { clearance($0.offset) < clearance($1.offset) }!
        let rect = rect(side)
        for (dx, dy) in [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)] as [(CGFloat, CGFloat)] {
            context.draw(edge, in: rect.offsetBy(dx: dx, dy: dy))
        }
        context.draw(context.resolve(text.foregroundStyle(isOnDark ? Color.white : Color(white: 0.15))), in: rect)
    }

    /// The route's pieces that are on screen, split where the ride is: all of it ahead when there is no ride
    private func lines(split position: RidePosition?) -> (behind: [[CLLocationCoordinate2D]], ahead: [[CLLocationCoordinate2D]]) {
        // A little more than the map shows: its word of where it is is a frame off the picture
        let visible = camera.visible.map { $0.insetBy(dx: -$0.width / 2, dy: -$0.height / 2) }
        let finest = camera.metersPerPoint
        var behind: [[CLLocationCoordinate2D]] = []
        var ahead: [[CLLocationCoordinate2D]] = []
        for chunk in journey.chunks where visible.map({ $0.intersects(chunk.bounds) }) ?? true {
            guard let position else {
                ahead.append(chunk.coordinates(noFinerThan: finest))
                continue
            }
            if chunk.isBehind(position) {
                behind.append(chunk.coordinates(noFinerThan: finest))
            } else if chunk.leg == position.trainIndex, chunk.stretch == position.stretch, chunk.from < position.fraction {
                // The piece the train is on
                behind.append(journey.piece(leg: chunk.leg, stretch: chunk.stretch, from: chunk.from, to: position.fraction))
                ahead.append(journey.piece(leg: chunk.leg, stretch: chunk.stretch, from: position.fraction, to: chunk.to))
            } else {
                ahead.append(chunk.coordinates(noFinerThan: finest))
            }
        }
        return (behind, ahead)
    }
}

/// A route's trains as lines through their stops; origin, changes and destination are the labelled stops
private struct RouteMapJourney: Sendable {
    /// Delays and departure times don't change the line. Keep leg boundaries for transfer markers.
    struct Key: Equatable, Sendable {
        let legs: [[Int]]
        let language: AppLanguage

        init(_ route: RouteItem, language: AppLanguage) {
            self.language = language
            legs = route.trains.map(\.callStationIds)
        }
    }

    struct Stop: Identifiable {
        let id: Int
        let name: String
        let coordinate: CLLocationCoordinate2D
        let isMajor: Bool
    }

    let key: Key
    var legs: [[CLLocationCoordinate2D]] = []
    /// Each leg's line cut at its calls: `stretches[leg][index]` runs from the leg's call `index` to the next one,
    /// and is empty where a call's station is unknown. A ride's position is counted in these (`RidePosition`).
    var stretches: [[[CLLocationCoordinate2D]]] = []
    /// How far along its stretch each point of `stretches` is, in meters
    var lengths: [[[Double]]] = []
    /// The route in pieces of a few kilometers, in the order a ride covers them: what `RouteMapLine` draws. Where a
    /// call's station is unknown the stretches to and from it have no piece.
    var chunks: [Chunk] = []

    /// A piece of one stretch, between two fractions of its length
    struct Chunk: Sendable {
        let leg: Int
        let stretch: Int
        let from: Double
        let to: Double
        let coordinates: [CLLocationCoordinate2D]
        /// How far along the piece each of its points is, in meters
        let distances: [Double]
        /// The part of the map it is in
        let bounds: MKMapRect

        init(leg: Int, stretch: Int, from: Double, to: Double, coordinates: [CLLocationCoordinate2D]) {
            (self.leg, self.stretch, self.from, self.to, self.coordinates) = (leg, stretch, from, to, coordinates)
            let points = coordinates.map { MKMapPoint($0) }
            var covered = 0.0
            distances = points.indices.map { index in
                if index > 0 { covered += points[index - 1].distance(to: points[index]) }
                return covered
            }
            bounds = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize())) }
        }

        /// Its points with none closer to the last than `meters`, both ends kept
        func coordinates(noFinerThan meters: Double) -> [CLLocationCoordinate2D] {
            guard coordinates.count > 2 else { return coordinates }
            var kept = [coordinates[0]]
            var last = 0.0
            for index in 1..<(coordinates.count - 1) where distances[index] - last >= meters {
                kept.append(coordinates[index])
                last = distances[index]
            }
            kept.append(coordinates[coordinates.count - 1])
            return kept
        }

        /// The ride has covered all of it
        func isBehind(_ position: RidePosition) -> Bool {
            if leg != position.trainIndex { return leg < position.trainIndex }
            if stretch != position.stretch { return stretch < position.stretch }
            return to <= position.fraction
        }
    }

    /// Points along the route about a hundred meters apart, for the map's anchors to be picked from
    private(set) var anchorPoints: [(index: Int, point: MKMapPoint)] = []

    /// Whether the anchor is one of this route's and not of the one before it
    func isAnchor(_ index: Int, at coordinate: CLLocationCoordinate2D) -> Bool {
        anchorPoints.indices.contains(index) && anchorPoints[index].point.distance(to: MKMapPoint(coordinate)) < 1
    }

    /// Short enough that the ones off screen are most of them, close up
    private static let chunkMeters = 3000.0
    var stops: [Stop] = []

    @concurrent static func build(_ key: Key, stations: Stations) async -> RouteMapJourney {
        RouteMapJourney(key, stations: stations)
    }

    private init(_ key: Key, stations: Stations) {
        self.key = key
        let tracks = RailwayNetwork.bundled
        var seen = Set<Int>()
        for ids in key.legs {
            let points = ids.compactMap { id -> (Int, Station)? in stations[id].map { (id, $0) } }
            // Along the tracks; straight only between stops the network doesn't connect
            let given = points.map { (id: $0.0, coordinate: TrackCoordinate(latitude: $0.1.lat, longitude: $0.1.lon)) }
            let line = tracks?.line(through: given) ?? given.map(\.coordinate)
            legs.append(line.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
            stretches.append(
                zip(ids, ids.dropFirst()).map { from, to in
                    guard let start = stations[from], let end = stations[to] else { return [] }
                    let pair = [
                        (id: from, coordinate: TrackCoordinate(latitude: start.lat, longitude: start.lon)),
                        (id: to, coordinate: TrackCoordinate(latitude: end.lat, longitude: end.lon)),
                    ]
                    let line = tracks?.line(through: pair) ?? pair.map(\.coordinate)
                    return line.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                })
            lengths.append(
                stretches[stretches.count - 1].map { line in
                    var covered = 0.0
                    return line.indices.map { index in
                        if index > 0 { covered += MKMapPoint(line[index - 1]).distance(to: MKMapPoint(line[index])) }
                        return covered
                    }
                })
            for (id, station) in points where seen.insert(id).inserted {
                let isMajor = id == ids.first || id == ids.last
                // On the line: the station's spot on the track, when the network has it
                let onTrack = tracks?.trackCoordinate(ofStation: id)
                stops.append(
                    Stop(
                        id: id, name: station.name(in: key.language),
                        coordinate: CLLocationCoordinate2D(
                            latitude: onTrack?.latitude ?? station.lat, longitude: onTrack?.longitude ?? station.lon),
                        isMajor: isMajor))
            }
        }
        for leg in stretches.indices {
            for stretch in stretches[leg].indices {
                guard let length = lengths[leg][stretch].last, length > 0 else { continue }
                let count = max(1, Int((length / Self.chunkMeters).rounded(.up)))
                for index in 0..<count {
                    let (from, to) = (Double(index) / Double(count), Double(index + 1) / Double(count))
                    let coordinates = piece(leg: leg, stretch: stretch, from: from, to: to)
                    if coordinates.count > 1 {
                        chunks.append(Chunk(leg: leg, stretch: stretch, from: from, to: to, coordinates: coordinates))
                    }
                }
            }
        }
        for coordinate in chunks.lazy.flatMap({ $0.coordinates(noFinerThan: 100) }) {
            anchorPoints.append((anchorPoints.count, MKMapPoint(coordinate)))
        }
    }

    /// One stretch between two fractions of its length; empty when there is nothing between them
    func piece(leg: Int, stretch: Int, from: Double, to: Double) -> [CLLocationCoordinate2D] {
        guard stretches.indices.contains(leg), stretches[leg].indices.contains(stretch) else { return [] }
        let line = stretches[leg][stretch]
        let distances = lengths[leg][stretch]
        guard line.count > 1, let length = distances.last, length > 0, to > from else { return [] }
        if from <= 0, to >= 1 { return line }
        let (start, end) = (length * max(from, 0), length * min(to, 1))

        /// The point `distance` along the line, and the index of the first of the line's own points past it
        func point(at distance: Double) -> (coordinate: CLLocationCoordinate2D, next: Int) {
            // The first point at or past the distance: a binary search, as this runs for every frame of a ride
            var (low, high) = (1, distances.count - 1)
            while low < high {
                let middle = (low + high) / 2
                if distances[middle] < distance { low = middle + 1 } else { high = middle }
            }
            let step = distances[low] - distances[low - 1]
            let along = step > 0 ? (distance - distances[low - 1]) / step : 0
            let (a, b) = (MKMapPoint(line[low - 1]), MKMapPoint(line[low]))
            return (MKMapPoint(x: a.x + (b.x - a.x) * along, y: a.y + (b.y - a.y) * along).coordinate, low)
        }
        let (first, last) = (point(at: start), point(at: end))
        return [first.coordinate] + line[first.next..<max(last.next, first.next)] + [last.coordinate]
    }
}
