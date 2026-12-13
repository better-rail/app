import Foundation

/// A station's name, placed: the side it went on, where its text is anchored and the box its ink fills
/// (`PlacedLabel`)
public struct PlacedLabel: Sendable, Hashable {
    public var stationId: String
    public var side: LabelSide
    /// For `left` the text ends here, for `right` it starts here (both centred on y); above and below it is centred on x
    public var anchor: MapPoint
    /// The width the text was wrapped to
    public var maxWidth: Double
    public var box: MapBox
    public var stationNameOnly: Bool
}

/// A city's frame, laid out around its stations and their names (`CityFrameBox`)
public struct CityFrameBox: Sendable, Hashable {
    public var frame: RailMapCityFrame
    public var box: MapBox
    /// The left edge and baseline of the city's name, inside the frame's bottom-left corner
    public var caption: MapPoint

    public var id: String { frame.id }
}

/// Where the names and the city frames go (`placeLabels`' result)
public struct LabelPlacement: Sendable, Hashable {
    public var labels: [PlacedLabel]
    public var frames: [CityFrameBox]

    public init(labels: [PlacedLabel] = [], frames: [CityFrameBox] = []) {
        self.labels = labels
        self.frames = frames
    }
}

extension RailMapModel {
    /// Places every station's name so it sits beside its marker without touching a line, another marker, a city
    /// frame or another name (`placeLabels`). Each name tries its preferred side first, then the opposite side, then
    /// the others, sliding a little along the marker and wrapping narrower before giving up; if nothing is clear it
    /// takes the least bad spot. The cities' names go first, so their frames are known before the names around them
    /// are placed. `measure` gives the size of a station's name wrapped to a width, in map units.
    public func placeLabels(measure: (_ stationId: String, _ maxWidth: Double) -> MapSize) -> LabelPlacement {
        let c = constants
        typealias Segment = (a: MapPoint, b: MapPoint)
        var segments: [Segment] = []
        for line in lines {
            for (a, b) in zip(line.vertices, line.vertices.dropFirst()) { segments.append((a, b)) }
        }
        let marksById = Dictionary(marks.map { ($0.stationId, $0) }, uniquingKeysWith: { first, _ in first })
        var placed: [PlacedLabel] = []
        // The placed names' and the markers' boxes grown by the clearance, and the frames' edges, worked out once
        var placedClear: [MapBox] = []
        let markClear = Dictionary(
            marks.map { ($0.stationId, $0.clear.grown(by: c.labelClearance)) }, uniquingKeysWith: { first, _ in first })
        var frameEdges: [Segment] = []
        let bounds = MapBox(left: 0, top: 0, right: self.bounds.width, bottom: self.bounds.height)
        let inner = bounds.grown(by: -c.labelClearance)
        // A line's ink is out of bounds; its clearance around it is soft, so a graze costs less than leaving the row
        let hard = c.lineStroke / 2 + c.labelLineHardMargin

        // What a name's candidates are scored against: only what lies within their reach of its station's marker
        func nearby(_ mark: StationMark) -> (segments: [Segment], marks: [MapBox]) {
            let reach = mark.box.grown(by: c.labelReach)
            return (
                segments.filter {
                    reach.overlaps(
                        MapBox(
                            left: min($0.a.x, $0.b.x), top: min($0.a.y, $0.b.y), right: max($0.a.x, $0.b.x),
                            bottom: max($0.a.y, $0.b.y)))
                },
                marks.filter { $0.stationId != mark.stationId && reach.overlaps($0.clear) }.compactMap {
                    markClear[$0.stationId]
                }
            )
        }

        func cost(_ box: MapBox, _ near: (segments: [Segment], marks: [MapBox])) -> Double {
            var hits = 0.0
            if !inner.overlaps(box) || box.left < 0 || box.top < 0 || box.right > bounds.right
                || box.bottom > bounds.bottom
            {
                hits += c.labelCosts.outOfBounds
            }
            for s in near.segments {
                let d = Self.segmentBoxDistance(s.a, s.b, box) - hard
                if d <= 0 {
                    hits += c.labelCosts.line
                } else if d < c.labelSoftMargin {
                    hits += 1 - d / c.labelSoftMargin
                }
            }
            for m in near.marks where m.overlaps(box) { hits += c.labelCosts.marker }
            for l in placedClear where l.overlaps(box) { hits += c.labelCosts.label }
            for (a, b) in frameEdges where Self.segmentHitsBox(a, b, box, by: c.labelClearance) {
                hits += c.labelCosts.frame
            }
            return hits
        }

        func place(_ request: StationLabel) {
            guard let mark = marksById[request.stationId] else { return }
            let near = nearby(mark)
            var sides = [request.preferred, request.preferred.opposite]
            for side in [LabelSide.left, .right, .above, .below] where !sides.contains(side) { sides.append(side) }
            var best: (label: PlacedLabel, score: Double)?
            for (sideIndex, side) in sides.enumerated() {
                let full = side.isBeside ? c.labelMaxWidth : c.labelMaxWidthStacked
                for (widthIndex, maxWidth) in [full, full * c.labelNarrowFactor].enumerated() {
                    let size = measure(request.stationId, maxWidth)
                    let base = labelAnchor(mark, side)
                    for slide in c.labelSlides[side] {
                        let anchor =
                            side.isBeside ? MapPoint(x: base.x, y: base.y + slide) : MapPoint(x: base.x + slide, y: base.y)
                        let box = RailMapGeometry.labelBox(anchor: anchor, side: side, size: size)
                        // A name level with its dot comes first: beside a vertical line, sliding costs more than
                        // wrapping, changing side or grazing a line's clearance
                        let slideCost = side.isBeside ? c.labelCosts.slideBeside : c.labelCosts.slideStacked
                        let score =
                            cost(box, near) + Double(sideIndex) * c.labelCosts.side + abs(slide) * slideCost
                            + Double(widthIndex) * c.labelCosts.narrow
                        if best == nil || score < best!.score {
                            best = (
                                PlacedLabel(
                                    stationId: request.stationId, side: side, anchor: anchor, maxWidth: maxWidth,
                                    box: box, stationNameOnly: request.stationNameOnly),
                                score
                            )
                        }
                        // Good enough: no more sliding at this width (the TS returns from this width's callback)
                        if score < c.labelCosts.goodEnough { break }
                    }
                }
            }
            if let best {
                placed.append(best.label)
                placedClear.append(best.label.box.grown(by: c.labelClearance))
            }
        }

        // The cities' stations first, then their frames, then everything else, the busiest stations first
        let framedIds = layout.cityFrames.flatMap(\.stations)
        let requests = Dictionary(labels.map { ($0.stationId, $0) }, uniquingKeysWith: { first, _ in first })
        for id in framedIds {
            if let request = requests[id] { place(request) }
        }
        let frames = cityFrames(placed)
        for frame in frames {
            let e = frame.box
            let corners = [
                MapPoint(x: e.left, y: e.top), MapPoint(x: e.right, y: e.top), MapPoint(x: e.right, y: e.bottom),
                MapPoint(x: e.left, y: e.bottom),
            ]
            for i in 0..<4 { frameEdges.append((corners[i], corners[(i + 1) % 4])) }
        }
        // A stable sort, as JS's: the busiest first, then north to south, then the model's order
        let rest = labels.enumerated().filter { !framedIds.contains($0.element.stationId) }
            .sorted { a, b in
                let ma = marksById[a.element.stationId]
                let mb = marksById[b.element.stationId]
                let lanes = (mb?.lanes.count ?? 0) - (ma?.lanes.count ?? 0)
                if lanes != 0 { return lanes < 0 }
                let y = (ma?.node.y ?? 0) - (mb?.node.y ?? 0)
                if y != 0 { return y < 0 }
                return a.offset < b.offset
            }
            .map(\.element)
        for request in rest { place(request) }
        return LabelPlacement(labels: placed, frames: frames)
    }

    /// Where a name on `side` of the marker is anchored, `labelGap` clear of it (and of its tick) (`labelAnchor`)
    func labelAnchor(_ mark: StationMark, _ side: LabelSide) -> MapPoint {
        let c = constants
        let reach = c.labelGap + (mark.lone ? max(0, c.lineStroke / 2 + c.tickLength - c.capsuleWidth / 2) : 0)
        let box = mark.clear
        switch side {
        case .left: return MapPoint(x: box.left - reach, y: mark.centre.y)
        case .right: return MapPoint(x: box.right + reach, y: mark.centre.y)
        case .above: return MapPoint(x: mark.centre.x, y: box.top - reach)
        case .below: return MapPoint(x: mark.centre.x, y: box.bottom + reach)
        }
    }

    /// The city frames: around their stations' markers and placed names, with room for the city's name at the bottom
    /// left (`cityFrames`)
    func cityFrames(_ placed: [PlacedLabel]) -> [CityFrameBox] {
        let c = constants
        return layout.cityFrames.compactMap { frame in
            var boxes: [MapBox] = []
            for id in frame.stations {
                guard let mark = mark(id), let label = placed.first(where: { $0.stationId == id }) else { continue }
                boxes.append(mark.box)
                boxes.append(label.box)
            }
            if boxes.isEmpty { return nil }
            // Room on the left for the city's name, so it sits clear of the stations' names and of lines leaving it
            let names = [frame.name.he, frame.name.en, frame.name.ar, frame.name.ru]
            let captionWidth = names.map { name in
                Double(name.utf16.count) * c.cityFontSize
                    * (RailMapText.isRtlScript(name)
                        ? c.cityCaption.rtlCharWidth : c.latinScale * c.cityCaption.latinCharWidth)
            }.max() ?? 0
            let box = MapBox(
                left: boxes.map(\.left).min()! - c.framePadding - captionWidth,
                top: boxes.map(\.top).min()! - c.framePadding,
                right: boxes.map(\.right).max()! + c.framePadding,
                bottom: boxes.map(\.bottom).max()! + c.framePadding + c.cityFontSize * c.cityCaption.lineHeight)
            return CityFrameBox(
                frame: frame, box: box, caption: MapPoint(x: box.left + c.framePadding, y: box.bottom - c.framePadding))
        }
    }

    static func segmentsCross(_ a: MapPoint, _ b: MapPoint, _ c: MapPoint, _ d: MapPoint) -> Bool {
        func o(_ p: MapPoint, _ q: MapPoint, _ r: MapPoint) -> Int {
            let v = (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
            return v > 0 ? 1 : v < 0 ? -1 : 0
        }
        return o(a, b, c) != o(a, b, d) && o(c, d, a) != o(c, d, b)
    }

    /// Whether the segment comes within `by` of the box (`segmentHitsBox`)
    static func segmentHitsBox(_ a: MapPoint, _ b: MapPoint, _ box: MapBox, by: Double) -> Bool {
        let r = box.grown(by: by)
        if max(a.x, b.x) < r.left || min(a.x, b.x) > r.right || max(a.y, b.y) < r.top || min(a.y, b.y) > r.bottom {
            return false
        }
        func inside(_ p: MapPoint) -> Bool { p.x >= r.left && p.x <= r.right && p.y >= r.top && p.y <= r.bottom }
        if inside(a) || inside(b) { return true }
        let tl = MapPoint(x: r.left, y: r.top)
        let tr = MapPoint(x: r.right, y: r.top)
        let bl = MapPoint(x: r.left, y: r.bottom)
        let br = MapPoint(x: r.right, y: r.bottom)
        return segmentsCross(a, b, tl, tr) || segmentsCross(a, b, tr, br) || segmentsCross(a, b, br, bl)
            || segmentsCross(a, b, bl, tl)
    }

    /// How far the segment is from the box's edge, 0 when it enters the box (`segmentBoxDistance`)
    static func segmentBoxDistance(_ a: MapPoint, _ b: MapPoint, _ box: MapBox) -> Double {
        if segmentHitsBox(a, b, box, by: 0) { return 0 }
        let corners = [
            MapPoint(x: box.left, y: box.top), MapPoint(x: box.right, y: box.top),
            MapPoint(x: box.right, y: box.bottom), MapPoint(x: box.left, y: box.bottom),
        ]
        var d = corners.map { RailMapGeometry.segmentDistance($0, a, b) }.min()!
        for i in 0..<4 {
            d = min(
                d, RailMapGeometry.segmentDistance(a, corners[i], corners[(i + 1) % 4]),
                RailMapGeometry.segmentDistance(b, corners[i], corners[(i + 1) % 4]))
        }
        return d
    }
}
