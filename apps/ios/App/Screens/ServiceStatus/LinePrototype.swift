import BetterRailKit
import BetterRailTracks
import BetterRailUI
import MapKit
import SwiftUI

/// Prototype: the line's page. A train whose route changed opens on a page of its own. `-lineProto <train>` opens it.
struct LinePrototype: View {
    let line: RailLine
    let status: LineStatus

    @State private var selected: Int?
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
        let trains = status.trainList
        let entries =
            trains.entries(of: .cancelled) + trains.entries(of: .partlyCancelled) + trains.entries(of: .delayed)
        VStack(alignment: .leading, spacing: 0) {
            LinePrototypeMap(line: line, entry: nil)
                .frame(height: 300)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .padding(.bottom, Spacing[5])
            Text(line.name(in: language)).font(.heebo(26, weight: .bold)).foregroundStyle(theme.colors.text)
            Text(verbatim: "שינויים בחלק מהרכבות").font(.heebo(16)).foregroundStyle(theme.colors.label)
                .padding(.bottom, Spacing[3])
            ForEach(entries) { entry in
                if entry.id != entries.first?.id {
                    Rectangle().fill(theme.colors.text.color.opacity(0.12)).frame(height: 1 / displayScale)
                }
                if entry.kind == .partlyCancelled {
                    Button { selected = entry.train.trainNumber } label: { row(entry, text: text) }
                        .buttonStyle(.plain)
                } else {
                    row(entry, text: text)
                }
            }
        }
        .navigationDestination(item: $selected) { number in
            if let entry = entries.first(where: { $0.train.trainNumber == number }) {
                TrainPrototype(line: line, entry: entry)
            }
        }
        .task {
            let number = UserDefaults.standard.integer(forKey: "lineProto")
            guard number > 1 else { return }
            try? await Task.sleep(for: .seconds(2))
            selected = number
        }
    }

    private func row(_ entry: LineTrains.Entry, text: ServiceStatusText) -> some View {
        HStack(spacing: Spacing[3]) {
            Text(verbatim: String(entry.train.trainNumber))
                .font(.heebo(15, weight: .bold)).monospacedDigit()
                .foregroundStyle(theme.colors.text)
                .frame(minWidth: 44).padding(4)
                .background(theme.colors.label.color.opacity(0.16), in: .rect(cornerRadius: 7, style: .continuous))
            Text(text.trainHeading(entry)).font(.heebo(17, weight: .medium)).foregroundStyle(theme.colors.text)
            Spacer(minLength: 0)
            Group {
                switch entry.kind {
                case .cancelled: Text(verbatim: "בוטלה").foregroundStyle(theme.colors.error)
                case .partlyCancelled: Text(verbatim: "שינוי מסלול").foregroundStyle(theme.colors.label)
                default: Text(verbatim: "איחור \(entry.train.delayMinutes) דק׳").foregroundStyle(theme.colors.label)
                }
            }
            .font(.heebo(16)).monospacedDigit()
            if entry.kind == .partlyCancelled {
                Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.colors.label)
            }
        }
        .frame(minHeight: 54)
        .contentShape(.rect)
    }
}

/// Prototype: a train whose route changed, pushed from its line's page: where it runs, and its stations in the order
/// it reaches them, the ones it leaves out struck through in their place
struct TrainPrototype: View {
    let line: RailLine
    let entry: LineTrains.Entry

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LinePrototypeMap(line: line, entry: entry)
                    .frame(height: 300)
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .padding(.bottom, Spacing[5])
                Text(text.trainHeading(entry)).font(.heebo(26, weight: .bold)).foregroundStyle(theme.colors.text)
                if entry.train.delayMinutes > 5 {
                    Text(verbatim: "איחור \(entry.train.delayMinutes) דק׳").font(.heebo(16))
                        .foregroundStyle(theme.colors.label)
                }
                stops(text).padding(.top, Spacing[4])
            }
            .padding(Spacing[4])
        }
        .background(theme.colors.background)
        .statusNavigationBar(title: "רכבת \(entry.train.trainNumber)")
    }

    private func stops(_ text: ServiceStatusText) -> some View {
        let ids = entry.route(on: line)
        let run = entry.runRange(in: ids)
        let skipped = Set(entry.train.skippedStationIds ?? [])
        return VStack(spacing: 0) {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                let calls = run.contains(index) && !skipped.contains(id)
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        rail(index > 0, runs: run.contains(index) && run.contains(index - 1))
                        rail(index < ids.count - 1, runs: run.contains(index) && run.contains(index + 1))
                    }
                    .frame(width: 48)
                    .overlay { mark(calls: calls, isEnd: index == run.lowerBound || index == run.upperBound) }
                    .accessibilityHidden(true)
                    Text(text.stationName(id))
                        .font(.heebo(16, weight: index == run.lowerBound || index == run.upperBound ? .bold : .regular))
                        .strikethrough(!calls)
                        .foregroundStyle(calls ? theme.colors.text : theme.colors.label)
                        .lineLimit(1)
                    Spacer(minLength: Spacing[3])
                    if let time = time(index, run: run, count: ids.count) {
                        Text(verbatim: ServiceStatusText.clockTime(time))
                            .font(.heebo(16, weight: calls ? .bold : .regular)).monospacedDigit()
                            .strikethrough(!calls)
                            .foregroundStyle(calls ? theme.colors.text : theme.colors.label)
                    }
                }
                .padding(.trailing, Spacing[4])
                .frame(height: 46)
            }
        }
        .padding(.vertical, Spacing[2])
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func time(_ index: Int, run: ClosedRange<Int>, count: Int) -> String? {
        if index == run.lowerBound { return entry.departureTime }
        if index == 0 { return entry.train.departureTime }
        if index == count - 1, index == run.upperBound { return entry.train.arrivalTime }
        return nil
    }

    private func rail(_ isDrawn: Bool, runs: Bool) -> some View {
        Rectangle().fill(isDrawn ? (runs ? line.fill.color : LinePrototypeMap.grey) : .clear).frame(width: 6)
    }

    /// A ring where it calls, as on the line's page; a small dot on the rail where it doesn't
    @ViewBuilder private func mark(calls: Bool, isEnd: Bool) -> some View {
        if calls {
            Circle().fill(theme.colors.tertiaryBackground).frame(width: isEnd ? 18 : 14, height: isEnd ? 18 : 14)
                .overlay { Circle().strokeBorder(line.fill.color, lineWidth: isEnd ? 4 : 3) }
        }
    }
}

extension LineTrains.Entry {
    /// The line's stations between the train's scheduled ends, in the order it reaches them
    func route(on line: RailLine) -> [String] {
        let ids = line.stationIds
        guard let start = ids.firstIndex(of: train.originStationId), let end = ids.firstIndex(of: train.destinationStationId)
        else { return ids }
        return start <= end ? Array(ids[start...end]) : ids[end...start].reversed()
    }

    /// The part of `route` it runs, whether or not it calls at every station there
    func runRange(in route: [String]) -> ClosedRange<Int> {
        let start = lateOrigin.flatMap(route.firstIndex) ?? 0
        let end = earlyDestination.flatMap(route.firstIndex) ?? route.count - 1
        return start...max(start, end)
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

    static let grey = Color(white: 0.72)
    private static let telAviv = ["3600", "3700", "4600", "4900"]

    var body: some View {
        let ids = line.stationIds
        // What the train runs, in one piece: a station it passes without calling is still on its way
        let route = entry?.route(on: line) ?? ids
        let runs = [entry.map { Array(route[$0.runRange(in: route)]) } ?? ids]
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
                    .stroke(Self.grey, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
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
