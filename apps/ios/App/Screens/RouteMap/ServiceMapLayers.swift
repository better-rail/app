import BetterRailKit
import BetterRailUI
import MapKit
import SwiftUI

/// The service lines in their colours, side by side with a sliver of map between them where they share a track,
/// each with a darker edge, and the stretches no train serves washed out
struct ServiceLinesLayer: MapContent {
    let model: ServiceMapModel
    /// A route is drawn over the lines, which step back for it
    let recedes: Bool
    /// Over a dark map, where the lines take their quieter colours
    let isDark: Bool

    var body: some MapContent {
        let focus = model.focusedLines
        let stroke = model.stroke
        // A card about lines brings them forward again, route or not
        let recedes = recedes && focus == nil
        // Every piece keeps both its strokes whatever is in front, only their colours change: the map puts a stroke
        // added later over the ones it has, so an edge coming back would cover the lines
        ForEach(model.running) { piece in
            MapPolyline(coordinates: piece.coordinates)
                .stroke(
                    isInFront(piece.line.id, focus) && !recedes ? (isDark ? piece.line.nightEdge : piece.line.edge) : .clear,
                    style: StrokeStyle(lineWidth: stroke.width + 2 * stroke.edge, lineCap: .round, lineJoin: .round))
        }
        ForEach(model.running) { piece in
            MapPolyline(coordinates: piece.coordinates)
                .stroke(
                    (isDark ? piece.line.night : piece.line.color)
                        .opacity(isInFront(piece.line.id, focus) ? (recedes ? 0.35 : 1) : 0.15),
                    style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
        }
        // No trains: the line goes on in a pale wash of its own colour, as wide as it was, with a broken white thread
        // down its middle once it is wide enough to hold one. It steps back with its line. The map draws a dashed
        // stroke about twice as wide and as long as it is given, so the thread is given by halves.
        ForEach(model.closures) { closure in
            if let line = model.line(closure.lineId) {
                let fade = isInFront(closure.lineId, focus) ? (recedes ? 0.4 : 1) : 0.25
                MapPolyline(coordinates: closure.coordinates)
                    .stroke(
                        (isDark ? line.nightGhost : line.ghost).opacity(fade),
                        style: StrokeStyle(lineWidth: stroke.width + 2 * stroke.edge, lineCap: .butt, lineJoin: .round))
                MapPolyline(coordinates: closure.coordinates)
                    .stroke(
                        stroke.width >= 3 ? Color(white: isDark ? 0.1 : 1).opacity(fade) : .clear,
                        style: StrokeStyle(
                            lineWidth: stroke.width * 0.15, lineCap: .butt, lineJoin: .round,
                            dash: [stroke.width * 0.8, stroke.width * 0.7]))
            }
        }
    }

    private func isInFront(_ line: String, _ focus: Set<String>?) -> Bool {
        focus?.contains(line) ?? true
    }
}

/// Every station on the lines: a white pill across the lanes of the lines that call there, square to the track, and a
/// dot where one does. Part of the map's own drawing, so they stay on their lanes while the map is pinched. The ones
/// a drawn route marks itself are left to it.
struct StationMarksLayer: MapContent {
    let model: ServiceMapModel
    let hidden: Set<Int>
    /// A route is in front: the stations step back with the lines
    let recedes: Bool
    let isDark: Bool

    var body: some MapContent {
        let bars = model.stationBars(hidden: hidden, recedes: recedes)
        let stroke = model.stroke
        ForEach(bars) { bar in
            MapPolyline(coordinates: bar.span)
                .stroke(
                    Color(white: isDark ? 0.06 : 0.16).opacity(bar.isBack ? 0.25 : 1),
                    style: StrokeStyle(lineWidth: stroke.station + 2 * stroke.stationOutline, lineCap: .round))
        }
        ForEach(bars) { bar in
            MapPolyline(coordinates: bar.span)
                .stroke(
                    Color(white: isDark ? 0.86 : 1).opacity(bar.isBack ? (isDark ? 0.35 : 0.6) : 1),
                    style: StrokeStyle(lineWidth: stroke.station, lineCap: .round))
        }
    }
}

/// The stations' names, once there's room for them, and the ones picked out: the card's station, a drag's two ends
struct StationPinsLayer: MapContent {
    let model: ServiceMapModel
    let hidden: Set<Int>
    let highlighted: Set<Int>
    let tint: Color
    let name: (Int) -> String

    var body: some MapContent {
        let named = model.pins.filter { !hidden.contains($0.id) && (highlighted.contains($0.id) || model.detail == .city) }
        ForEach(named) { pin in
            let isHighlighted = highlighted.contains(pin.id)
            Annotation(name(pin.id), coordinate: pin.coordinate, anchor: .center) {
                StationPin(isHighlighted: isHighlighted, tint: tint)
            }
        }
    }
}

private struct StationPin: View {
    let isHighlighted: Bool
    let tint: Color

    var body: some View {
        Circle()
            .fill(isHighlighted ? tint : .clear)
            .stroke(isHighlighted ? .white : .clear, lineWidth: 3)
            .frame(width: 18, height: 18)
            .scaleEffect(isHighlighted ? 1 : 0.5)
            .shadow(color: .black.opacity(isHighlighted ? 0.3 : 0), radius: 3, y: 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: isHighlighted)
            // The map reads the touches itself, by the nearest station
            .allowsHitTesting(false)
    }
}

/// A mark on each line that isn't running as scheduled, where the trouble is
struct DisruptionBadgesLayer: MapContent {
    let model: ServiceMapModel

    var body: some MapContent {
        let focus = model.focusedLines
        // Smaller with the country small on the map, where full-size marks would cover the lines they are about
        let size: CGFloat = model.drawnMetersPerPoint > 600 ? 15 : 20
        ForEach(model.badges) { badge in
            // A card about other lines leaves this one's trouble greyed out behind them
            let isBack = focus.map { !$0.contains(badge.id) } ?? false
            Annotation("", coordinate: badge.coordinate, anchor: .center) {
                Image(systemName: "exclamationmark")
                    .font(.system(size: size * 0.55, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(badge.level.fill.color, in: .circle)
                    .overlay(Circle().stroke(.white, lineWidth: size / 10))
                    .shadow(color: .black.opacity(isBack ? 0 : 0.25), radius: 2, y: 1)
                    .saturation(isBack ? 0 : 1)
                    .opacity(isBack ? 0.35 : 1)
                    .scaleEffect(isBack ? 0.8 : 1)
                    .allowsHitTesting(false)
            }
            .annotationTitles(.hidden)
        }
    }
}

/// From the station picked up to the finger: dashed while it looks for a station, along the tracks once it has one
struct StationDragLayer: MapContent {
    let drag: StationDrag
    let tint: Color

    var body: some MapContent {
        MapPolyline(coordinates: drag.band)
            .stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
        MapPolyline(coordinates: drag.band)
            .stroke(
                tint,
                style: StrokeStyle(
                    lineWidth: 5, lineCap: .round, lineJoin: .round, dash: drag.targetId == nil ? [1, 10] : []))
    }
}
