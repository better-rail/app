import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// Prototype: the line's page as a map with one thing to say at a time. `-lineProto <train>` opens it on a train.
struct LinePrototype: View {
    let line: RailLine
    let status: LineStatus

    @State private var selected: Int? = {
        let number = UserDefaults.standard.integer(forKey: "lineProto")
        return number > 1 ? number : nil
    }()
    @State private var showsLate = false
    @State private var showsSkipped = false
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
        let trains = status.trainList
        let entry = trains.entries.first { $0.train.trainNumber == selected }
        VStack(alignment: .leading, spacing: 0) {
            LinePrototypeMap(line: line, entry: entry)
                .frame(height: 300)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .id(selected)
            Group {
                if let entry {
                    detail(entry, text: text)
                } else {
                    overview(trains, text: text)
                }
            }
            .padding(.top, Spacing[5])
        }
    }

    private func overview(_ trains: LineTrains, text: ServiceStatusText) -> some View {
        let late = trains.entries(of: .delayed)
        let others = trains.entries(of: .cancelled) + trains.entries(of: .partlyCancelled)
        return VStack(alignment: .leading, spacing: 0) {
            Text(line.name(in: language)).font(.heebo(26, weight: .bold)).foregroundStyle(theme.colors.text)
            Text(verbatim: "שינויים בחלק מהרכבות").font(.heebo(16)).foregroundStyle(theme.colors.label)
                .padding(.bottom, Spacing[3])
            ForEach(others) { entry in
                Button {
                    if entry.kind == .partlyCancelled { selected = entry.train.trainNumber }
                } label: {
                    row {
                        badge(entry)
                        Text(text.trainHeading(entry)).font(.heebo(17, weight: .medium)).foregroundStyle(theme.colors.text)
                    } value: {
                        Text(verbatim: entry.kind == .cancelled ? "בוטלה" : "שינוי מסלול")
                            .foregroundStyle(entry.kind == .cancelled ? theme.colors.error.color : theme.colors.label.color)
                    } symbol: {
                        entry.kind == .cancelled ? nil : "chevron.forward"
                    }
                }
                .buttonStyle(.plain)
                separator
            }
            Button {
                withAnimation(.snappy) { showsLate.toggle() }
            } label: {
                row {
                    Text(verbatim: "\(late.count) רכבות מאחרות").font(.heebo(17, weight: .medium))
                        .foregroundStyle(theme.colors.text)
                } value: {
                    Text(verbatim: "עד \(late.map(\.train.delayMinutes).max() ?? 0) דק׳").foregroundStyle(theme.colors.label)
                } symbol: {
                    showsLate ? "chevron.up" : "chevron.down"
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func detail(_ entry: LineTrains.Entry, text: ServiceStatusText) -> some View {
        let skipped = entry.skippedOnTheWay(on: line)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing[3]) {
                badge(entry)
                Text(text.trainHeading(entry)).font(.heebo(26, weight: .bold)).foregroundStyle(theme.colors.text)
                Spacer()
                Button {
                    selected = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(theme.colors.label)
                        .frame(width: 32, height: 32).background(theme.colors.label.color.opacity(0.14), in: .circle)
                        .frame(width: 44, height: 44)
                }
            }
            .padding(.bottom, Spacing[2])
            if let origin = entry.lateOrigin {
                fact("יוצאת מ\((try? Stations.current.get())?[origin]?.shortName(in: language) ?? "")",
                    ServiceStatusText.clockTime(entry.departureTime))
            }
            if entry.train.delayMinutes > 5 {
                separator
                fact("איחור", "\(entry.train.delayMinutes) דק׳")
            }
            if !skipped.isEmpty {
                separator
                Button {
                    withAnimation(.snappy) { showsSkipped.toggle() }
                } label: {
                    row {
                        Text(verbatim: "לא עוצרת ב־\(skipped.count) תחנות").font(.heebo(17)).foregroundStyle(theme.colors.text)
                    } value: {
                        EmptyView()
                    } symbol: {
                        showsSkipped ? "chevron.up" : "chevron.down"
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        row {
            Text(verbatim: title).font(.heebo(17)).foregroundStyle(theme.colors.text)
        } value: {
            Text(verbatim: value).font(.heebo(17, weight: .bold)).foregroundStyle(theme.colors.text)
        } symbol: {
            nil
        }
    }

    private func row(
        @ViewBuilder title: () -> some View, @ViewBuilder value: () -> some View, symbol: () -> String?
    ) -> some View {
        HStack(spacing: Spacing[3]) {
            title()
            Spacer(minLength: 0)
            value().font(.heebo(16)).monospacedDigit()
            if let symbol = symbol() {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.colors.label)
            }
        }
        .frame(minHeight: 54)
        .contentShape(.rect)
    }

    private var separator: some View {
        Rectangle().fill(theme.colors.text.color.opacity(0.12)).frame(height: 1 / displayScale)
    }

    private func badge(_ entry: LineTrains.Entry) -> some View {
        Text(verbatim: String(entry.train.trainNumber))
            .font(.heebo(15, weight: .bold)).monospacedDigit()
            .foregroundStyle(theme.colors.text)
            .frame(minWidth: 44).padding(.vertical, 4).padding(.horizontal, 4)
            .background(theme.colors.label.color.opacity(0.16), in: .rect(cornerRadius: 7, style: .continuous))
    }
}

/// Apple's map in the grey of the Duo's home screen, and one line on it: in its colour where the train calls, grey
/// where it doesn't
struct LinePrototypeMap: View {
    let line: RailLine
    let entry: LineTrains.Entry?

    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    private struct Name: Identifiable {
        let id: String
        let text: String
        let coordinate: CLLocationCoordinate2D
        let isTrailing: Bool
    }

    private static let telAviv = ["3600", "3700", "4600", "4900"]

    var body: some View {
        let ids = line.stationIds
        let missed = Set(entry?.missedSection(on: line)?.stationIds ?? [])
        // Runs of stations where the train calls; the line between is grey
        let calls = ids.indices.split { missed.contains(ids[$0]) }.map { $0.map { ids[$0] } }
        let runs = entry == nil ? [ids] : calls
        let all = track(ids)
        let color = line.fill.color
        Map(initialPosition: .rect(region(all)), interactionModes: []) {
            MapPolygon(coordinates: [
                CLLocationCoordinate2D(latitude: 50, longitude: 10), CLLocationCoordinate2D(latitude: 50, longitude: 60),
                CLLocationCoordinate2D(latitude: 10, longitude: 60), CLLocationCoordinate2D(latitude: 10, longitude: 10),
            ])
            .foregroundStyle(colorScheme == .dark ? Color(white: 0.13).opacity(0.62) : Color(white: 0.9).opacity(0.62))
            .mapOverlayLevel(level: .aboveRoads)
            if entry != nil {
                MapPolyline(coordinates: all)
                    .stroke(Color(white: 0.66), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .mapOverlayLevel(level: .aboveLabels)
            }
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                if run.count > 1 {
                    MapPolyline(coordinates: track(run))
                        .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                        .mapOverlayLevel(level: .aboveLabels)
                }
            }
            // Nothing to see: keeps the map's own names and road numbers out from under the line's
            ForEach(names(runs)) { name in
                Annotation("", coordinate: name.coordinate) { Color.clear.frame(width: 210, height: 64) }
                    .annotationTitles(.hidden)
            }
            ForEach(names(runs)) { name in
                Annotation("", coordinate: name.coordinate, anchor: .center) {
                    Circle().fill(.white).frame(width: 15, height: 15)
                        .overlay { Circle().strokeBorder(color, lineWidth: 4) }
                        .overlay(alignment: name.isTrailing ? .leading : .trailing) {
                            Text(name.text).font(.heebo(16, weight: .bold))
                                .foregroundStyle(colorScheme == .dark ? .white : Color(white: 0.1))
                                .shadow(color: colorScheme == .dark ? .black : .white, radius: 1.5)
                                .shadow(color: colorScheme == .dark ? .black : .white, radius: 1.5)
                                .fixedSize()
                                .offset(x: name.isTrailing ? 22 : -22)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .allowsHitTesting(false)
    }

    /// The ends of what runs, Tel Aviv as one place
    private func names(_ runs: [[String]]) -> [Name] {
        var found: [Name] = []
        var hasTelAviv = false
        for id in runs.flatMap({ [$0.first, $0.last].compactMap(\.self) }) {
            let isTelAviv = Self.telAviv.contains(id)
            if isTelAviv, hasTelAviv { continue }
            hasTelAviv = hasTelAviv || isTelAviv
            let place = isTelAviv ? "3700" : id
            guard !found.contains(where: { $0.id == place }), let stop = stop(place) else { continue }
            let name = (try? Stations.current.get())?[place]?.shortName(in: language) ?? ""
            found.append(
                Name(
                    id: place, text: isTelAviv ? "תל אביב" : name, coordinate: stop.coordinate.location,
                    isTrailing: place == "5000"))
        }
        return found
    }

    private func stop(_ id: String) -> (id: Int, coordinate: TrackCoordinate)? {
        guard let number = Int(id), let station = (try? Stations.current.get())?[id] else { return nil }
        return (number, RailwayNetwork.current?.trackCoordinate(ofStation: number)
            ?? TrackCoordinate(latitude: station.lat, longitude: station.lon))
    }

    private func track(_ ids: [String]) -> [CLLocationCoordinate2D] {
        let stops = ids.compactMap(stop)
        return (RailwayNetwork.current?.line(through: stops) ?? stops.map(\.coordinate)).map(\.location)
    }

    private func region(_ path: [CLLocationCoordinate2D]) -> MKMapRect {
        let rect = path.map(MKMapPoint.init).reduce(MKMapRect.null) {
            $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 1, height: 1)))
        }
        return rect.insetBy(dx: -rect.width * 0.25, dy: -rect.height * 0.09)
    }
}
