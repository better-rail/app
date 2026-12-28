import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// `components/disruption-map.tsx`: where on the line the disruption is. RN draws its schematic rail map focused on
/// the stretch; here it is laid over Apple's map along the real tracks: the line in its colour, the part without service
/// a grey and white dashed one with a "!" on its stations, as on the line's strip, and a station past each end where
/// trains call as usual. Skipped stations apart from each other are each a part of their own. A picture, not a control:
/// it takes no touches.
struct DisruptionMap: View {
    let lineId: String
    let section: DisruptionSection
    let kind: DisruptionKind

    @Environment(\.appLanguage) private var language
    @Environment(\.appTheme) private var theme

    private static let height: CGFloat = 300
    /// Room around the outermost marks for their names
    private static let margin = CGSize(width: 40, height: 36)
    /// The bottom of the map, where Apple's logo and legal link are
    private static let attributionHeight: CGFloat = 24
    /// The closest the map gets: a lone station is shown with what is around it
    private static let minSpanMetres: Double = 5000
    /// Marks of running stations closer than this are left out
    private static let minMarkDistance: CGFloat = 24
    private static let nameSize: CGFloat = 12

    private struct Stop: Identifiable {
        let id: String
        let name: String
        let coordinate: CLLocationCoordinate2D
        /// The disruption names it
        let isAffected: Bool
        /// An end of the stretch or the station past it: from its mark to the middle of its name
        var nameOffset: CGSize?
    }

    private struct Picture {
        var line: [CLLocationCoordinate2D] = []
        var stretches: [[CLLocationCoordinate2D]] = []
        var stops: [Stop] = []
        var region: MKMapRect = .world
    }

    /// Trains don't run the stretch, or don't call along it
    private var isOutOfService: Bool { kind == .skippedStops || kind == .cancellations || kind.closesTheLine }

    var body: some View {
        // A map with nothing to show takes no room
        if let route {
            GeometryReader { geometry in
                if geometry.size.width > 0 {
                    map(picture(of: route, in: geometry.size))
                }
            }
            .frame(height: Self.height)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // A new stretch is a new picture: the map keeps its first position otherwise
            .id(section)
        }
    }

    private func map(_ picture: Picture) -> some View {
        let color = RailLines.line(lineId)?.fill.color ?? .gray
        return Map(initialPosition: .rect(picture.region), interactionModes: []) {
            if picture.line.count > 1 {
                MapPolyline(coordinates: picture.line)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            ForEach(Array(picture.stretches.enumerated()), id: \.offset) { _, stretch in
                if isOutOfService {
                    MapPolyline(coordinates: stretch)
                        .stroke(Color(white: 0.3), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: stretch)
                        .stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    // MapKit draws a dashed line at twice the width and the dash lengths it is given
                    MapPolyline(coordinates: stretch)
                        .stroke(
                            Color(white: 0.6),
                            style: StrokeStyle(lineWidth: 3, lineCap: .butt, lineJoin: .round, dash: [4, 4]))
                } else {
                    MapPolyline(coordinates: stretch)
                        .stroke(.white, style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: stretch)
                        .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                }
            }
            ForEach(picture.stops) { stop in
                Annotation("", coordinate: stop.coordinate, anchor: .center) {
                    mark(stop, color: color)
                        .overlay {
                            if let offset = stop.nameOffset { name(of: stop).offset(offset) }
                        }
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }

    @ViewBuilder private func mark(_ stop: Stop, color: Color) -> some View {
        if stop.isAffected {
            DisruptionBadge(size: 16)
        } else {
            Circle()
                .fill(.white)
                .frame(width: 14, height: 14)
                .overlay { Circle().strokeBorder(color, lineWidth: 4) }
        }
    }

    private func name(of stop: Stop) -> some View {
        Text(stop.name)
            .font(.heebo(Self.nameSize, weight: stop.isAffected ? .bold : .medium))
            .foregroundStyle(stop.isAffected ? theme.colors.text : theme.colors.label)
            .frame(width: Self.size(ofName: stop.name).width, height: Self.size(ofName: stop.name).height)
            .background(theme.colors.tertiaryBackground.color.opacity(0.9), in: .rect(cornerRadius: 5, style: .continuous))
            .fixedSize()
            .dynamicTypeSize(.large)
    }

    private static func size(ofName name: String) -> CGSize {
        let font = UIFont(name: FontName.heebo(.bold), size: nameSize) ?? .boldSystemFont(ofSize: nameSize)
        return CGSize(width: ceil((name as NSString).size(withAttributes: [.font: font]).width) + 12, height: 19)
    }

    /// The stations of the picture, in the line's order
    private struct Route {
        /// The line's stations where trains call, the affected ones, and the ends of the stretch
        var stationIds: [String]
        var affected: Set<String>
        /// The parts that are drawn differently from the rest of the line
        var stretches: [[String]]
        /// The stations at the ends of the affected ones
        var ends: Set<String>
        /// The stations trains call at past the ends of the affected ones
        var neighbours: [String]
    }

    /// Nil when the line hasn't the stations
    private var route: Route? {
        guard let line = RailLines.line(lineId) else { return nil }
        let affected = Set(section.stationIds)
        let calling = Set(line.stops(status: nil, on: .forLine(lineId)).map(\.stationId))
        let along = line.stationIds.filter {
            affected.contains($0) || calling.contains($0) || $0 == section.fromStationId || $0 == section.toStationId
        }
        // The affected stations' rows of neighbours
        var rows: [ClosedRange<Int>] = []
        for index in along.indices where affected.contains(along[index]) {
            if let last = rows.last, last.upperBound == index - 1 {
                rows[rows.count - 1] = last.lowerBound...index
            } else {
                rows.append(index...index)
            }
        }
        guard let first = rows.first?.lowerBound, let last = rows.last?.upperBound else { return nil }
        // Skipped stations are out of reach from the last call to the next; a closed stretch is between its ends
        var stretches = rows.map { max($0.lowerBound - 1, 0)...min($0.upperBound + 1, along.count - 1) }
        if kind != .skippedStops {
            rows = [first...last]
            let ends = [section.fromStationId, section.toStationId].compactMap(along.firstIndex) + [first, last]
            stretches = [(ends.min() ?? first)...(ends.max() ?? last)]
        }
        return Route(
            stationIds: along, affected: affected, stretches: stretches.map { Array(along[$0]) },
            ends: Set(rows.flatMap { [along[$0.lowerBound], along[$0.upperBound]] }),
            neighbours: rows.flatMap { [$0.lowerBound - 1, $0.upperBound + 1] }.filter(along.indices.contains).map { along[$0] })
    }

    private func picture(of route: Route, in size: CGSize) -> Picture {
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
        picture.line = track(RailLines.line(lineId)?.stationIds ?? [])
        picture.stretches = route.stretches.map(track).filter { $0.count > 1 }
        picture.stops = route.stationIds.compactMap { id in
            guard let place = stop(id) else { return nil }
            let coordinate = network?.trackCoordinate(ofStation: place.id) ?? place.coordinate
            return Stop(
                id: id, name: stations[id]?.shortName(in: language) ?? "", coordinate: coordinate.location,
                isAffected: route.affected.contains(id))
        }
        // The affected ones on top
        picture.stops = picture.stops.filter { !$0.isAffected } + picture.stops.filter(\.isAffected)

        // Framed with room around for the names
        let isNeeded = { (stop: Stop) in stop.isAffected || route.neighbours.contains(stop.id) }
        let points = (picture.stops.filter(isNeeded).map(\.coordinate) + picture.stretches.joined()).map(MKMapPoint.init)
        guard let first = points.first else { return picture }
        let rect = points.dropFirst().reduce(MKMapRect(origin: first, size: MKMapSize(width: 0, height: 0))) {
            $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0)))
        }
        let minSpan = Self.minSpanMetres * MKMapPointsPerMeterAtLatitude(first.coordinate.latitude)
        /// Map points to a point of the screen
        let scale = max(
            rect.width / (size.width - Self.margin.width * 2), rect.height / (size.height - Self.margin.height * 2),
            minSpan / size.height)
        picture.region = MKMapRect(
            x: rect.midX - size.width * scale / 2, y: rect.midY - size.height * scale / 2, width: size.width * scale,
            height: size.height * scale)

        func onScreen(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
            let point = MKMapPoint(coordinate)
            return CGPoint(x: (point.x - picture.region.minX) / scale, y: (point.y - picture.region.minY) / scale)
        }
        // The line's other stations are marked too, but for ones on top of each other, as in Tel Aviv
        let places = picture.stops.map { (id: $0.id, point: onScreen($0.coordinate)) }
        picture.stops = zip(picture.stops, places).filter { stop, place in
            isNeeded(stop)
                || !places.contains {
                    $0.id != place.id
                        && hypot($0.point.x - place.point.x, $0.point.y - place.point.y) < Self.minMarkDistance
                }
        }.map(\.0)
        // The affected ones' names first, should there not be room for all
        let named =
            picture.stops.indices.filter { route.ends.contains(picture.stops[$0].id) }
            + picture.stops.indices.filter { route.neighbours.contains(picture.stops[$0].id) }
        let marks = named.map { onScreen(picture.stops[$0].coordinate) }
        let centers = MapLabelLayout.centers(
            of: zip(named, marks).map { ($1, Self.size(ofName: picture.stops[$0].name)) },
            marks: picture.stops.map { onScreen($0.coordinate) }, line: Self.filled(picture.line.map(onScreen)),
            in: CGRect(x: 4, y: 4, width: size.width - 8, height: size.height - 4 - Self.attributionHeight))
        for (index, (mark, center)) in zip(named, zip(marks, centers)) {
            guard let center else { continue }
            picture.stops[index].nameOffset = CGSize(width: center.x - mark.x, height: center.y - mark.y)
        }
        return picture
    }

    /// The points of a path with more between the ones far apart
    private static func filled(_ path: [CGPoint], step: CGFloat = 5) -> [CGPoint] {
        zip(path, path.dropFirst()).flatMap { from, to in
            let count = max(1, Int(hypot(to.x - from.x, to.y - from.y) / step))
            return (0..<count).map { index in
                let part = CGFloat(index) / CGFloat(count)
                return CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
            }
        }
    }
}

#if DEBUG
#Preview("Disruption map") {
    if let section = StatusFixtures.snapshot.line("6")?.disruptions.first?.section {
        DisruptionMap(lineId: "6", section: section, kind: .suspension)
            .padding()
            .appLanguage(.english)
    }
}
#endif
