import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// The unfolded iPhone Duo's backdrop: Israel on Apple Maps, with the route whose details are open drawn on it, or
/// otherwise the planned trip's next train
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
    @State private var mapSize = CGSize.zero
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

        MapReader { proxy in
        Map(position: $position) {
            if let journey {
                ForEach(journey.legs.indices, id: \.self) { index in
                    MapPolyline(coordinates: journey.legs[index])
                        .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                ForEach(journey.stops) { stop in
                    if stop.isMajor {
                        Annotation(stop.name, coordinate: stop.coordinate) {
                            StationDot(color: color, size: 14)
                        }
                    } else {
                        Annotation("", coordinate: stop.coordinate) {
                            StationDot(color: color, size: 8)
                        }
                        .annotationTitles(.hidden)
                    }
                }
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
        .onGeometryChange(for: CGSize.self) { $0.size } action: { mapSize = $0 }
        .onMapCameraChange(frequency: .continuous) {
            camera.latest = $0.camera
            // A hundred points down the middle of the map
            if let top = proxy.convert(CGPoint(x: mapSize.width / 2, y: mapSize.height / 2 - 50), from: .local),
                let bottom = proxy.convert(CGPoint(x: mapSize.width / 2, y: mapSize.height / 2 + 50), from: .local)
            {
                let meters = MKMapPoint(top).distance(to: MKMapPoint(bottom))
                if meters > 0 { camera.metersPerPoint = meters / 100 }
            }
        }
        }
        .onChange(of: isSheetLowered) { slide() }
        // Turned, or the sheet across its foot drawn to another height: the map has other room, and what it was put
        // to show is framed again in it. A map a finger has moved since stays where it was moved to. Once the layout
        // has settled: partway through a turn the room is a sliver, and the map would zoom out to fit in it.
        .task(id: [bottomInset, mapSize.width, mapSize.height]) {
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
        guard isSlid || mapSize.width > mapSize.height else { return }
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
    private final class CameraBox {
        var latest: MapCamera?
        /// At the zoom the map is at
        var metersPerPoint = 380.0
        /// Which of the two rects `reframe` last put in
        var isNudged = false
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

private struct StationDot: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(color)
            .stroke(.white, lineWidth: size > 10 ? 2.5 : 1.5)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.2), radius: 1.5, y: 0.5)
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
            legs = route.trains.map { train in
                [train.originStationId]
                    + train.stopStations.compactMap { $0.cancelled ? nil : $0.stationId }
                    + [train.destinationStationId]
            }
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
    }
}
