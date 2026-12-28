import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// `components/disruption-map.tsx`: where on the line the disruption is. RN draws its schematic rail map focused on
/// the stretch; here the stretch is laid over Apple's map along the real tracks, in the line's colour, with the rest of
/// the line faded and the stations the disruption names marked. A picture, not a control: it takes no touches.
struct DisruptionMap: View {
    let lineId: String
    let section: DisruptionSection
    /// No train runs on the stretch: drawn dotted
    var isClosure = false

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    private struct Stop: Identifiable {
        let id: String
        let name: String
        let coordinate: CLLocationCoordinate2D
        let isEnd: Bool
    }

    private struct Picture {
        var line: [CLLocationCoordinate2D] = []
        /// The parts of the line the disruption names: more than one when trains skip stations apart from each other
        var parts: [[CLLocationCoordinate2D]] = []
        var stops: [Stop] = []
        var region: MKMapRect = .world
    }

    var body: some View {
        let picture = picture
        let color = RailLines.line(lineId)?.fill.color ?? .gray
        if !picture.stops.isEmpty {
            Map(initialPosition: .rect(picture.region), interactionModes: []) {
                if picture.line.count > 1 {
                    MapPolyline(coordinates: picture.line)
                        .stroke(color.opacity(0.35), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                ForEach(Array(picture.parts.enumerated()), id: \.offset) { _, part in
                    MapPolyline(coordinates: part)
                        .stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: part)
                        .stroke(
                            color,
                            style: isClosure
                                // Broken where no train runs. MapKit draws a dashed line at twice the width and the
                                // dash lengths it is given.
                                ? StrokeStyle(lineWidth: 3, lineCap: .butt, lineJoin: .round, dash: [3.5, 2.5])
                                : StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
                ForEach(picture.stops) { stop in
                    Annotation(stop.isEnd ? stop.name : "", coordinate: stop.coordinate, anchor: .center) {
                        Circle()
                            .fill(.white)
                            .frame(width: stop.isEnd ? 14 : 10, height: stop.isEnd ? 14 : 10)
                            .overlay { Circle().strokeBorder(color, lineWidth: stop.isEnd ? 4 : 3) }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .frame(height: 170)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // A new stretch is a new picture: the map keeps its first position otherwise
            .id(section)
        }
    }

    private var picture: Picture {
        guard let stations = try? Stations.current.get() else { return Picture() }
        let network = RailwayNetwork.current
        func stop(_ id: String) -> (id: Int, coordinate: TrackCoordinate)? {
            guard let number = Int(id), let station = stations[id] else { return nil }
            return (number, TrackCoordinate(latitude: station.lat, longitude: station.lon))
        }
        func track(_ ids: [String]) -> [CLLocationCoordinate2D] {
            let stops = ids.compactMap(stop)
            return (network?.line(through: stops) ?? stops.map(\.coordinate)).map(\.location)
        }

        var picture = Picture()
        let line = RailLines.line(lineId)
        picture.line = track(line?.stationIds ?? [])
        // Between two parts trains call as usual, so the line stays faded there
        picture.parts = (line?.rows(of: section.stationIds) ?? []).filter { $0.count > 1 }.map(track)
        let ends = [section.fromStationId, section.toStationId]
        picture.stops = section.stationIds.compactMap { id in
            guard let place = stop(id) else { return nil }
            let coordinate = network?.trackCoordinate(ofStation: place.id) ?? place.coordinate
            return Stop(
                id: id, name: stations[id]?.shortName(in: language) ?? "", coordinate: coordinate.location,
                isEnd: ends.contains(id))
        }
        // Just what the disruption names, with room around it for the stations' names
        let points = (picture.parts.joined() + picture.stops.map(\.coordinate)).map(MKMapPoint.init)
        guard let first = points.first else { return picture }
        let rect = points.dropFirst().reduce(MKMapRect(origin: first, size: MKMapSize(width: 0, height: 0))) {
            $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0)))
        }
        let metre = MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        let margin = max(max(rect.width, rect.height) * 0.18, 2000 * metre)
        picture.region = rect.insetBy(dx: -margin, dy: -margin)
        return picture
    }
}

#if DEBUG
#Preview("Disruption map") {
    if let section = StatusFixtures.snapshot.line("6")?.disruptions.first?.section {
        DisruptionMap(lineId: "6", section: section, isClosure: true)
            .padding()
            .appLanguage(.english)
    }
}
#endif
