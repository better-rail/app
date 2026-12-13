import Foundation

// What `rail-map.tsx` works out around the model, apart from drawing: the disrupted stretches and their badges, the
// order lines are drawn in, the views it frames (whole map, a line, a station, a disruption's stretch), the height of
// a disruption's picture and the arrows off its edges. Pixels are points of the view.

/// A line's disruptions, as the map flags them (RN's `Pick<LineStatus, "lineId" | "disruptions">`)
public struct RailMapLineDisruptions: Sendable, Hashable {
    public var lineId: String
    public var disruptions: [Disruption]

    public init(lineId: String, disruptions: [Disruption]) {
        self.lineId = lineId
        self.disruptions = disruptions
    }
}

/// A disrupted stretch of a line (`DisruptedSection`)
public struct DisruptedSection: Sendable, Hashable {
    public var key: String
    public var lineId: String
    public var path: [MapPathCommand]
    /// Whether the line fades along the stretch: trains don't run it. Skipped stops only get badges.
    public var fade: Bool
    /// The stations the disruption concerns
    public var stationIds: [String]
}

/// A disruption badge in place of the markers on the affected lanes of a station: a capsule from `from` to `to`
/// (a disc when they're the same), with a "!" at `centre`
public struct DisruptionBadge: Sendable, Hashable {
    public var key: String
    public var from: MapPoint
    public var to: MapPoint
    public var centre: MapPoint
}

/// The view's transform: map units → pixels (`Viewport`)
public struct RailMapViewport: Sendable, Hashable {
    public var scale: Double
    public var translateX: Double
    public var translateY: Double

    public init(scale: Double, translateX: Double, translateY: Double) {
        self.scale = scale
        self.translateX = translateX
        self.translateY = translateY
    }

    public func toPixels(_ p: MapPoint) -> MapPoint {
        MapPoint(x: p.x * scale + translateX, y: p.y * scale + translateY)
    }

    public func toMap(_ p: MapPoint) -> MapPoint {
        MapPoint(x: (p.x - translateX) / scale, y: (p.y - translateY) / scale)
    }
}

/// Edges of the view covered by other UI, in pixels (`RailMapInsets`)
public struct RailMapInsets: Sendable, Hashable {
    public var top: Double
    public var bottom: Double

    public init(top: Double = 0, bottom: Double = 0) {
        self.top = top
        self.bottom = bottom
    }
}

/// An arrow at the top or bottom edge of a picture of a stretch, where the line goes on past it (`Exit`)
public struct RailMapExit: Sendable, Hashable {
    public enum Edge: String, Sendable, Hashable { case top, bottom }
    public enum Side: String, Sendable, Hashable { case left, right }

    public var edge: Edge
    /// Where the line crosses the edge, in pixels across the view: the arrowhead's axis
    public var x: Double
    /// The edge of the name nearest the line, in pixels across the view, the name running away from it on `side`
    public var at: Double
    public var side: Side
    public var label: String
}

/// `rail-map.tsx`'s constants
public enum RailMapFraming {
    /// Blank margin around the drawing, in map units
    public static let pad = (left: 1.0, right: 1.0, top: 2.0, bottom: 3.0)
    public static let minZoom = 0.9
    public static let maxZoom = 6.0
    /// How close (in map units) a tap must be to a line to select it
    public static let tapTolerance = 2.5
    /// How close (in map units) a tap must be to a station's marker to select it; markers sit on lines, so they win
    public static let stationTapTolerance = 1.8
    /// How far in the map zooms on a station, relative to the whole width fitting the view
    public static let stationZoom = 3.0
    /// The most a disruption's stretch is zoomed in on, relative to the whole width fitting the view
    public static let sectionZoom = 2.0
    /// Room around a disruption's stretch, in map units: the names on either side
    public static let sectionMargin = (x: 22.0, y: 0.0)
    /// The stations shown past each end of a disruption's stretch, to place it on the line
    public static let sectionContextStations = 1
    /// The halo around a selected station: a soft disc over its marker, with a crisp rim
    public static let selectedStationHalo = (pad: 1.1, rim: 0.24, glow: 1.4)
    /// Room for the names on either side of a focused line, in map units
    static let lineMargin = 26.0

    /// Between the line and its exit arrow, in pixels
    public static let exitGap = 4.0
    /// An exit's arrowhead, in pixels: its tip's distance from the view's edge, its length and its width
    public static let exitArrow = (tip: 3.0, length: 8.0, width: 11.0)
    /// An exit's name, in pixels: its line height, set level with the arrowhead, and a rough width per letter
    public static let exitRow = (height: 16.0, offset: 3.0 + 8.0 / 2 - 8, letter: 7.5)

    static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), high) }
}

extension RailMapModel {
    /// The whole drawing's width and height with its padding, in map units
    public var contentSize: MapSize {
        let pad = RailMapFraming.pad
        return MapSize(width: bounds.width + pad.left + pad.right, height: bounds.height + pad.top + pad.bottom)
    }

    /// The scale that fits the whole width in `width` pixels
    public func fitWidth(_ width: Double) -> Double { width / contentSize.width }

    /// The view that shows the whole map width from below the top inset, or the line's extent between the insets
    /// when focusing (`initialViewport`)
    public func initialViewport(size: MapSize, focus: MapLinePath? = nil, insets: RailMapInsets = .init())
        -> RailMapViewport
    {
        let pad = RailMapFraming.pad
        let fitWidth = fitWidth(size.width)
        guard let focus, size.height != 0, !focus.vertices.isEmpty else {
            return RailMapViewport(
                scale: fitWidth, translateX: pad.left * fitWidth, translateY: pad.top * fitWidth + insets.top)
        }
        let xs = focus.vertices.map(\.x)
        let ys = focus.vertices.map(\.y)
        let (minX, maxX, minY, maxY) = (xs.min()!, xs.max()!, ys.min()!, ys.max()!)
        let width = maxX - minX + RailMapFraming.lineMargin * 2
        let height = maxY - minY + RailMapFraming.lineMargin
        // What the insets leave uncovered, never less than a quarter of the view should they be excessive
        let visibleHeight = max(size.height - insets.top - insets.bottom, size.height / 4)
        let scale = min(
            max(min(size.width / width, visibleHeight / height), fitWidth * RailMapFraming.minZoom),
            fitWidth * RailMapFraming.maxZoom)
        return RailMapViewport(
            scale: scale, translateX: size.width / 2 - (minX + maxX) / 2 * scale,
            translateY: insets.top + visibleHeight / 2 - (minY + maxY) / 2 * scale)
    }

    /// The view framing a stretch of a line, as a picture of a disruption: the stretch and the names beside it fill
    /// the view, zoomed in only so far that the names stay a readable size (`sectionViewport`)
    public func sectionViewport(size: MapSize, stretch: [MapPoint], insets: RailMapInsets = .init())
        -> RailMapViewport
    {
        let fitWidth = fitWidth(size.width)
        let xs = stretch.map(\.x)
        let ys = stretch.map(\.y)
        let (minX, maxX, minY, maxY) = (xs.min() ?? 0, xs.max() ?? 0, ys.min() ?? 0, ys.max() ?? 0)
        let width = maxX - minX + RailMapFraming.sectionMargin.x * 2
        let height = maxY - minY + RailMapFraming.sectionMargin.y * 2
        let visibleHeight = max(size.height - insets.top - insets.bottom, size.height / 4)
        let fit = min(size.width / width, visibleHeight / height)
        let scale = min(max(fit, fitWidth * RailMapFraming.minZoom), fitWidth * RailMapFraming.sectionZoom)
        return RailMapViewport(
            scale: scale, translateX: size.width / 2 - (minX + maxX) / 2 * scale,
            translateY: insets.top + visibleHeight / 2 - (minY + maxY) / 2 * scale)
    }

    /// The view zoomed in on a point, centred in the part of the view the insets leave uncovered (`pointViewport`)
    public func pointViewport(size: MapSize, point: MapPoint, insets: RailMapInsets = .init()) -> RailMapViewport {
        let fitWidth = fitWidth(size.width)
        let scale = min(
            max(fitWidth * RailMapFraming.stationZoom, fitWidth * RailMapFraming.minZoom),
            fitWidth * RailMapFraming.maxZoom)
        let visibleHeight = max(size.height - insets.top - insets.bottom, size.height / 4)
        return RailMapViewport(
            scale: scale, translateX: size.width / 2 - point.x * scale,
            translateY: insets.top + visibleHeight / 2 - point.y * scale)
    }

    /// How far the drawing may be moved at scale `s`: it stays in the uncovered part of the view, with half of it
    /// as overscroll at most (`translationBounds`)
    public func translationBounds(scale s: Double, size: MapSize, insets: RailMapInsets) -> (
        minX: Double, maxX: Double, minY: Double, maxY: Double
    ) {
        let content = contentSize
        let w = (content.width + RailMapFraming.pad.left) * s
        let h = content.height * s
        let visibleTop = insets.top
        let visibleBottom = size.height - insets.bottom
        let visibleMid = (visibleTop + visibleBottom) / 2
        return (
            min(size.width - w, size.width / 2), max(RailMapFraming.pad.left * s, size.width / 2),
            min(visibleBottom - h, visibleMid), max(visibleTop, visibleMid)
        )
    }

    /// The viewport with its scale within the zoom limits and its translation within `translationBounds`
    public func clamped(_ view: RailMapViewport, size: MapSize, insets: RailMapInsets) -> RailMapViewport {
        let fitWidth = fitWidth(size.width)
        let scale = RailMapFraming.clamp(
            view.scale, fitWidth * RailMapFraming.minZoom, fitWidth * RailMapFraming.maxZoom)
        let b = translationBounds(scale: scale, size: size, insets: insets)
        return RailMapViewport(
            scale: scale, translateX: RailMapFraming.clamp(view.translateX, b.minX, b.maxX),
            translateY: RailMapFraming.clamp(view.translateY, b.minY, b.maxY))
    }

    /// The stretch a disruption's picture frames on the line, with a station past each end; nil when the section
    /// isn't on the line, and the picture shows the whole line
    public func focusStretch(lineId: String, section: DisruptionSection) -> LineStretch? {
        guard let line = line(lineId),
            let stretch = stretch(
                of: line, from: section.fromStationId, to: section.toStationId,
                extra: RailMapFraming.sectionContextStations),
            !stretch.vertices.isEmpty
        else { return nil }
        return stretch
    }

    /// How tall a picture of a disruption's stretch should be at `width` pixels to show it at the zoom it's framed
    /// at, within `min`…`max`; `insets` is the room kept above and below it (`railMapSectionHeight`)
    public func sectionHeight(
        lineId: String, section: DisruptionSection, width: Double, min low: Double, max high: Double,
        insets: Double = 0
    ) -> Double {
        guard width != 0, let stretch = focusStretch(lineId: lineId, section: section) else { return low }
        let xs = stretch.framed.map(\.x)
        let ys = stretch.framed.map(\.y)
        let fitWidth = fitWidth(width)
        let scale = min(
            width / (xs.max()! - xs.min()! + RailMapFraming.sectionMargin.x * 2), fitWidth * RailMapFraming.sectionZoom)
        let height = (ys.max()! - ys.min()! + RailMapFraming.sectionMargin.y * 2) * scale + insets
        // JS's Math.round: halves up
        return (RailMapFraming.clamp(height, low, high) + 0.5).rounded(.down)
    }

    /// The disrupted stretches of the lines on the map (`collectDisruptedSections`)
    public func disruptedSections(_ status: [RailMapLineDisruptions]?) -> [DisruptedSection] {
        guard let status else { return [] }
        var sections: [DisruptedSection] = []
        for lineStatus in status {
            guard let line = line(lineStatus.lineId) else { continue }
            for disruption in lineStatus.disruptions {
                guard let section = disruption.section,
                    let path = path(of: line, from: section.fromStationId, to: section.toStationId)
                else { continue }
                sections.append(
                    DisruptedSection(
                        key: "\(line.lineId):\(disruption.id)", lineId: line.lineId, path: path,
                        fade: disruption.kind != .skippedStops, stationIds: section.stationIds))
            }
        }
        return sections
    }

    /// The badges of the disrupted stations (`badges`): on an affected line, the badge takes the marker's place on
    /// that lane; neighbouring affected lanes share one badge capsule (lines dimmed by a selection get none).
    public func disruptionBadges(_ sections: [DisruptedSection], selectedLineId: String?) -> [DisruptionBadge] {
        var affected: [String: Set<String>] = [:]
        for section in sections {
            if let selectedLineId, section.lineId != selectedLineId { continue }
            for id in section.stationIds { affected[id, default: []].insert(section.lineId) }
        }
        var out: [DisruptionBadge] = []
        for mark in marks {
            guard let lines = affected[mark.stationId] else { continue }
            var run: [MapPoint] = []
            func flush() {
                if let from = run.first, let to = run.last {
                    out.append(
                        DisruptionBadge(
                            key: "\(mark.stationId):\(out.count)", from: from, to: to,
                            centre: MapPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)))
                }
                run = []
            }
            for lane in mark.lanes {
                if !lane.calls || !lines.contains(lane.lineId) {
                    if lane.calls { flush() }
                    continue
                }
                if run.last != lane.point { run.append(lane.point) }
            }
            flush()
        }
        return out
    }

    /// The lines in drawing order: west to east, so a line crossing its neighbours is drawn over the ones it leaves
    /// behind; the selected line on top (`orderedLines`)
    public func orderedLines(selectedLineId: String?) -> [MapLinePath] {
        lines.enumerated().sorted { a, b in
            let sa = a.element.lineId == selectedLineId
            let sb = b.element.lineId == selectedLineId
            if sa != sb { return sb }
            let ra = RailMapLayout.laneRank[a.element.lineId] ?? 0
            let rb = RailMapLayout.laneRank[b.element.lineId] ?? 0
            return ra != rb ? ra < rb : a.offset < b.offset
        }
        .map(\.element)
    }

    /// Whether the station is on the selected line (all are, with none selected) (`onSelectedLine`)
    public func isOnSelectedLine(_ mark: StationMark, selectedLineId: String?) -> Bool {
        guard let selectedLineId else { return true }
        return mark.lanes.contains { $0.calls && $0.lineId == selectedLineId }
    }

    /// The halo around a selected station: its centre and radius (`selectedStation`)
    public func selectionHalo(_ stationId: String) -> (centre: MapPoint, radius: Double)? {
        guard let mark = mark(stationId) else { return nil }
        let radius = hypot(mark.box.right - mark.box.left, mark.box.bottom - mark.box.top) / 2
        return (mark.centre, radius + RailMapFraming.selectedStationHalo.pad)
    }

    /// The station under a tap: its marker, or its name (`inks`, the names' ink boxes, with some slack); markers
    /// win over the lines they sit on (`handleTap`)
    public func station(at p: MapPoint, labelInks: [(stationId: String, ink: MapBox)]) -> String? {
        if let mark = nearestStation(to: p, tolerance: RailMapFraming.stationTapTolerance) { return mark.stationId }
        let slack = 0.6
        return labelInks.first { label in
            p.x >= label.ink.left - slack && p.x <= label.ink.right + slack && p.y >= label.ink.top - slack
                && p.y <= label.ink.bottom + slack
        }?.stationId
    }

    /// Where, in pixels across the view, the line leaves it through the top or bottom edge, walking out from `from`
    /// (`edgeCrossing`)
    static func edgeCrossing(
        _ vertices: [MapPoint], from: Int, step: Int, view: RailMapViewport, edgeY: Double
    ) -> Double? {
        var i = from
        while i + step >= 0 && i + step < vertices.count {
            let a = view.toPixels(vertices[i])
            let b = view.toPixels(vertices[i + step])
            if (a.y - edgeY) * (b.y - edgeY) <= 0 && a.y != b.y { return a.x + ((edgeY - a.y) / (b.y - a.y)) * (b.x - a.x) }
            i += step
        }
        return nil
    }

    /// An arrow at the top and bottom of the view for each end of the stretch the line goes on past: beside the line
    /// where it leaves the view, moved out past whatever else is at its height (names, station markers, the lanes
    /// beside it), on the side where it stays closest to the line, within the view (`stretchExits`). `labelInks` are
    /// the names' ink boxes in map units; `label` names the way on from the stations past that end and those framed.
    public func stretchExits(
        line: MapLinePath, stretch: LineStretch, view: RailMapViewport, size: MapSize, labelInks: [MapBox],
        label: (_ beyond: [String], _ framed: [String]) -> String?
    ) -> [RailMapExit] {
        guard let first = stretch.vertices.first, let last = stretch.vertices.last,
            let firstId = stretch.stationIds.first, let lastId = stretch.stationIds.last
        else { return [] }
        let firstOnTop = first.y <= last.y
        let ends: [(stationId: String, beyond: [String], step: Int, edge: RailMapExit.Edge)] = [
            (firstId, stretch.before, -1, firstOnTop ? .top : .bottom),
            (lastId, stretch.after, 1, firstOnTop ? .bottom : .top),
        ]
        func toRect(_ box: MapBox) -> MapBox {
            MapBox(
                left: box.left * view.scale + view.translateX, top: box.top * view.scale + view.translateY,
                right: box.right * view.scale + view.translateX, bottom: box.bottom * view.scale + view.translateY)
        }
        // Everything an arrow's row must keep off: the names, the station markers, and each lane's segments
        let casing = constants.lineCasing / 2 * view.scale
        var obstacles = labelInks.map(toRect) + marks.map { toRect($0.box) }
        for l in lines {
            for (a, b) in zip(l.vertices, l.vertices.dropFirst()) {
                var rect = toRect(
                    MapBox(left: min(a.x, b.x), top: min(a.y, b.y), right: max(a.x, b.x), bottom: max(a.y, b.y)))
                rect.left -= casing
                rect.right += casing
                obstacles.append(rect)
            }
        }
        let arrow = RailMapFraming.exitArrow
        let row = RailMapFraming.exitRow
        return ends.compactMap { end in
            guard !end.beyond.isEmpty, let name = label(end.beyond, stretch.stationIds), !name.isEmpty,
                let index = line.stationIndex[end.stationId],
                let x = Self.edgeCrossing(
                    line.vertices, from: index, step: end.step, view: view, edgeY: end.edge == .top ? 0 : size.height)
            else { return nil }
            let width = Double(name.utf16.count) * row.letter
            let top = end.edge == .top ? row.offset : size.height - row.offset - row.height
            let inRow = obstacles.filter { $0.top < top + row.height && $0.bottom > top }
            // From beside the line outward, stepping past each thing in the way, until the row is clear
            func place(_ side: RailMapExit.Side) -> Double? {
                let clear = arrow.width / 2 + RailMapFraming.exitGap
                var at = side == .right ? x + clear : x - clear
                var moved = true
                while moved {
                    moved = false
                    let left = side == .right ? at : at - width
                    let right = left + width
                    for o in inRow where o.left < right && o.right > left {
                        at = side == .right ? o.right + RailMapFraming.exitGap : o.left - RailMapFraming.exitGap
                        moved = true
                        break
                    }
                }
                let fitsView = side == .right ? at + width <= size.width : at - width >= 0
                return fitsView ? at : nil
            }
            let right = place(.right)
            let left = place(.left)
            let side: RailMapExit.Side
            if let right, left == nil || right - x <= x - left! {
                side = .right
            } else if left != nil {
                side = .left
            } else {
                return nil
            }
            return RailMapExit(edge: end.edge, x: x, at: side == .right ? right! : left!, side: side, label: name)
        }
    }

    /// An exit's arrowhead, in pixels: tip, one barb, the notch in its base, the other barb (`arrowheadPath`)
    public static func exitArrowhead(x: Double, edge: RailMapExit.Edge, height: Double) -> [MapPoint] {
        let arrow = RailMapFraming.exitArrow
        let out = edge == .top ? -1.0 : 1.0
        let tipY = edge == .top ? arrow.tip : height - arrow.tip
        let baseY = tipY - out * arrow.length
        let half = arrow.width / 2
        // A shallow notch in the base, so it reads as an arrowhead rather than a triangle
        let notchY = baseY + out * arrow.length * 0.3
        return [
            MapPoint(x: x, y: tipY), MapPoint(x: x + half, y: baseY), MapPoint(x: x, y: notchY),
            MapPoint(x: x - half, y: baseY),
        ]
    }

    /// The bit of the line between an arrowhead's tip and the view's edge, `width` pixels across, to paint out
    /// (`stubPath`)
    public static func exitStub(x: Double, edge: RailMapExit.Edge, height: Double, width: Double) -> MapBox {
        let tip = RailMapFraming.exitArrow.tip
        let (top, bottom) = edge == .top ? (0, tip + 1) : (height - tip - 1, height)
        return MapBox(left: x - width / 2, top: top, right: x + width / 2, bottom: bottom)
    }
}
