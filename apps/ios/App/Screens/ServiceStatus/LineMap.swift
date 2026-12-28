import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// A single train on Apple Maps in the muted tint of the Duo's home map (`RouteMapPane`): the line in its
/// colour where trains run, grey where they don't, and endpoint rings with labels placed clear of the track and edges.
/// Polylines sit at `.aboveRoads` (above the veil, under Apple's city names) so city names stay readable.
struct LineMap: View {
    let line: RailLine
    let baseRoute: [String]
    let runningSegments: [[String]]
    /// The parts of those it runs without passing stations it was due at
    let callingSegments: [[String]]
    /// Where the train runs through without calling
    let passedStops: [String]

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    static let height: CGFloat = 300
    private static let telAviv: Set<String> = ["3600", "3700", "4600", "4900"]

    /// One train on its page: its scheduled route in grey, and where it (and any replacement) runs in the line's colour,
    /// but for the stretches where it passes stations it was due at.
    init(line: RailLine, entry: LineTrains.Entry) {
        self.line = line
        self.baseRoute = entry.route(on: line)
        self.runningSegments = entry.runningSegments(on: line)
        self.callingSegments = entry.callingSegments(on: line)
        self.passedStops = entry.passedStops(on: line)
    }

    private struct Picture {
        var base: [CLLocationCoordinate2D] = []
        var runs: [[CLLocationCoordinate2D]] = []
        var endpoints: [MapEndpoint] = []
        var region: MKMapRect = .world
    }

    private struct MapKey: Hashable {
        let lineId: String
        let baseRoute: [String]
        let runningSegments: [[String]]
        let passedStops: [String]
        let language: AppLanguage
        let size: CGSize
    }

    var body: some View {
        GeometryReader { geometry in
            if geometry.size.width >= 150 {
                let key = MapKey(
                    lineId: line.id, baseRoute: baseRoute, runningSegments: runningSegments,
                    passedStops: passedStops, language: language, size: geometry.size)
                map(picture(in: geometry.size)).id(key)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func map(_ picture: Picture) -> some View {
        let color = line.fill.color
        let grey = Color.closedTrack(isDark: colorScheme == .dark)
        return Map(initialPosition: .rect(picture.region), interactionModes: []) {
            if picture.base.count > 1 {
                MapPolyline(coordinates: picture.base)
                    .stroke(grey, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .mapOverlayLevel(level: .aboveRoads)
            }
            ForEach(Array(picture.runs.enumerated()), id: \.offset) { _, run in
                MapPolyline(coordinates: run)
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    .mapOverlayLevel(level: .aboveRoads)
            }
            MapEndpointsLayer(endpoints: picture.endpoints, isDark: colorScheme == .dark)
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }

    private func picture(in size: CGSize) -> Picture {
        guard let stations = try? Stations.current.get() else { return Picture() }
        let network = RailwayNetwork.current
        func stop(_ id: String) -> (id: Int, coordinate: TrackCoordinate)? {
            guard let number = Int(id), let station = stations[id] else { return nil }
            let coordinate =
                network?.trackCoordinate(ofStation: number)
                ?? TrackCoordinate(latitude: station.lat, longitude: station.lon)
            return (number, coordinate)
        }
        func track(_ ids: [String]) -> [CLLocationCoordinate2D] {
            let stops = ids.compactMap(stop)
            return (network?.line(through: stops) ?? stops.map(\.coordinate)).map(\.location)
        }

        var picture = Picture()
        picture.base = track(baseRoute)
        picture.runs = callingSegments.map(track).filter { $0.count > 1 }
        picture.endpoints = endpoints(stations: stations, stop: stop)

        let coordinates = picture.base + picture.runs.joined() + picture.endpoints.map(\.coordinate)
        guard let frame = StillMapFrame(fitting: coordinates, in: size, topInset: 0) else { return picture }
        picture.region = frame.region
        picture.endpoints = frame.labelled(picture.endpoints, clearOf: [picture.base], top: 0)
        return picture
    }

    /// Endpoints of every running stretch (or the line's ends when nothing runs), collapsing Tel Aviv stations to one.
    private func endpoints(
        stations: Stations, stop: (String) -> (id: Int, coordinate: TrackCoordinate)?
    ) -> [MapEndpoint] {
        let candidates: [(id: String, isRunning: Bool)] =
            if runningSegments.isEmpty {
                [baseRoute.first, baseRoute.last].compactMap(\.self).map { ($0, false) }
            } else {
                runningSegments.flatMap { [$0.first, $0.last].compactMap(\.self) }.map { ($0, true) }
                    // A lone stop amid stations it passes has no track in the line's colour to show it
                    + callingSegments.filter { $0.count == 1 }.flatMap(\.self).map { ($0, true) }
            }
        let telAvivName = Localized.string("serviceStatus.cities.telAviv")
        var found: [MapEndpoint] = []
        var hasTelAviv = false
        for candidate in candidates {
            let isTelAviv = Self.telAviv.contains(candidate.id)
            if isTelAviv, hasTelAviv { continue }
            hasTelAviv = hasTelAviv || isTelAviv
            let endpointId = isTelAviv ? "tel-aviv" : candidate.id
            guard !found.contains(where: { $0.id == endpointId }), let located = stop(candidate.id) else { continue }
            let name = isTelAviv ? telAvivName : (stations[candidate.id]?.shortName(in: language) ?? "")
            guard !name.isEmpty else { continue }
            found.append(
                MapEndpoint(
                    id: endpointId, text: name, coordinate: located.coordinate.location,
                    ring: candidate.isRunning ? .line(line.fill.color) : .closed))
        }
        // After the ends, which choose the places of their names first
        for id in passedStops {
            guard let located = stop(id), let name = stations[id]?.shortName(in: language) else { continue }
            found.append(MapEndpoint(id: id, text: name, coordinate: located.coordinate.location, ring: .passed))
        }
        return found
    }
}
