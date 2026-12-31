import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// The train whose page is open beside the unfolded Duo's map, as that map draws it: its scheduled route in grey, over
/// it the line's colour where the train (and any replacement) runs without passing stations it was due at, and the
/// names of its ends and of the stations it passes. `ServiceStatusMap` draws the same on a phone.
struct TrainRoute {
    /// What it is drawn from, by the ids of stations: a new delay draws nothing anew
    struct Key: Hashable {
        let lineId: String
        let route: [String]
        let running: [[String]]
        let calling: [[String]]
        let passed: [String]
        let language: AppLanguage

        init(line: RailLine, entry: LineTrains.Entry, language: AppLanguage) {
            lineId = line.id
            route = entry.route(on: line)
            running = entry.runningSegments(on: line)
            calling = entry.callingSegments(on: line)
            passed = entry.passedStops(on: line)
            self.language = language
        }
    }

    let key: Key
    let color: Color
    let whole: [CLLocationCoordinate2D]
    let runs: [[CLLocationCoordinate2D]]
    private(set) var endpoints: [MapEndpoint]

    init?(_ key: Key) {
        guard let stations = try? Stations.current.get(), let line = RailLines.line(key.lineId) else { return nil }
        let network = RailwayNetwork.current
        func stop(_ id: String) -> (id: Int, coordinate: TrackCoordinate)? {
            guard let number = Int(id), let station = stations[id] else { return nil }
            return (
                number,
                network?.trackCoordinate(ofStation: number)
                    ?? TrackCoordinate(latitude: station.lat, longitude: station.lon)
            )
        }
        func track(_ ids: [String]) -> [CLLocationCoordinate2D] {
            let stops = ids.compactMap(stop)
            return (network?.line(through: stops) ?? stops.map(\.coordinate)).map(\.location)
        }
        let whole = track(key.route)
        guard whole.count > 1 else { return nil }
        let color = line.fill.color
        func ends(_ ids: [String]) -> [String] { [ids.first, ids.last].compactMap(\.self) }
        // A lone stop amid stations it passes has no track in the line's colour to show it
        let lone = key.calling.filter { $0.count == 1 }.flatMap(\.self)
        let marks: [(id: String, ring: MapEndpoint.Ring)] =
            (key.running.isEmpty
                ? ends(key.route).map { ($0, .closed) } : (key.running.flatMap(ends) + lone).map { ($0, .line(color)) })
            // After the ends, which choose the places of their names first
            + key.passed.map { ($0, .passed) }
        var seen = Set<String>()
        self.key = key
        self.color = color
        self.whole = whole
        runs = key.calling.map(track).filter { $0.count > 1 }
        endpoints = marks.filter { seen.insert($0.id).inserted }.compactMap { id, ring in
            guard let coordinate = stop(id)?.coordinate.location, let name = stations[id]?.shortName(in: key.language)
            else { return nil }
            return MapEndpoint(id: id, text: name, coordinate: coordinate, ring: ring)
        }
    }

    /// The stations it marks and names itself
    var stationIds: Set<Int> { Set(endpoints.compactMap { Int($0.id) }) }

    /// Puts the names where they are clear of the track and of each other with the map at a zoom
    mutating func placeNames(metersPerPoint: Double) {
        guard let frame = StillMapFrame(around: whole, metersPerPoint: metersPerPoint) else { return }
        for index in endpoints.indices { endpoints[index].labelOffset = nil }
        endpoints = frame.labelled(endpoints, clearOf: [whole], top: 0)
    }
}

struct TrainRouteLayer: MapContent {
    let route: TrainRoute
    let model: ServiceMapModel
    /// The station the map is on, whose mark is larger
    let focus: Int?
    let isDark: Bool
    let camera: StationModelCamera

    private struct Run: Identifiable {
        let id: String
        let coordinates: [CLLocationCoordinate2D]
    }

    var body: some MapContent {
        // Bolder than the lines of the network behind it, like a phone's map of one train
        let width = model.stroke.width + 1.8
        // Under a fresh id each time the network's lines are drawn again, as the map puts what's new on top
        let step = model.overlayStep
        ForEach([step], id: \.self) { _ in
            MapPolyline(coordinates: route.whole)
                .stroke(
                    Color.closedTrack(isDark: isDark),
                    style: StrokeStyle(lineWidth: width - 0.4, lineCap: .round, lineJoin: .round))
        }
        ForEach(route.runs.enumerated().map { Run(id: "\(step)/\($0)", coordinates: $1) }) { run in
            MapPolyline(coordinates: run.coordinates)
                .stroke(route.color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        MapEndpointsLayer(
            endpoints: route.endpoints.map {
                var endpoint = $0
                endpoint.isFocused = focus != nil && Int($0.id) == focus
                return endpoint
            }, isDark: isDark, camera: camera)
    }
}
