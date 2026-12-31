import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// The unfolded iPhone Duo's backdrop: Israel on Apple Maps with the railway's lines along their tracks, and over them
/// the route whose details are open, the train the open list of trains starts on, or otherwise the ride under way. With a
/// train's page of the service status open, that train.
/// With both of the planner's stations picked, only the lines between them are drawn.
/// The lines are live: a tap opens a station or a line, a station dragged onto another plans the trip between them,
/// and disruptions show where they are. With a list of trains or a route's details open, the route stands alone, with
/// only the trouble on its own lines.
struct RouteMapPane: View {
    /// The width the app's sheet covers on the leading edge, kept clear when framing a route
    var leadingInset: CGFloat = 0
    /// The height the app's sheet covers at the foot of the map where it spans the map's width (the Duo held upright),
    /// kept clear the same way
    var bottomInset: CGFloat = 0
    /// The card's edge: leading, except in a right-to-left language on its side, where leading would put the card over
    /// the Duo's side strip
    var sheetEdge: HorizontalEdge = .leading
    /// A line of the service status was tapped, whose page is about to open in the card
    var willOpenLine: () -> Void = {}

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
    /// The train the open route list starts on
    @State private var listedRoute: RouteItem?
    @State private var cachedJourney: RouteMapJourney?
    @State private var serviceMap = ServiceMapModel()
    /// A finger is on the map; back to false when it lifts or the system takes the touch away
    @GestureState private var isTouching = false
    @Environment(\.colorScheme) private var colorScheme
    /// Where the map and the card over it are on screen
    @State private var mapFrame = CGRect.zero
    /// What the bars and the screen's edges take of the map around that
    @State private var mapInsets = EdgeInsets()
    @State private var camera = CameraBox()
    @State private var modelCamera = StationModelCamera()
    @State private var cardFrame: CGRect?
    /// The map's size when the card's subject was last placed
    @State private var settledSize = CGSize.zero
    /// What the map keeps clear of the card
    @State private var subject: Subject?

    private enum Subject {
        /// Framed in the room the card leaves: a line, a station's surroundings, the route
        case area(MKMapRect)
        /// Where a tap opened the card, moved out from under it when the card covers it
        case tapped(CLLocationCoordinate2D, at: CGPoint)
    }
    /// The map is on the lines of the service status page in the card
    @State private var showsStatus = false
    /// The train whose page is open in the card, as the status last had it: one that is over drops out of it while its
    /// page stays
    @State private var lastTrain: LineTrains.Entry?
    /// The open announced change as it last was: one that is over or taken down stays while its page does
    @State private var lastUpdate: ServiceUpdate?
    /// That train's route, drawn over the lines
    @State private var trainRoute: TrainRoute?
    /// What the open announced change closes, or where its lines end, marked over them
    @State private var updateMarks: UpdateMarks?
    /// Why Start Ride is off, in a tooltip over it after a tap
    @State private var blockedRide: StartRideBlock?
    /// What the tooltip says, kept while it shrinks away
    @State private var tooltipBlock = StartRideBlock.future

    /// Well past the country every way: what the grey over the map covers
    private static let veil = [
        CLLocationCoordinate2D(latitude: 50, longitude: 10), CLLocationCoordinate2D(latitude: 50, longitude: 60),
        CLLocationCoordinate2D(latitude: 10, longitude: 60), CLLocationCoordinate2D(latitude: 10, longitude: 10),
    ]

    /// The rail network, Nahariya to Dimona
    private static let israel = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 31.95, longitude: 34.95),
        span: MKCoordinateSpan(latitudeDelta: 2.3, longitudeDelta: 1.2))

    var body: some View {
        // The route being read, else the one the list of trains opens on, else the one being ridden. The planner
        // alone draws nothing.
        let statusLines = statusLines
        let route =
            statusLines != nil
            ? nil
            : router.path.contains(.routeDetails)
            ? environment.navigationParams.routeDetails?.route : listKey != nil ? listedRoute : environment.ride.route
        let key = route.map { RouteMapJourney.Key($0, language: language) }
        let journey = cachedJourney?.key == key ? cachedJourney : nil
        let trainKey = trainKey
        let trainRoute = trainRoute.flatMap { $0.key == trainKey ? $0 : nil }
        // The marks a drawn route has of its own
        let marked = Set(journey?.stops.map(\.id) ?? []).union(trainRoute?.stationIds ?? [])
            .union(updateMarks?.stationIds ?? [])
        let color = theme.colors.primary.color
        // With a list of trains or a route's details open, the map is about that route: the rest of the network goes
        // right away, not once the trains have loaded. A card about some lines brings those back for as long as it is up.
        // So does the service status open in the card, which is about lines.
        let isRouteOnly = statusLines == nil && (listKey != nil || router.path.contains(.routeDetails))
        // The ride is on the route drawn: its own copy of the route has the latest delays. The same calls as the
        // line was cut at, or the position would count other stretches.
        let ridden = environment.ride.route.flatMap { ride in
            route.map { RouteItem.isSameRoute(ride, $0) } == true
                && RouteMapJourney.Key(ride, language: language).legs == journey?.key.legs ? ride : nil
        }

        MapReader { proxy in
        // A station being carried holds the map still under it
        Map(
            position: $position,
            // Halls are only seen from where they were pictured
            interactionModes: serviceMap.drag != nil ? [] : statusHalls == nil ? .all : [.pan, .zoom]
        ) {
            // With the lines gone there is nothing to set off, and the map fills it in tile by tile through a zoom
            if !isRouteOnly || serviceMap.focusedLines != nil {
                // Greyer still than the muted map, for the lines' colours to stand out. Drawn once, so it stays
                // under everything that comes after.
                MapPolygon(coordinates: Self.veil)
                    .foregroundStyle(colorScheme == .dark ? Color(white: 0.13).opacity(0.62) : Color(white: 0.9).opacity(0.62))
                    // Under the map's own names, which stay as sharp as they were
                    .mapOverlayLevel(level: .aboveRoads)
            }
            let isDark = colorScheme == .dark
            ServiceLinesLayer(model: serviceMap, recedes: journey != nil, focusedOnly: isRouteOnly, isDark: isDark)
            StationMarksLayer(
                model: serviceMap, hidden: marked.union(highlightedStations.filter { modelCamera.standing.contains(String($0)) }), recedes: journey != nil, focusedOnly: isRouteOnly, isDark: isDark)
            if let trainRoute {
                TrainRouteLayer(
                    route: trainRoute, model: serviceMap, focus: statusStation, isDark: isDark,
                    camera: modelCamera)
            }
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
            StationPinsLayer(
                model: serviceMap, hidden: marked, highlighted: highlightedStations,
                highlightedOnly: isRouteOnly, tint: color, camera: modelCamera, name: { environment.stations.name(of: $0, in: language) ?? "" })
            DisruptionBadgesLayer(model: serviceMap)
            if let updateMarks {
                MapEndpointsLayer(endpoints: updateMarks.endpoints, isDark: isDark)
            }
        }
        // Muted, for the lines' colours to stand out
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
        // The station picker's keyboard would otherwise shrink the map and shift Israel out of frame
        .ignoresSafeArea(.keyboard)
        .safeAreaPadding(sheetEdgeSet, leadingInset)
        .safeAreaPadding(.bottom, bottomInset)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { mapFrame = $0 }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { mapInsets = $0 }
        .onMapCameraChange(frequency: .continuous) {
            serviceMap.cameraChanged(proxy, visible: $0.rect)
            modelCamera.moved(to: $0.camera, proxy: proxy)
            camera.visible = $0.rect
            camera.moves += 1
            camera.anchor(to: journey)
        }
        // A card about the network, left open from before, would keep lines on the map the route is alone on
        .onChange(of: isRouteOnly, initial: true) {
            if isRouteOnly { serviceMap.card = nil }
            scopeMap(to: journey, routeOnly: isRouteOnly)
        }
        .onChange(of: journey?.key) { scopeMap(to: journey, routeOnly: isRouteOnly) }
        // Turned, or the sheet across its foot drawn to another height: the map has other room, and what it was put
        // to show is framed again in it. A map a finger has moved since stays where it was moved to. Once the layout
        // has settled: partway through a turn the room is a sliver, and the map would zoom out to fit in it.
        .task(id: [bottomInset, mapFrame.width, mapFrame.height]) {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, camera.isFramed else { return }
            if subject != nil { settle() } else { reframe(journey) }
        }
        // Beside the map's own gestures: a tap picks what's under it, and a station held for a moment is carried
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($isTouching) { _, touching, _ in touching = true }
                .onChanged { value in
                    // A pan takes over from where the map was put for the card
                    if serviceMap.drag == nil, hypot(value.translation.width, value.translation.height) > 10 {
                        subject = nil
                        camera.isFramed = false
                    }
                    serviceMap.touchChanged(value, proxy: proxy)
                }
                .onEnded { value in
                    switch serviceMap.touchEnded(value, proxy: proxy) {
                    case .trip(let originId, let destinationId):
                        planTrip(from: originId, to: destinationId)
                    case .opened where statusLines != nil && serviceMap.cardLine != nil:
                        // The page in the card is where a line opens while the service status is there
                        let there = serviceMap.tappedLines.isEmpty ? [serviceMap.cardLine].compactMap(\.self) : serviceMap.tappedLines
                        serviceMap.card = nil
                        // Under a station's card no line is open
                        let open: String? =
                            if statusStation == nil, case .serviceLine(let id) = router.path.last { RailLines.lineInForce(id)?.id } else { nil }
                        guard let line = environment.lineToOpen(of: there, open: open) else { break }
                        environment.telemetry.track("service_status_line_pressed", ["lineId": line, "source": "map"])
                        willOpenLine()
                        router.showLineInCard(line)
                    case .opened(let place):
                        subject = .tapped(place, at: value.location)
                        settle()
                    case nil:
                        break
                    }
                }
        )
        .overlay {
            if serviceMap.drag != nil { StationDragLine(model: serviceMap, proxy: proxy) }
        }
        .overlay {
            if let journey {
                RouteMapLine(
                    journey: journey, ride: ridden, model: serviceMap, camera: camera, proxy: proxy, color: color,
                    fill: RouteColors.line(.inProgress, theme: theme).color,
                    isOnDark: colorScheme == .dark, clear: framedArea)
            }
        }
        }
        // Once the card has grown into place (its frame follows it there), and when the Duo is turned
        .task(id: [cardFrame ?? .zero, mapFrame]) {
            try? await Task.sleep(for: .milliseconds(80))
            if !Task.isCancelled { settle() }
        }
        .onChange(of: serviceMap.card == nil) {
            guard serviceMap.card == nil else { return }
            cardFrame = nil
            subject = nil
        }
        .readsEntrances(of: statusStation.map(String.init), for: modelCamera)
        // The first camera change can come before the map can place a point. Not through the proxy here: one kept
        // past the render that made it traps when read.
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            serviceMap.drawIfNeeded()
        }
        .onChange(of: isTouching) {
            // A touch the system took away never ends; after the turn in which one that did end was handled
            if !isTouching { Task { serviceMap.endTouch() } }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: serviceMap.drag?.originId) { _, picked in picked != nil }
        .sensoryFeedback(.selection, trigger: serviceMap.drag?.targetId) { _, target in target != nil }
        .task { await serviceMap.followStatus(environment) }
        .onChange(of: tripLines, initial: true) { serviceMap.tripLines = tripLines }
        .onChange(of: serviceMap.wantedLines, initial: true) { serviceMap.draw(only: serviceMap.wantedLines) }
        .onChange(of: environment.catalogueRevision) { serviceMap.catalogueChanged() }
        .task(id: listKey) { await loadListedRoute(listKey) }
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
            guard statusLines == nil else { return }
            if route == nil || journey != nil { frame(journey) }
        }
        .onChange(of: liveTrain, initial: true) { if let liveTrain { lastTrain = liveTrain } }
        // The train's names have their places at one zoom
        .onChange(of: TrainDrawing(key: trainKey, metersPerPoint: serviceMap.drawnMetersPerPoint), initial: true) { _, next in
            if self.trainRoute?.key != next.key { self.trainRoute = next.key.flatMap(TrainRoute.init) }
            self.trainRoute?.placeNames(metersPerPoint: next.metersPerPoint)
        }
        .onChange(
            of: UpdateMarks.Key(
                update: openUpdate, metersPerPoint: serviceMap.drawnMetersPerPoint, language: language,
                hasLines: !serviceMap.lines.isEmpty, width: framedArea.width), initial: true
        ) { _, next in
            updateMarks = UpdateMarks(next, area: next.update.flatMap(area(of:)), model: serviceMap)
        }
        .onChange(of: announced, initial: true) {
            serviceMap.update = openUpdate
            if let announced { lastUpdate = announced }
        }
        // The lines of the service status page in the card, once they are laid out, and what was there before after it
        .task(
            id: StatusFocus(
                lines: statusLines, update: openUpdate?.mapFocus, train: trainKey?.route, station: statusStation,
                hasLines: !serviceMap.lines.isEmpty)
        ) {
            let isOpen = statusLines != nil
            guard isOpen || showsStatus else { return }
            if isOpen, serviceMap.lines.isEmpty { return }
            showsStatus = isOpen
            serviceMap.isAboutLines = isOpen
            // A train's route is drawn over all the lines, its own too
            serviceMap.pageLines = trainKey != nil ? [] : statusLines.flatMap { $0.isEmpty ? nil : Set($0) }
            serviceMap.card = nil
            subject = nil
            if let position = statusPosition() { move(to: position) } else { frame(journey) }
        }
        // On the unfolded Duo, the bar's items stand in the strip beside the status bar: the sheet's screen's actions,
        // then the map's own
        // Above Apple's logo and legal link, where a map's credits go
        .overlay(alignment: sheetEdge == .leading ? .bottomLeading : .bottomTrailing) {
            osmCredit.padding(sheetEdgeSet, leadingInset + 8).padding(.bottom, 30 + bottomInset)
        }
        // Across from the app's card: what was tapped, the station being carried, or how the network is running
        .overlay(alignment: sheetEdge == .leading ? .topTrailing : .topLeading) {
            Group {
                if let drag = serviceMap.drag {
                    StationDragLabel(drag: drag).transition(.opacity)
                } else if let card = serviceMap.card {
                    ServiceMapCardView(card: card, model: serviceMap, show: show)
                        // The card itself, not the room it is given below, which is taller than a short card
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cardFrame = $0 }
                        // Never the whole map's height: what the card is about shows beside or under it. Nor
                        // down under a sheet across the foot of the map.
                        .frame(
                            maxHeight: max(min(mapFrame.height * 0.7, mapFrame.height - bottomInset - 96), 180),
                            alignment: .top)
                        // Clear of Start Ride in the corner below
                        .padding(.bottom, sideStrip?.startRide == nil ? 0 : 96)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.92, anchor: .top).combined(with: .opacity))
                } else if !isRouteOnly, statusLines == nil, let status = serviceMap.status {
                    LineStatusChip(status: status) {
                        serviceMap.card = .lineStatus
                        // The whole network, for the lines in trouble to show on
                        subject = .area(Self.israelRect)
                    }
                    .transition(.opacity)
                }
            }
            .padding(12)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: serviceMap.card)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: serviceMap.drag?.originId)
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
            if let sideStrip, !sideStrip.actions.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ForEach(sideStrip.actions) { BarActionButton(item: $0).tint(.primary) }
                }
            }
        }
    }

    /// The lines between the planner's two stations, on the timetable of the day it plans for, and the ones a ride
    /// under way is on: its stations and the trouble in its way are on the map too
    private var tripLines: Set<String>? {
        // A newer catalogue may have other lines between them
        _ = environment.catalogueRevision
        let plan = environment.settings.routePlan
        guard let origin = plan.originId, let destination = plan.destinationId, origin != destination else { return nil }
        let lines = UserLines.linesConnecting(
            UserRoute(originId: origin, destinationId: destination), on: .current(at: environment.planner.date))
        guard !lines.isEmpty else { return nil }
        let ridden = environment.ride.route?.trains.flatMap {
            UserLines.linesRunning(calls: $0.callStationIds.map(String.init))
        }
        return Set((lines + (ridden ?? [])).map(\.id))
    }

    /// What the map has for a finger and marks trouble on: the route alone, nothing while it loads, or all the network
    private func scopeMap(to journey: RouteMapJourney?, routeOnly: Bool) {
        let legs = journey.map { zip($0.key.legs, $0.stretches).map { ServiceMapModel.RouteScope.Leg(stops: $0, stretches: $1) } }
        serviceMap.show(routeOnly: routeOnly ? ServiceMapModel.RouteScope(legs: legs ?? []) : nil)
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

    /// The route, or back to Israel when none is picked. Not `.automatic`, which would frame every line drawn.
    private func frame(_ journey: RouteMapJourney?) {
        guard let route = journey.flatMap({ Self.rect(around: $0.legs.flatMap { $0 }) }) else {
            return move(to: .region(Self.israel))
        }
        show(route)
    }

    /// Moves the map to what a card's row stands for: a line end to end, or a station and its surroundings
    private func show(_ places: [CLLocationCoordinate2D]) {
        if places.count == 1 {
            show(Self.rect(aroundStation: places[0]))
        } else if let rect = Self.rect(around: places) {
            show(rect)
        }
    }

    /// In the room a card leaves when one is up, and otherwise in all of the map the sheet leaves
    private func show(_ area: MKMapRect) {
        guard serviceMap.card != nil else { return move(to: .rect(area)) }
        subject = .area(area)
        settle()
    }

    /// Frames again what the map was put to show, in the room it has now. A position equal to the one it holds moves
    /// nothing, so the same rect goes in a hair wider every other time.
    private func reframe(_ journey: RouteMapJourney?) {
        camera.isNudged.toggle()
        if let position = statusPosition(nudged: camera.isNudged) { return move(to: position) }
        let rect = journey.flatMap { Self.rect(around: $0.legs.flatMap { $0 }) } ?? Self.israelRect
        move(to: .rect(camera.isNudged ? rect.insetBy(dx: -1, dy: -1) : rect))
    }

    private func move(to next: MapCameraPosition) {
        camera.isFramed = true
        guard !reduceMotion else { return position = next }
        modelCamera.send(to: next) { next, isFirst in
            // A finger may have moved it since
            guard isFirst || camera.isFramed else { return }
            withAnimation(.smooth(duration: 0.6)) { position = next }
        }
    }

    /// What the map shows and how it was put there. Not state: it changes with every frame of a pan.
    @Observable
    fileprivate final class CameraBox {
        /// What the map shows
        @ObservationIgnored var visible: MKMapRect?
        /// The map is where it was last put, not where a finger has moved it since
        @ObservationIgnored var isFramed = true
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

    /// Puts what the card is about where the card doesn't cover it. Runs again when the card changes size.
    private func settle() {
        guard let subject, let cardFrame, !mapFrame.isEmpty else { return }
        // Turned or unfolded since: wherever the tap was, it's somewhere else now
        let turned = settledSize != mapFrame.size
        settledSize = mapFrame.size
        let whole = framedArea
        let slots = Self.slots(around: cardFrame, in: whole)
        switch subject {
        case .area(let area):
            guard let slot = slots.min(by: { Self.scale(of: area, in: $0) < Self.scale(of: area, in: $1) }) else { return }
            move(to: .rect(Self.rect(showing: area, in: slot, of: whole, scale: Self.scale(of: area, in: slot))))
        case .tapped(let place, let point):
            guard turned || cardFrame.insetBy(dx: -16, dy: -16).contains(point),
                let slot = slots.max(by: { min($0.width, $0.height) < min($1.width, $1.height) })
            else { return }
            // At the zoom the map is at
            let scale = serviceMap.metersPerPoint * MKMapPointsPerMeterAtLatitude(place.latitude)
            let spot = MKMapRect(origin: MKMapPoint(place), size: MKMapSize())
            move(to: .rect(Self.rect(showing: spot, in: slot, of: whole, scale: scale)))
            self.subject = .tapped(place, at: CGPoint(x: slot.midX, y: slot.midY))
        }
    }

    /// The part of the map a framed rect is fitted in: all of it but the sheet's side, or the foot the sheet covers
    private var framedArea: CGRect {
        var area = mapFrame
        area.size.height -= bottomInset
        area.size.width -= leadingInset
        // On screen the sheet is on the left, except in a right-to-left language held upright
        if (sheetEdge == .leading) == (layoutDirection == .leftToRight) { area.origin.x += leadingInset }
        return area
    }

    /// The room the card leaves in the map's framed area: under it and beside it, where there's enough of either
    private static func slots(around card: CGRect, in whole: CGRect) -> [CGRect] {
        let gap: CGFloat = 12
        var under = whole
        under.origin.y = card.maxY + gap
        under.size.height = whole.maxY - under.minY
        var beside = whole
        if card.midX > whole.midX {
            beside.size.width = card.minX - gap - whole.minX
        } else {
            beside.origin.x = card.maxX + gap
            beside.size.width = whole.maxX - beside.minX
        }
        let roomy = [under, beside].filter { $0.width >= 100 && $0.height >= 100 }
        return roomy.isEmpty ? [whole] : roomy
    }

    /// Map points to a screen point when the area just fits the slot
    private static func scale(of area: MKMapRect, in slot: CGRect) -> Double {
        max(area.width / slot.width, area.height / slot.height)
    }

    /// The rect to ask the map for, which it fits in `whole`, so that `area` comes out in `slot` at this scale
    private static func rect(showing area: MKMapRect, in slot: CGRect, of whole: CGRect, scale: Double) -> MKMapRect {
        MKMapRect(
            x: area.midX - (slot.midX - whole.minX) * scale, y: area.midY - (slot.midY - whole.minY) * scale,
            width: whole.width * scale, height: whole.height * scale)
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

    /// A station and its surroundings
    private static func rect(aroundStation place: CLLocationCoordinate2D) -> MKMapRect {
        let reach = 4500 * MKMapPointsPerMeterAtLatitude(place.latitude)
        return MKMapRect(origin: MKMapPoint(place), size: MKMapSize()).insetBy(dx: -reach, dy: -reach)
    }

    /// The places with some room around them
    private static func rect(around places: [CLLocationCoordinate2D]) -> MKMapRect? {
        guard let first = places.first else { return nil }
        let bounds = places.dropFirst().reduce(MKMapRect(origin: MKMapPoint(first), size: MKMapSize())) {
            $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize()))
        }
        // A trip between neighbouring stations still shows a few kilometers
        let room = max(bounds.width, bounds.height, 4000 * MKMapPointsPerMeterAtLatitude(first.latitude)) * 0.2
        return bounds.insetBy(dx: -room, dy: -room)
    }

    private struct StatusFocus: Hashable {
        let lines: [String]?
        let update: ServiceUpdate.MapFocus?
        /// The stations of the train's route
        let train: [String]?
        let station: Int?
        let hasLines: Bool
    }

    private struct TrainDrawing: Hashable {
        let key: TrainRoute.Key?
        let metersPerPoint: Double
    }

    /// The line and number of the train whose page is open in the card
    private var openTrain: (line: RailLine, number: Int)? {
        guard let list = router.path.firstIndex(of: .serviceStatus) else { return nil }
        for route in router.path[list...].reversed() {
            switch route {
            case .serviceLineTrain(let lineId, let number):
                return RailLines.lineInForce(lineId).map { ($0, number) }
            case .serviceLine, .serviceUpdate: return nil
            default: continue
            }
        }
        return nil
    }

    /// That train, from the live status
    private var liveTrain: LineTrains.Entry? {
        guard let openTrain else { return nil }
        return serviceMap.status?.line(openTrain.line.id)?.trainList.entries.first { $0.train.trainNumber == openTrain.number }
    }

    private var trainKey: TrainRoute.Key? {
        guard let openTrain,
            let entry = liveTrain ?? lastTrain.flatMap({ $0.train.trainNumber == openTrain.number ? $0 : nil })
        else { return nil }
        return TrainRoute.Key(line: openTrain.line, entry: entry, language: language)
    }

    /// The announced change whose page is open in the card
    private var announced: ServiceUpdate? {
        guard case .serviceUpdate(let id) = router.path.last else { return nil }
        return serviceMap.status?.updates?.first { $0.id == id } ?? lastUpdate.flatMap { $0.id == id ? $0 : nil }
    }

    /// The same, when it has lines to show
    private var openUpdate: ServiceUpdate? { announced.flatMap { $0.lines.isEmpty ? nil : $0 } }

    /// What a change closes, or its lines when that is nothing
    private func area(of update: ServiceUpdate) -> MKMapRect? {
        let stretches = update.lines.flatMap { line in
            update.focusStretches(on: line).flatMap { stretch -> [CLLocationCoordinate2D] in
                guard let from = stretch.first.flatMap(Int.init), let to = stretch.last.flatMap(Int.init) else { return [] }
                return (serviceMap.line(line.id)?.path.coordinates(from: from, to: to) ?? []).map(\.location)
            }
        }
        let stations = update.closedStationIds.compactMap { Int($0).flatMap(serviceMap.coordinate(ofStation:)) }
        let closed = stretches + stations
        if closed.count == 1 { return Self.rect(aroundStation: closed[0]) }
        return Self.rect(
            around: closed.isEmpty
                ? update.lines.flatMap { serviceMap.line($0.id)?.coordinates ?? serviceMap.places(ofLine: $0.id) } : closed)
    }

    /// The lines of the service status page in the card: the open line's, a train's or an announced change's, or else the
    /// rider's own, empty when there are none. Nil while the card has something else.
    private var statusLines: [String]? {
        guard let list = router.path.firstIndex(of: .serviceStatus) else { return nil }
        for route in router.path[list...].reversed() {
            switch route {
            case .serviceLine(let lineId), .serviceLineTrain(let lineId, _):
                return [RailLines.lineInForce(lineId)?.id ?? lineId]
            case .serviceUpdate: return openUpdate?.lines.map(\.id) ?? environment.userLineIds
            default: continue
            }
        }
        return environment.userLineIds
    }

    /// The station whose card is open over that page, or that the open announced change is about
    private var statusStation: Int? {
        statusLines == nil ? nil : (router.statusStationId ?? announced?.loneStationId).flatMap(Int.init)
    }

    /// Its halls, when it has some to turn the map to
    private var statusHalls: StationModel? {
        statusStation.flatMap { StationModel[String($0)] }.flatMap { $0.halls.isEmpty ? nil : $0 }
    }

    /// Where the map goes for the page: tilted to the station's halls, or over the area it is about
    /// - Parameter nudged: a hair off, which nobody sees, for a map that is told to go where it was last put
    private func statusPosition(nudged: Bool = false) -> MapCameraPosition? {
        let (left, right) =
            layoutDirection == .leftToRight ? (mapInsets.leading, mapInsets.trailing) : (mapInsets.trailing, mapInsets.leading)
        let origin = CGPoint(x: mapFrame.minX - left, y: mapFrame.minY - mapInsets.top)
        let size = CGSize(width: mapFrame.width + left + right, height: mapFrame.height + mapInsets.top + mapInsets.bottom)
        let clear = framedArea.offsetBy(dx: -origin.x, dy: -origin.y)
        if let halls = StationHallsView(of: statusHalls, in: clear, of: size) {
            return .camera(halls.camera(clear: clear, farther: nudged ? 1.0001 : 1))
        }
        return statusArea.map { .rect(nudged ? $0.insetBy(dx: -1, dy: -1) : $0) }
    }

    /// Where that station is, those lines are, or the train's route; the whole network when they are none in particular
    private var statusArea: MKMapRect? {
        guard let statusLines else { return nil }
        if let model = statusStation.flatMap({ StationModel[String($0)] }) { return model.surroundings }
        if let place = statusStation.flatMap(serviceMap.coordinate(ofStation:)) { return Self.rect(aroundStation: place) }
        if let area = trainKey.flatMap({ Self.rect(around: $0.route.compactMap { Int($0).flatMap(serviceMap.coordinate(ofStation:)) }) }) {
            return area
        }
        if let area = openUpdate.flatMap(area(of:)) { return area }
        let places = statusLines.flatMap { serviceMap.line($0)?.coordinates ?? serviceMap.places(ofLine: $0) }
        return Self.rect(around: places) ?? Self.israelRect
    }

    /// The card's station, the service status page's, and the two ends of a drag
    private var highlightedStations: Set<Int> {
        var stations = Set<Int>()
        if case .station(let id) = serviceMap.card { stations.insert(id) }
        if let statusStation { stations.insert(statusStation) }
        if let drag = serviceMap.drag {
            stations.insert(drag.originId)
            if let target = drag.targetId { stations.insert(target) }
        }
        return stations
    }

    /// A station dropped on another: they become the planner's pair, and the card opens the trains between them
    private func planTrip(from originId: Int, to destinationId: Int) {
        let (origin, destination) = (String(originId), String(destinationId))
        try? environment.settings.setRoutePlan(RoutePlan(originId: origin, destinationId: destination))
        environment.telemetry.track("map_station_drag_route")
        router.goHome()
        router.open(
            .routeList(RouteListParams(originId: origin, destinationId: destination, time: environment.planner.searchTime())))
    }

    /// What the open route list searches, and how it leaves trains out
    private struct ListKey: Hashable {
        var originId: String
        var destinationId: String
        var time: Date
        var dateType: DateType
        var hideSlowTrains: Bool
        var maxChanges: Int?
    }

    private var listKey: ListKey? {
        let plan = environment.settings.routePlan
        let settings = environment.settings.settings
        // The list shows the planner's stations, whatever it was opened with
        guard
            let params = router.path.lazy.reversed().compactMap({ destination -> RouteListParams? in
                if case .routeList(let params) = destination { params } else { nil }
            }).first, let originId = plan.originId, let destinationId = plan.destinationId, originId != destinationId
        else { return nil }
        return ListKey(
            originId: originId, destinationId: destinationId, time: params.time,
            dateType: environment.planner.dateType, hideSlowTrains: settings.hideSlowTrains,
            maxChanges: settings.maxChanges)
    }

    /// The list's own search, watched alongside it: the train the list opens on
    private func loadListedRoute(_ key: ListKey?) async {
        // The train of the search before stays up until this one's is known, for the map not to swing out and back
        guard let key else {
            listedRoute = nil
            return
        }
        let observation = await environment.routes.prefetchSearch(
            originId: key.originId, destinationId: key.destinationId, time: key.time)
        for await state in observation {
            guard let result = state.data else { continue }
            // The map draws the picked stations' line, so an open station's night trains are dropped before picking:
            // the closest train may be one of them, with none of the asked ones after it
            let data = RouteList.filter(
                RouteList.organize([result]), hideSlowTrains: key.hideSlowTrains, maxChanges: key.maxChanges
            ).filter { item in
                if case .alternativeHeader = item { return false }
                return item.route?.alternative == nil
            }
            let start = RouteList.initialScrollIndex(data, time: key.time, dateType: key.dateType) ?? 0
            listedRoute = data.dropFirst(start).lazy.compactMap(\.route).first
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
    let model: ServiceMapModel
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
                    // The marks of trouble on the lines are the map's, and would be under the route where it runs
                    // through one: where it matters most. They are drawn again here, over it.
                    let badge: CGFloat = model.drawnMetersPerPoint > 600 ? 15 : 20
                    let mark = context.resolve(
                        Text(Image(systemName: "exclamationmark")).font(.system(size: badge * 0.55, weight: .heavy))
                            .foregroundStyle(.white))
                    for trouble in model.badgesOverRoute {
                        guard let center = point(trouble.coordinate) else { continue }
                        let circle = Path(
                            ellipseIn: CGRect(x: center.x - badge / 2, y: center.y - badge / 2, width: badge, height: badge))
                        context.fill(circle, with: .color(trouble.level.fill.color))
                        context.stroke(circle, with: .color(.white), lineWidth: badge / 10)
                        context.draw(mark, at: center)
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
        let finest = model.metersPerPoint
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
        let tracks = RailwayNetwork.current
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
