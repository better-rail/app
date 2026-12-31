import BetterRailUI
import MapKit
import SwiftUI

// What the still maps of the status pages share: the camera that fits lines in the room a sheet leaves, and the ends of
// the lines with their names.

/// The part of the world a still map shows to fit some places, clear of its margins, the bar over it and MapKit's credit
struct StillMapFrame: Sendable {
    let region: MKMapRect
    /// What the places span
    let bounds: MKMapRect
    let size: CGSize
    /// Map points to a point on screen
    private let scale: Double

    static let margin = CGSize(width: 48, height: 32)
    private static let attributionHeight: CGFloat = 26
    static let minSpanMetres: Double = 6000

    /// - Parameter topInset: what covers the top of the map; the places stay at least 12 pt below it
    init?(fitting coordinates: some Sequence<CLLocationCoordinate2D>, in size: CGSize, topInset: CGFloat) {
        guard let rect = MKMapRect(around: coordinates) else { return nil }
        self.init(fitting: rect, in: size, topInset: topInset)
    }

    /// - Parameter minSpan: the least the map shows from top to bottom, in meters
    init?(fitting rect: MKMapRect, in size: CGSize, topInset: CGFloat, minSpan: Double = minSpanMetres) {
        guard size.width > 0, size.height > 0 else { return nil }
        let middle = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        let minSpan = minSpan * MKMapPointsPerMeterAtLatitude(middle.latitude)
        let extraHeight = max(0, topInset + 12 - Self.margin.height)
        let usableWidth = max(size.width - Self.margin.width * 2, 1)
        let usableHeight = max(size.height - extraHeight - Self.margin.height * 2 - Self.attributionHeight, 1)
        let scale = max(rect.width / usableWidth, rect.height / usableHeight, minSpan / size.height)
        let centerY = rect.midY + ((Self.attributionHeight - extraHeight) / 2) * scale
        bounds = rect
        self.size = size
        self.scale = scale
        region = MKMapRect(
            x: rect.midX - size.width * scale / 2, y: centerY - size.height * scale / 2,
            width: size.width * scale, height: size.height * scale)
    }

    /// Some places on a map at a zoom of its own, with room on every side for their names
    init?(around coordinates: [CLLocationCoordinate2D], metersPerPoint: Double) {
        guard let rect = MKMapRect(around: coordinates) else { return nil }
        self.init(around: rect, metersPerPoint: metersPerPoint)
    }

    /// - Parameter width: how wide a map has them in its middle, for the names to stay on it; nil for as wide as they need
    init?(around rect: MKMapRect, metersPerPoint: Double, width: CGFloat? = nil) {
        guard metersPerPoint > 0 else { return nil }
        bounds = rect
        let middle = MKMapPoint(x: bounds.midX, y: bounds.midY).coordinate
        scale = metersPerPoint * MKMapPointsPerMeterAtLatitude(middle.latitude)
        var side: CGFloat = 300
        if let width { side = max(0, (width - rect.width / scale) / 2) }
        region = bounds.insetBy(dx: -side * scale, dy: -100 * scale)
        size = CGSize(width: region.width / scale, height: region.height / scale)
    }

    var metersPerPoint: Double {
        scale / MKMapPointsPerMeterAtLatitude(MKMapPoint(x: region.midX, y: region.midY).coordinate.latitude)
    }

    /// The ends with the places of their names, clear of the lines, of each other and of the `top` of the map
    func labelled(
        _ endpoints: [MapEndpoint], clearOf paths: [[CLLocationCoordinate2D]], top: CGFloat
    ) -> [MapEndpoint] {
        let marks = endpoints.map { onScreen($0.coordinate) }
        let labelTop = max(6, top)
        let bounds = CGRect(x: 6, y: labelTop, width: size.width - 12, height: size.height - labelTop - Self.attributionHeight)
        let centers = MapLabelLayout.centers(
            of: zip(marks, endpoints).map { ($0, $1.labelSize) },
            marks: marks, line: paths.flatMap { Self.filled($0.map(onScreen)) }, in: bounds, markSize: 18,
            markWidth: MapEndpointsLayer.diameter)
        var placed = endpoints
        for index in placed.indices {
            guard let center = centers[index] else { continue }
            placed[index].labelOffset = CGSize(width: center.x - marks[index].x, height: center.y - marks[index].y)
        }
        return placed
    }

    private func onScreen(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
        let point = MKMapPoint(coordinate)
        return CGPoint(x: (point.x - region.minX) / scale, y: (point.y - region.minY) / scale)
    }

    /// Points along the path spaced closely enough that a placed label can't slip over a segment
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

extension MKMapRect {
    init?(around coordinates: some Sequence<CLLocationCoordinate2D>) {
        let points = coordinates.map(MKMapPoint.init)
        guard let first = points.first else { return nil }
        self = points.dropFirst().reduce(MKMapRect(origin: first, size: MKMapSize())) {
            $0.union(MKMapRect(origin: $1, size: MKMapSize()))
        }
    }
}

/// Where a line, or a stretch of one, ends: a ring on the track and the station's name beside it
struct MapEndpoint: Identifiable {
    enum Ring {
        case line(Color)
        /// The end of several lines
        case shared
        /// No train runs there
        case closed
        /// The train runs through without calling: a smaller mark than an end's, on running track
        case passed
    }

    let id: String
    let text: String
    let coordinate: CLLocationCoordinate2D
    var ring: Ring
    /// The one the map is on: its ring is larger, to show on a line drawn broad up close
    var isFocused = false
    let labelSize: CGSize
    /// From the ring to the middle of the name; nil when there is no clear place for it
    var labelOffset: CGSize?
    var opacity: Double = 1
    /// How it was in the picture before, while that fades
    var past: Past?

    struct Past {
        let ring: Ring
        let diameter: CGFloat
        let labelOffset: CGSize?
        /// How far it is on its way from there, from 0 to 1
        let progress: Double
    }

    var diameter: CGFloat { MapEndpointsLayer.diameter * (isFocused ? 1.7 : ring.isPassed ? 0.85 : 1) }

    /// On its way from how it was: the ring grows or shrinks, and the name goes over to its new place
    func coming(from old: MapEndpoint, progress: Double) -> MapEndpoint {
        var endpoint = self
        endpoint.past = Past(ring: old.ring, diameter: old.diameter, labelOffset: old.labelOffset, progress: progress)
        return endpoint
    }

    init(id: String, text: String, coordinate: CLLocationCoordinate2D, ring: Ring) {
        self.id = id
        self.text = text
        self.coordinate = coordinate
        self.ring = ring
        let font = UIFont(name: FontName.heebo(.bold), size: ring.fontSize) ?? .boldSystemFont(ofSize: ring.fontSize)
        let measured = (text as NSString).size(withAttributes: [.font: font])
        labelSize = CGSize(width: ceil(measured.width) + 8, height: ceil(measured.height) + 4)
    }
}

extension MapEndpoint.Ring {
    var isPassed: Bool { if case .passed = self { true } else { false } }
    var fontSize: CGFloat { isPassed ? 12 : 15 }
}

struct MapEndpointsLayer: MapContent {
    let endpoints: [MapEndpoint]
    let isDark: Bool
    /// Close up, the station the map is on has its buildings for a mark, where it has a model
    var camera: StationModelCamera?
    nonisolated static let diameter: CGFloat = 11

    var body: some MapContent {
        let ink: Color = isDark ? .white : Color(white: 0.1)
        let halo: Color = isDark ? .black : .white
        let standing = endpoints.filter(isStanding)
        ForEach(standing) { endpoint in
            if let camera, let model = StationModel[endpoint.id] {
                StationModelMark(model: model, name: endpoint.text, camera: camera)
            }
        }
        let endpoints = endpoints.filter { !isStanding($0) }
        // Clear collision zones keep Apple's own labels out from under our endpoint names
        ForEach(endpoints) { endpoint in
            if let offset = endpoint.labelOffset {
                Annotation("", coordinate: endpoint.coordinate, anchor: .center) {
                    Color.clear
                        .frame(width: endpoint.labelSize.width + 20, height: endpoint.labelSize.height + 16)
                        .offset(offset)
                }
                .annotationTitles(.hidden)
            }
        }
        ForEach(endpoints) { endpoint in
            let past = endpoint.past
            let progress = past?.progress ?? 1
            let diameter = past.map { $0.diameter + (endpoint.diameter - $0.diameter) * progress } ?? endpoint.diameter
            let color = color(of: endpoint.ring, ink: ink)
            let nameMoves = past.map { $0.labelOffset != endpoint.labelOffset } ?? false
            Annotation("", coordinate: endpoint.coordinate, anchor: .center) {
                Circle()
                    .fill(isDark ? Color(white: 0.14) : .white)
                    .frame(width: diameter, height: diameter)
                    .overlay {
                        Circle().strokeBorder(
                            past.map { self.color(of: $0.ring, ink: ink).mix(with: color, by: progress) } ?? color,
                            lineWidth: diameter * 0.27)
                    }
                    .overlay {
                        if let past, nameMoves {
                            name(endpoint.text, ring: past.ring, at: past.labelOffset, ink: ink, halo: halo).opacity(1 - progress)
                        }
                    }
                    .overlay {
                        name(endpoint.text, ring: endpoint.ring, at: endpoint.labelOffset, ink: ink, halo: halo)
                            .opacity(nameMoves ? progress : 1)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .opacity(endpoint.opacity)
            }
            .annotationTitles(.hidden)
        }
    }

    /// Not where no train stops, which the ring tells
    private func isStanding(_ endpoint: MapEndpoint) -> Bool {
        guard endpoint.isFocused, let camera, camera.standing.contains(endpoint.id) else { return false }
        return switch endpoint.ring {
        case .line, .shared: true
        case .closed, .passed: false
        }
    }

    @ViewBuilder private func name(
        _ text: String, ring: MapEndpoint.Ring, at offset: CGSize?, ink: Color, halo: Color
    ) -> some View {
        if let offset {
            Text(text)
                .font(.heebo(ring.fontSize, weight: .bold))
                .strikethrough(ring.isPassed)
                .foregroundStyle(ink.opacity(ring.isPassed ? 0.75 : 1))
                .shadow(color: halo, radius: 1.5)
                .shadow(color: halo, radius: 1.5)
                .fixedSize()
                .dynamicTypeSize(.large)
                .offset(offset)
        }
    }

    private func color(of ring: MapEndpoint.Ring, ink: Color) -> Color {
        switch ring {
        case .line(let color): color
        case .shared: ink
        case .closed, .passed: .closedTrack(isDark: isDark)
        }
    }
}

extension Color {
    /// Track no train runs on, on the still maps
    static func closedTrack(isDark: Bool) -> Color { Color(white: isDark ? 0.45 : 0.72) }
}
