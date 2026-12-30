import BetterRailKit
import BetterRailUI
import MapKit
import SwiftUI

/// Where an announced change is, in a box on its page as a disruption has (`DisruptionMap`): its lines side by side as
/// they run while it lasts, in grey where they don't, with the stations trains turn back at and the closed ones named.
/// A picture, not a control: it takes no touches.
struct UpdateMap: View {
    let update: ServiceUpdate

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @State private var picture: Picture?

    private static let height: CGFloat = 300

    private struct Picture {
        let drawing: ServiceStatusMap.Drawing
        let endpoints: [MapEndpoint]
        let region: MKMapRect
        let id = UUID()
    }

    private struct Key: Hashable {
        let shown: [String: ServiceStatusMap.Shown]
        let size: CGSize
        let language: AppLanguage
    }

    var body: some View {
        // A map with nothing to show takes no room
        if !update.lines.isEmpty {
            GeometryReader { geometry in
                ZStack {
                    Color(white: colorScheme == .dark ? 0.16 : 0.93)
                    if let picture { map(picture).transition(.opacity) }
                }
                .task(id: Key(shown: shown, size: geometry.size, language: language)) { await draw(in: geometry.size) }
            }
            .frame(height: Self.height)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func map(_ picture: Picture) -> some View {
        let isDark = colorScheme == .dark
        let grey = Color.closedTrack(isDark: isDark)
        let drawing = picture.drawing
        func stroke(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
        return Map(initialPosition: .rect(picture.region), interactionModes: []) {
            ForEach(drawing.network) { line in
                MapPolyline(coordinates: line.whole).stroke(Color(white: isDark ? 0.38 : 0.78), style: stroke(1))
            }
            ForEach(drawing.tracks) { track in
                MapPolyline(coordinates: track.whole).stroke(grey, style: stroke(drawing.lineWidth - 0.4))
            }
            ForEach(drawing.tracks) { track in
                ForEach(Array(track.running.enumerated()), id: \.offset) { _, run in
                    MapPolyline(coordinates: run)
                        .stroke(RailLines.line(track.id)?.fill.color ?? grey, style: stroke(drawing.lineWidth))
                }
            }
            MapEndpointsLayer(endpoints: picture.endpoints, isDark: isDark)
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {}
        // The map keeps its first position otherwise
        .id(picture.id)
    }

    private var shown: [String: ServiceStatusMap.Shown] {
        Dictionary(
            update.lines.map { line in
                (
                    line.id,
                    ServiceStatusMap.Shown(
                        route: line.stationIds, running: update.runningSegments(on: line),
                        ends: update.markedStations(on: line), cuts: update.closedStretches(on: line),
                        closed: Set(update.closedStationIds).intersection(line.stationIds))
                )
            }, uniquingKeysWith: { first, _ in first })
    }

    private func draw(in size: CGSize) async {
        guard size.width > 0,
            let (drawing, frame) = await ServiceStatusMap.drawing(
                shown, station: nil, showsNetwork: true, size: size, topInset: 0, metersPerPoint: nil),
            !Task.isCancelled
        else { return }
        let endpoints = frame.labelled(
            ServiceStatusMap.endpoints(of: drawing.tracks, lineIds: update.lines.map(\.id), station: nil, language: language),
            clearOf: drawing.tracks.map(\.whole), top: 0)
        withAnimation(.easeOut(duration: 0.2)) {
            picture = Picture(drawing: drawing, endpoints: endpoints, region: frame.region)
        }
    }
}
