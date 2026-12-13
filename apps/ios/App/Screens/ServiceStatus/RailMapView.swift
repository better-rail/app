import BetterRailKit
import BetterRailUI
import CoreText
import SwiftUI
import Synchronization

/// `rail-map.tsx`'s `RailMap`: the Service Status network map, drawn from the day type's model in the kit's
/// `rail-lines.json` (`RailMap.bundled`). Lines on their casings, station capsules, ticks and terminal dots, the city
/// frames, disruption badges and the names, with pan and pinch, taps on lines and stations, and still pictures framed
/// on a disruption's stretch (`DisruptionMap`).
struct RailMapView: View {
    /// A line's disruptions, as the map flags them (RN's `Pick<LineStatus, "lineId" | "disruptions">`)
    typealias LineDisruptions = RailMapLineDisruptions

    /// A stretch of a line between two of its stations, for the map to frame (`RailMapSection`)
    typealias Section = DisruptionSection

    /// Edges of the view covered by other UI (a translucent header, a sheet) (`RailMapInsets`)
    struct Insets: Hashable {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
    }

    /// Live status: flags the stations of every disrupted stretch on the map
    var status: [LineDisruptions]?
    /// Whose timetable to draw (which lines run, where they call and end); nil is today's
    var dayType: DayType?
    /// Draw this line in colour and everything else in grey, and scroll and zoom the view to it
    var selectedLineId: String?
    /// Called with the tapped line, or nil when tapping empty ground
    var onSelectLine: ((String?) -> Void)?
    /// With `selectedLineId`: frame this stretch of the line and a station past each end, as a picture of a disruption
    var focusSection: Section?
    /// With `focusSection`: the name for an arrow where the line goes on past the frame, from the stations past that
    /// end (nearest first) and those in the frame; no arrow for nil
    var sectionExitLabel: ((_ beyond: [String], _ framed: [String]) -> String?)?
    /// Ring this station's marker, and scroll and zoom the view to it
    var selectedStationId: String?
    /// Called with the tapped station: its marker, or its name. Stations win over the lines their markers sit on.
    var onSelectStation: ((String) -> Void)?
    var insets = Insets()
    /// False for a still picture: no panning, zooming or tapping
    var interactive = true

    init(
        status: [LineDisruptions]? = nil, dayType: DayType? = nil, selectedLineId: String? = nil,
        onSelectLine: ((String?) -> Void)? = nil, focusSection: Section? = nil,
        sectionExitLabel: ((_ beyond: [String], _ framed: [String]) -> String?)? = nil,
        selectedStationId: String? = nil, onSelectStation: ((String) -> Void)? = nil, insets: Insets = Insets(),
        interactive: Bool = true
    ) {
        self.status = status
        self.dayType = dayType
        self.selectedLineId = selectedLineId
        self.onSelectLine = onSelectLine
        self.focusSection = focusSection
        self.sectionExitLabel = sectionExitLabel
        self.selectedStationId = selectedStationId
        self.onSelectStation = onSelectStation
        self.insets = insets
        self.interactive = interactive
    }

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let map = RailMap.bundled, let model = map.model(dayType ?? .current()) {
            let palette = RailMapColors(colorScheme == .dark ? map.dark : map.light)
            RailMapSurface(
                scene: RailMapScene(
                    model: model, names: RailMapNames.names(for: model, language: StatusText.language),
                    colors: palette, status: status, selectedLineId: selectedLineId,
                    selectedStationId: selectedStationId),
                focusSection: focusSection, sectionExitLabel: sectionExitLabel, onSelectLine: onSelectLine,
                onSelectStation: onSelectStation,
                insets: RailMapInsets(top: Double(insets.top), bottom: Double(insets.bottom)), interactive: interactive)
        } else {
            Color.clear
        }
    }

    /// How tall a picture of a disruption's stretch should be at `width` points to show it at the zoom it's framed
    /// at, within `range`; `insets` is the room kept above and below it (`railMapSectionHeight`)
    static func sectionHeight(
        dayType: DayType, lineId: String, section: Section, width: CGFloat, range: ClosedRange<CGFloat>,
        insets: CGFloat = 0
    ) -> CGFloat {
        guard let model = RailMap.bundled?.model(dayType) else { return range.lowerBound }
        return CGFloat(
            model.sectionHeight(
                lineId: lineId, section: section, width: Double(width), min: Double(range.lowerBound),
                max: Double(range.upperBound), insets: Double(insets)))
    }
}

/// The map's palette as colours: SwiftUI's for shapes, Core Graphics' for the names
struct RailMapColors: Sendable {
    let palette: RailMapPalette
    let background, ink, marker, markerFill, dimLine, dimInk, frame, cityInk, badge, badgeInk, selection: Color

    init(_ palette: RailMapPalette) {
        self.palette = palette
        background = Self.color(palette.background)
        ink = Self.color(palette.ink)
        marker = Self.color(palette.marker)
        markerFill = Self.color(palette.markerFill)
        dimLine = Self.color(palette.dimLine)
        dimInk = Self.color(palette.dimInk)
        frame = Self.color(palette.frame)
        cityInk = Self.color(palette.cityInk)
        badge = Self.color(palette.badge)
        badgeInk = Self.color(palette.badgeInk)
        selection = Self.color(palette.selection)
    }

    static func color(_ hex: String) -> Color {
        Color(cgColor: cgColor(hex))
    }

    static func cgColor(_ hex: String) -> CGColor {
        let rgb = RailMapPalette.channels(hex).map { CGFloat($0) / 255 }
        return CGColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
    }
}

/// Everything the map draws that doesn't move with the view: worked out when the inputs change, not on every frame
/// of a pan or pinch
struct RailMapScene: Sendable {
    struct Lane: Sendable {
        let lineId: String
        let path: Path
        let color: Color
        let dimmed: Bool
    }

    struct Section: Sendable {
        let path: Path
        let pale: Color
    }

    let model: RailMapModel
    let names: RailMapNames
    let colors: RailMapColors
    let selectedLineId: String?
    let lanes: [Lane]
    let disrupted: [Section]
    let badges: [DisruptionBadge]
    let halo: (centre: MapPoint, radius: Double)?
    let labelSides: [String: LabelSide]
    let focusLine: MapLinePath?
    let focusPoint: MapPoint?

    init(
        model: RailMapModel, names: RailMapNames, colors: RailMapColors, status: [RailMapLineDisruptions]?,
        selectedLineId: String?, selectedStationId: String?
    ) {
        self.model = model
        self.names = names
        self.colors = colors
        self.selectedLineId = selectedLineId
        let catalogue = RailLines.bundled
        let paths = RailMapPaths.lanes(of: model)
        func isDimmed(_ lineId: String) -> Bool { selectedLineId != nil && lineId != selectedLineId }
        lanes = model.orderedLines(selectedLineId: selectedLineId).map { line in
            Lane(
                lineId: line.lineId, path: paths[line.lineId] ?? Path(),
                color: RailMapColors.color(catalogue[line.lineId]?.color ?? colors.palette.dimLine),
                dimmed: isDimmed(line.lineId))
        }
        let sections = model.disruptedSections(status)
        // The line fades out where trains don't run; skipped stops only get badges
        disrupted = sections.filter { $0.fade && !isDimmed($0.lineId) }.map { section in
            let color = catalogue[section.lineId]?.color ?? colors.palette.dimLine
            return Section(
                path: RailMapPaths.path(section.path),
                pale: RailMapColors.color(RailMapPalette.paleColor(color, background: colors.palette.background)))
        }
        badges = model.disruptionBadges(sections, selectedLineId: selectedLineId)
        halo = selectedStationId.flatMap { model.selectionHalo($0) }
        labelSides = Dictionary(
            names.placement.labels.map { ($0.stationId, $0.side) }, uniquingKeysWith: { first, _ in first })
        focusLine = selectedLineId.flatMap { model.line($0) }
        focusPoint = selectedStationId.flatMap { model.stationPoint($0) }
    }

    func isOnSelectedLine(_ mark: StationMark) -> Bool { model.isOnSelectedLine(mark, selectedLineId: selectedLineId) }
}

/// The lanes' paths, built once per map
enum RailMapPaths {
    private static let cache = Mutex<[DayType: [String: Path]]>([:])

    static func lanes(of model: RailMapModel) -> [String: Path] {
        if let known = cache.withLock({ $0[model.dayType] }) { return known }
        let built = Dictionary(
            model.lines.map { ($0.lineId, path(model.path(of: $0))) }, uniquingKeysWith: { first, _ in first })
        cache.withLock { $0[model.dayType] = built }
        return built
    }

    /// The kit's path steps as a SwiftUI path: each rounded bend a tangent arc at its corner
    static func path(_ commands: [MapPathCommand]) -> Path {
        var path = Path()
        for command in commands {
            switch command {
            case .move(let p): path.move(to: CGPoint(x: p.x, y: p.y))
            case .line(let p): path.addLine(to: CGPoint(x: p.x, y: p.y))
            case .arc(let corner, let end, let radius, _):
                path.addArc(
                    tangent1End: CGPoint(x: corner.x, y: corner.y), tangent2End: CGPoint(x: end.x, y: end.y),
                    radius: radius)
            case .close: path.closeSubpath()
            }
        }
        return path
    }
}

/// The view the map is drawn in: its size, the viewport and the gestures that move it
private struct RailMapSurface: View {
    let scene: RailMapScene
    let focusSection: DisruptionSection?
    let sectionExitLabel: ((_ beyond: [String], _ framed: [String]) -> String?)?
    let onSelectLine: ((String?) -> Void)?
    let onSelectStation: ((String) -> Void)?
    let insets: RailMapInsets
    let interactive: Bool

    @State private var size = CGSize.zero
    @State private var viewport = RailMapViewport(scale: 1, translateX: 0, translateY: 0)
    @State private var lastDrag: CGSize?
    @State private var lastMagnification: CGFloat?
    @State private var wasFocused = false

    private var model: RailMapModel { scene.model }
    private var mapSize: MapSize { MapSize(width: Double(size.width), height: Double(size.height)) }

    /// The stretch to frame, when there is one on the focused line
    private var focusStretch: LineStretch? {
        guard let line = scene.focusLine, let focusSection else { return nil }
        return model.focusStretch(lineId: line.lineId, section: focusSection)
    }

    /// What the view frames: a station, a disruption's stretch, a line, or nil for the whole network
    private struct Focus: Equatable {
        var dayType: DayType
        var lineId: String?
        var point: MapPoint?
        var section: DisruptionSection?
    }

    private var focus: Focus {
        Focus(dayType: model.dayType, lineId: scene.focusLine?.lineId, point: scene.focusPoint, section: focusSection)
    }

    private var isFocused: Bool { scene.focusPoint != nil || scene.focusLine != nil }

    private func focusedViewport(_ size: MapSize) -> RailMapViewport {
        if let point = scene.focusPoint { return model.pointViewport(size: size, point: point, insets: insets) }
        if let stretch = focusStretch { return model.sectionViewport(size: size, stretch: stretch.framed, insets: insets) }
        return model.initialViewport(size: size, focus: scene.focusLine, insets: insets)
    }

    var body: some View {
        let arrows = exits
        ZStack(alignment: .topLeading) {
            if size.width > 0 {
                RailMapCanvas(viewport: viewport, scene: scene, exits: arrows, cityLabelLift: cityLabelLift)
                    .overlay(alignment: .topLeading) {
                        ExitLabels(exits: arrows, size: size, color: scene.colors.cityInk)
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(scene.colors.background)
        .clipped()
        // The map's geometry is absolute: left is west whatever the language
        .environment(\.layoutDirection, .leftToRight)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { layout($0) }
        .onChange(of: focus) { refocus() }
        .contentShape(.rect)
        .gesture(panAndPinch)
        .onTapGesture(coordinateSpace: .local) { tap($0) }
        .allowsHitTesting(interactive)
        .accessibilityIdentifier("rail-map")
    }

    // MARK: - viewport

    private func layout(_ newSize: CGSize) {
        guard newSize != size, newSize.width > 0 else { return }
        size = newSize
        viewport = focusedViewport(MapSize(width: Double(newSize.width), height: Double(newSize.height)))
        wasFocused = isFocused
    }

    /// Glide to the focused line or station when it changes after the first layout, and back to the whole network
    /// once it clears
    private func refocus() {
        guard size.width > 0 else { return }
        if isFocused {
            wasFocused = true
            withAnimation(.easeInOut(duration: 0.3)) { viewport = focusedViewport(mapSize) }
        } else if wasFocused {
            wasFocused = false
            withAnimation(.easeInOut(duration: 0.3)) { viewport = model.initialViewport(size: mapSize, insets: insets) }
        }
    }

    /// Pan with one or two fingers, pinch around the fingers; let go and the map glides on a little and stops at the
    /// edges. Moves are applied as steps from the last change, so a finger lifted mid-pinch doesn't snap the zoom back.
    private var panAndPinch: some Gesture {
        SimultaneousGesture(DragGesture(), MagnifyGesture())
            .onChanged { value in
                var view = viewport
                if let pinch = value.second {
                    let step = pinch.magnification / (lastMagnification ?? 1)
                    lastMagnification = pinch.magnification
                    let fit = model.fitWidth(mapSize.width)
                    let next = min(
                        max(view.scale * Double(step), fit * RailMapFraming.minZoom), fit * RailMapFraming.maxZoom)
                    let ratio = next / view.scale
                    let focal = pinch.startLocation
                    view.translateX = Double(focal.x) - (Double(focal.x) - view.translateX) * ratio
                    view.translateY = Double(focal.y) - (Double(focal.y) - view.translateY) * ratio
                    view.scale = next
                }
                if let drag = value.first {
                    let last = lastDrag ?? .zero
                    lastDrag = drag.translation
                    view.translateX += Double(drag.translation.width - last.width)
                    view.translateY += Double(drag.translation.height - last.height)
                }
                viewport = model.clamped(view, size: mapSize, insets: insets)
            }
            .onEnded { value in
                lastDrag = nil
                lastMagnification = nil
                guard let drag = value.first else { return }
                // RN's withDecay at 0.995 per ms travels about a fifth of the release velocity
                var view = viewport
                view.translateX += Double(drag.velocity.width) * 0.2
                view.translateY += Double(drag.velocity.height) * 0.2
                withAnimation(.easeOut(duration: 0.8)) { viewport = model.clamped(view, size: mapSize, insets: insets) }
            }
    }

    // MARK: - taps

    private func tap(_ location: CGPoint) {
        let p = viewport.toMap(MapPoint(x: Double(location.x), y: Double(location.y)))
        if let onSelectStation,
            let station = model.station(at: p, labelInks: scene.names.labels.map { ($0.stationId, $0.ink) })
        {
            onSelectStation(station)
            return
        }
        guard let onSelectLine else { return }
        onSelectLine(model.nearestLine(to: p, tolerance: RailMapFraming.tapTolerance)?.lineId)
    }

    // MARK: - a still picture of a stretch

    /// Arrows where the line goes on past a framed stretch, placed over the ends of the line in the view
    private var exits: [RailMapExit] {
        guard let line = scene.focusLine, let stretch = focusStretch, let sectionExitLabel, size.width > 0 else {
            return []
        }
        let view = model.sectionViewport(size: mapSize, stretch: stretch.framed, insets: insets)
        return model.stretchExits(
            line: line, stretch: stretch, view: view, size: mapSize, labelInks: scene.names.labels.map(\.ink),
            label: sectionExitLabel)
    }

    /// In a still picture of a stretch, a city's name whose corner of the frame is cut off is lifted into the part of
    /// the frame in view, so the frame still says which city it is: by city, how far up, in map units
    private var cityLabelLift: [String: Double] {
        guard !interactive, let stretch = focusStretch, size.width > 0 else { return [:] }
        let view = model.sectionViewport(size: mapSize, stretch: stretch.framed, insets: insets)
        let visibleTop = -view.translateY / view.scale
        let visibleBottom = (mapSize.height - view.translateY) / view.scale
        let pad = model.constants.framePadding
        var lifts: [String: Double] = [:]
        for label in scene.names.cityLabels {
            guard let frame = scene.names.placement.frames.first(where: { $0.id == label.id }) else { continue }
            if frame.box.bottom <= visibleTop || frame.box.top >= visibleBottom { continue }
            if label.top + label.height <= visibleBottom - pad / 2 { continue }
            lifts[label.id] = label.top - max(frame.box.top + pad, visibleBottom - pad - label.height)
        }
        return lifts
    }
}

/// The drawing, redrawn as the viewport animates
private struct RailMapCanvas: View, Animatable {
    var viewport: RailMapViewport
    let scene: RailMapScene
    let exits: [RailMapExit]
    let cityLabelLift: [String: Double]

    // Nonisolated, as Animatable asks; the viewport is a Sendable value
    nonisolated var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(viewport.scale, AnimatablePair(viewport.translateX, viewport.translateY)) }
        set {
            viewport = RailMapViewport(
                scale: newValue.first, translateX: newValue.second.first, translateY: newValue.second.second)
        }
    }

    var body: some View {
        Canvas { context, size in
            RailMapDrawing(scene: scene, viewport: viewport, exits: exits, cityLabelLift: cityLabelLift)
                .draw(in: &context, size: size)
        }
    }
}

/// The names of the places past the edges of a still picture, beside their arrows
private struct ExitLabels: View {
    let exits: [RailMapExit]
    let size: CGSize
    let color: Color

    var body: some View {
        let row = RailMapFraming.exitRow
        ForEach(exits, id: \.edge) { exit in
            Text(exit.label)
                .font(.heebo(13, weight: .medium))
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
                .frame(height: row.height)
                // Away from the line: its left edge at `at` on the right, its right edge at `at` on the left
                .alignmentGuide(.leading) { d in exit.side == .right ? -CGFloat(exit.at) : d.width - CGFloat(exit.at) }
                .alignmentGuide(.top) { _ in
                    exit.edge == .top ? -CGFloat(row.offset) : -(size.height - CGFloat(row.offset) - CGFloat(row.height))
                }
        }
        .allowsHitTesting(false)
    }
}

/// `rail-map.tsx`'s canvas, in its order: city frames, lines on their casings, disrupted stretches, station
/// markers, the selected station's halo, disruption badges, names, the aeroplane, city names, then the exit arrows
private struct RailMapDrawing: Sendable {
    let scene: RailMapScene
    let viewport: RailMapViewport
    let exits: [RailMapExit]
    let cityLabelLift: [String: Double]

    private var model: RailMapModel { scene.model }
    private var c: RailMapConstants { scene.model.constants }
    private var colors: RailMapColors { scene.colors }

    private var transform: CGAffineTransform {
        CGAffineTransform(
            a: viewport.scale, b: 0, c: 0, d: viewport.scale, tx: viewport.translateX, ty: viewport.translateY)
    }

    func draw(in context: inout GraphicsContext, size: CGSize) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(colors.background))
        var map = context
        map.concatenate(transform)

        // The frames around the big cities
        for frame in scene.names.placement.frames {
            let rect = CGRect(x: frame.box.left, y: frame.box.top, width: frame.box.width, height: frame.box.height)
            map.stroke(
                Path(roundedRect: rect, cornerRadius: c.frameRadius), with: .color(colors.frame), lineWidth: c.frameStroke)
        }

        // Lines on their casings: the casing outlines a line where it crosses another
        for lane in scene.lanes {
            map.stroke(
                lane.path, with: .color(colors.background),
                style: StrokeStyle(lineWidth: c.lineCasing, lineCap: .round, lineJoin: .round))
            map.stroke(
                lane.path, with: .color(lane.dimmed ? colors.dimLine : lane.color),
                style: StrokeStyle(lineWidth: c.lineStroke, lineCap: .round, lineJoin: .round))
        }

        // Disrupted stretches: the line fades out where trains don't run
        for section in scene.disrupted {
            map.stroke(section.path, with: .color(colors.background), style: StrokeStyle(lineWidth: c.lineStroke + 0.2))
            map.stroke(section.path, with: .color(section.pale), style: StrokeStyle(lineWidth: c.lineStroke))
        }

        // Station markers: a tick beside a lone line, a capsule across the lanes that call, a grey ring where trains
        // may pass, a dot where a line ends
        for mark in model.marks {
            let onLine = scene.isOnSelectedLine(mark)
            let ink = onLine ? colors.marker : colors.dimInk
            if mark.lone {
                let tick = model.tick(for: mark, side: scene.labelSides[mark.stationId] ?? .left)
                var path = Path()
                path.move(to: point(tick.from))
                path.addLine(to: point(tick.to))
                map.stroke(path, with: .color(ink), lineWidth: c.tickWidth)
            }
            for capsule in mark.capsules {
                stroke(capsule.from, capsule.to, width: c.capsuleWidth, color: ink, in: &map)
                stroke(capsule.from, capsule.to, width: c.capsuleWidth - c.capsuleRing * 2, color: colors.markerFill, in: &map)
            }
            let ringRadius = (c.capsuleWidth - c.capsuleRing) / 2
            for p in mark.irregular {
                map.fill(circle(p, ringRadius), with: .color(colors.markerFill))
                map.stroke(
                    circle(p, ringRadius), with: .color(onLine ? colors.dimInk : colors.dimLine), lineWidth: c.capsuleRing)
            }
            for p in mark.terminals { map.fill(circle(p, c.terminalDotRadius), with: .color(ink)) }
        }

        // The selected station: a soft glow under a translucent disc over its marker, with a crisp rim. Drawn in
        // points, so the blur's radius is the view's.
        if let halo = scene.halo {
            let centre = viewport.toPixels(halo.centre)
            let scale = viewport.scale
            let radius = halo.radius * scale
            let glow = RailMapFraming.selectedStationHalo.glow * scale
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: glow))
                layer.fill(circle(centre, radius + glow), with: .color(colors.selection.opacity(0.22)))
            }
            context.fill(circle(centre, radius), with: .color(colors.selection.opacity(0.18)))
            context.stroke(
                circle(centre, radius), with: .color(colors.selection),
                lineWidth: RailMapFraming.selectedStationHalo.rim * scale)
        }

        // Disruption badges, in place of the markers on the affected lanes
        for badge in scene.badges {
            stroke(badge.from, badge.to, width: c.badgeRadius * 2 + 0.44, color: colors.background, in: &map)
            stroke(badge.from, badge.to, width: c.badgeRadius * 2, color: colors.badge, in: &map)
            map.fill(exclamation(badge.centre, radius: c.badgeRadius), with: .color(colors.badgeInk))
        }

        // Station names, in Core Text: set once, drawn in the context's colour
        let ink = RailMapColors.cgColor(colors.palette.ink)
        let dimInk = RailMapColors.cgColor(colors.palette.dimInk)
        let cityInk = RailMapColors.cgColor(colors.palette.cityInk)
        let marks = Dictionary(model.marks.map { ($0.stationId, $0) }, uniquingKeysWith: { first, _ in first })
        context.withCGContext { cg in
            cg.concatenate(transform)
            for label in scene.names.labels {
                let dim = marks[label.stationId].map { !scene.isOnSelectedLine($0) } ?? false
                cg.setFillColor(dim ? dimInk : ink)
                for (line, origin) in label.lines { draw(line, at: origin, in: cg) }
            }
        }

        // The aeroplane beside Ben Gurion Airport
        if let plane = scene.names.plane {
            map.fill(planePath(centre: plane, height: model.airport.height), with: .color(colors.cityInk))
        }

        // City names in the corner of their frames
        context.withCGContext { cg in
            cg.concatenate(transform)
            cg.setFillColor(cityInk)
            for label in scene.names.cityLabels {
                let lift = cityLabelLift[label.id] ?? 0
                draw(label.line, at: CGPoint(x: label.origin.x, y: label.origin.y - lift), in: cg)
            }
        }

        // Where the line goes on past a framed stretch: an arrowhead on it at the view's edge, outlined to stand off
        // the lanes beside it
        let lineColor = scene.lanes.last { $0.lineId == scene.focusLine?.lineId }?.color ?? colors.marker
        for exit in exits {
            let height = Double(size.height)
            let stub = RailMapModel.exitStub(
                x: exit.x, edge: exit.edge, height: height, width: c.lineStroke * viewport.scale + 1)
            context.fill(
                Path(CGRect(x: stub.left, y: stub.top, width: stub.width, height: stub.height)),
                with: .color(colors.background))
            var arrow = Path()
            arrow.addLines(RailMapModel.exitArrowhead(x: exit.x, edge: exit.edge, height: height).map(point))
            arrow.closeSubpath()
            context.stroke(
                arrow, with: .color(colors.background), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            context.fill(arrow, with: .color(lineColor))
        }
    }

    // MARK: - shapes

    private func point(_ p: MapPoint) -> CGPoint { CGPoint(x: p.x, y: p.y) }

    private func circle(_ centre: MapPoint, _ radius: Double) -> Path {
        circle(point(centre), radius)
    }

    private func circle(_ centre: CGPoint, _ radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    }

    /// A round-capped stroke from `from` to `to`; a disc where they meet
    private func stroke(_ from: MapPoint, _ to: MapPoint, width: Double, color: Color, in context: inout GraphicsContext) {
        if from == to {
            context.fill(circle(from, width / 2), with: .color(color))
            return
        }
        var path = Path()
        path.move(to: point(from))
        path.addLine(to: point(to))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    /// A small "!" centred on `p`, sized for a badge disc of radius `radius` (`exclamationPath`)
    private func exclamation(_ p: MapPoint, radius: Double) -> Path {
        let s = radius / 1.4
        var path = Path(
            roundedRect: CGRect(x: p.x - 0.24 * s, y: p.y - 0.95 * s, width: 0.48 * s, height: 1.15 * s),
            cornerRadius: 0.24 * s)
        path.addPath(circle(MapPoint(x: p.x, y: p.y + 0.62 * s), 0.27 * s))
        return path
    }

    /// Material's "flight" glyph, nose up, `height` tall and centred on `centre` (`planePath`)
    private func planePath(centre: MapPoint, height: Double) -> Path {
        // The glyph's ink spans y 2…22 of its 24-unit box
        let s = height / 20
        var path = Path()
        path.move(to: CGPoint(x: 21, y: 16))
        path.addLine(to: CGPoint(x: 21, y: 14))
        path.addLine(to: CGPoint(x: 13, y: 9))
        path.addLine(to: CGPoint(x: 13, y: 3.5))
        path.addCurve(to: CGPoint(x: 11.5, y: 2), control1: CGPoint(x: 13, y: 2.67), control2: CGPoint(x: 12.33, y: 2))
        path.addCurve(to: CGPoint(x: 10, y: 3.5), control1: CGPoint(x: 10.67, y: 2), control2: CGPoint(x: 10, y: 2.67))
        path.addLine(to: CGPoint(x: 10, y: 9))
        path.addLine(to: CGPoint(x: 2, y: 14))
        path.addLine(to: CGPoint(x: 2, y: 16))
        path.addLine(to: CGPoint(x: 10, y: 13.5))
        path.addLine(to: CGPoint(x: 10, y: 19))
        path.addLine(to: CGPoint(x: 8, y: 20.5))
        path.addLine(to: CGPoint(x: 8, y: 22))
        path.addLine(to: CGPoint(x: 11.5, y: 21))
        path.addLine(to: CGPoint(x: 15, y: 22))
        path.addLine(to: CGPoint(x: 15, y: 20.5))
        path.addLine(to: CGPoint(x: 13, y: 19))
        path.addLine(to: CGPoint(x: 13, y: 13.5))
        path.closeSubpath()
        return path.applying(CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: centre.x - 12 * s, ty: centre.y - 12 * s))
    }

    /// A line of a name with its baseline's left end at `origin`, in map units (the text is set `textScale` times
    /// larger, and Core Text draws with y up)
    private func draw(_ line: CTLine, at origin: CGPoint, in cg: CGContext) {
        cg.saveGState()
        cg.translateBy(x: origin.x, y: origin.y)
        cg.scaleBy(x: 1 / RailMapNames.textScale, y: -1 / RailMapNames.textScale)
        cg.textMatrix = .identity
        cg.textPosition = .zero
        CTLineDraw(line, cg)
        cg.restoreGState()
    }
}
