import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving a train station's stops around a train's arrival there, from the server's `/stations/:id/buses`
/// (Israel Railways' onward transport). The rider's own lines for the station come first, then every line by stop;
/// the star on a line keeps it among theirs, which is also what route details lists under the station. RN has no
/// such screen; the Android app's is `ui/buses/BusesSheet.kt`.
struct BusesSheet: View {
    let stationId: Int
    /// The train's arrival at the station
    let time: Date

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @State private var buses = QueryState<StationBuses>()
    @State private var toggles = 0

    private var key: StationBusesKey { StationBusesKey(stationId: stationId, time: time, language: language) }

    var body: some View {
        let saved = environment.busLines.lines(stationId: stationId)
        let settings = environment.settings.settings
        BusesSheetContent(
            stationName: environment.stations.name(stationId, language),
            time: buses.data?.windowStart ?? max(time, .now), state: state, saved: saved,
            transitApp: settings.busTransitApp, mapsApp: settings.busMapsApp,
            onToggle: toggle, onRetry: { Task { await refresh() } },
            onNavigate: { stop, app in
                // The rider's pick is kept; the Buses settings change it
                try? environment.settings.update { $0.busMapsApp = app }
                track(app.rawValue, "directions")
                open(BusLinks.directions(to: stop, in: app))
            },
            onOpenStop: { stop, app in
                try? environment.settings.update { $0.busTransitApp = app }
                track(app.rawValue, "stop")
                open(BusLinks.stop(stop, in: app, language: language))
            },
            onOpenLine: { line, stop, app in
                try? environment.settings.update { $0.busTransitApp = app }
                track(app.rawValue, "line")
                open(BusLinks.line(line, from: stop, in: app, language: language))
            }
        )
        .refreshable { await refresh() }
        .haptic(.impactLight, trigger: toggles)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task(id: key) { await observe() }
        // Station ids aren't sent, as on Android
        .onAppear { environment.telemetry.track("buses_sheet_opened") }
    }

    private var state: BusesSheetContent.State {
        if let data = buses.data { return .loaded(data) }
        return buses.error == nil || buses.isFetching ? .loading : .unavailable
    }

    private func observe() async {
        let key = key
        let api = BusesAPI(client: environment.api)
        let observation = await environment.queryClient.observe(key, options: .stationBuses) {
            try await api.getBuses(stationId: key.stationId, time: key.time, language: key.language)
        }
        for await state in observation { buses = state }
    }

    private func refresh() async {
        let key = key
        await environment.queryClient.invalidate(StationBusesKey.self) { $0 == key }
    }

    private func toggle(_ line: BusLine) {
        guard let isSaved = try? environment.busLines.toggle(line, stationId: stationId) else { return }
        toggles += 1
        environment.telemetry.track(isSaved ? "bus_line_saved" : "bus_line_removed", ["line": line.line])
    }

    /// Opens the first link an app on the phone takes: an app's own scheme, or a universal link its app claims. Only
    /// when none does, the last link opens as a website.
    private func open(_ links: [URL]) {
        guard let link = links.first else { return }
        let rest = Array(links.dropFirst())
        let isWeb = link.scheme == "https"
        UIApplication.shared.open(link, options: isWeb ? [.universalLinksOnly: true] : [:]) { opened in
            guard !opened else { return }
            Task { @MainActor in
                if !rest.isEmpty { open(rest) } else if isWeb { UIApplication.shared.open(link) }
            }
        }
    }

    private func track(_ app: String, _ kind: String) {
        environment.telemetry.track("bus_opened_in_app", ["app": app, "kind": kind])
    }
}

struct BusesSheetContent: View {
    enum State {
        case loading
        case unavailable
        case loaded(StationBuses)
    }

    let stationName: String
    /// The start of the window the departures cover
    let time: Date
    let state: State
    let saved: [SavedBusLine]
    /// The apps the rider opens lines and stops, and walking directions, in; nil until they pick
    var transitApp: TransitApp?
    var mapsApp: MapsApp?
    let onToggle: (BusLine) -> Void
    let onRetry: () -> Void
    /// Walking directions to a stop, in the maps app the rider picked
    let onNavigate: (BusStop, MapsApp) -> Void
    let onOpenStop: (BusStop, TransitApp) -> Void
    /// The line, and the stop it leaves from when it's running
    let onOpenLine: (BusLine, BusStop?, TransitApp) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var buses: StationBuses? {
        if case .loaded(let buses) = state { buses } else { nil }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                // A search looks through every line, the rider's among them
                if !isSearching { myLines }
                switch state {
                case .loading:
                    ProgressView()
                        .controlSize(.large)
                        .tint(.gray)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Spacing[6])
                case .unavailable:
                    VStack(spacing: 0) {
                        message("buses.unavailable")
                        Button(action: onRetry) {
                            Text(Localized.string("common.tryAgain"))
                                .font(.heebo(16, weight: .medium))
                                .foregroundStyle(theme.colors.accentText)
                                .padding(Spacing[3])
                                .contentShape(.rect)
                        }
                        .buttonStyle(.unstyled)
                        .padding(.top, -Spacing[4])
                    }
                    .frame(maxWidth: .infinity)
                case .loaded(let buses):
                    let sections = BusLines.stopSections(BusLines.search(buses, query: query))
                    if sections.isEmpty {
                        message(isSearching ? "buses.noResults" : "buses.noBuses")
                    } else {
                        if !isSearching { sectionTitle("buses.allLines") }
                        ForEach(sections, id: \.stop.code) { section in
                            stopHeader(section.stop)
                            SheetSettingsGroup {
                                ForEach(Array(section.lines.enumerated()), id: \.element.id) { index, line in
                                    row(line, isFirst: index == 0)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing[4])
            .padding(.bottom, Spacing[5])
            // A starred line slides into the rider's lines above, rather than the list jumping under the finger
            .animation(reduceMotion ? nil : .snappy, value: saved)
        }
        .background(theme.colors.background.color.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $query, placement: .navigationBarDrawer(displayMode: .always),
            prompt: NativeStrings.string("buses.search"))
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            SheetTitle(text: NativeStrings.string("buses.title"))
            Text(verbatim: "\(stationName) · \(NativeStrings.string("buses.around", ClockFormat.time(time, use12Hour: uses12HourClock)))")
                .font(.heebo(15))
                .foregroundStyle(theme.colors.dim)
        }
        .padding(.bottom, Spacing[2])
    }

    /// The rider's lines for the station, leaving from whichever stop; before any is chosen, how to choose
    @ViewBuilder private var myLines: some View {
        sectionTitle("buses.myLines")
        if saved.isEmpty {
            Text(NativeStrings.string("buses.myLinesHint"))
                .font(.heebo(14))
                .foregroundStyle(theme.colors.text)
                .opacity(0.8)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, Spacing[3])
                .padding(.bottom, Spacing[4])
        } else {
            let stops = Dictionary(
                (buses?.stops ?? []).map { ($0.code, $0.name) }, uniquingKeysWith: { first, _ in first })
            SheetSettingsGroup {
                ForEach(Array(BusLines.myLines(buses, saved: saved).enumerated()), id: \.element.id) { index, line in
                    row(line, stopName: stops[line.stopCode], isFirst: index == 0)
                }
            }
        }
    }

    private func row(_ line: BusLine, stopName: String? = nil, isFirst: Bool) -> some View {
        BusLineRow(
            line: line, stopName: stopName, isSaved: saved.contains { $0.id == line.id }, isLoaded: buses != nil,
            isFirst: isFirst, onToggle: { onToggle(line) }, preferredApp: transitApp,
            onOpen: { app in onOpenLine(line, buses?.stops.first { $0.code == line.stopCode }, app) })
    }

    /// The filter sheet's group title
    private func sectionTitle(_ key: String) -> some View {
        Text(NativeStrings.string(key))
            .font(.heebo(16, weight: .semibold))
            .foregroundStyle(theme.colors.label)
            .padding(.leading, Spacing[3])
            .padding(.top, Spacing[2])
            .padding(.bottom, Spacing[1])
            .accessibilityAddTraits(.isHeader)
    }

    private func stopHeader(_ stop: BusStop) -> some View {
        HStack(alignment: .center, spacing: Spacing[2]) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: stop.name.isEmpty ? NativeStrings.string("buses.stopCode", stop.code) : stop.name)
                    .font(.heebo(16.5, weight: .semibold))
                    .foregroundStyle(theme.colors.text)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 4) {
                    // The walk to it
                    if stop.distance != nil {
                        Image(systemName: "figure.walk")
                            .font(.system(size: 12, weight: .medium))
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: stopDetails(stop)).font(.heebo(14))
                }
                .foregroundStyle(theme.colors.label)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            stopMenu(stop)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel(NativeStrings.string("buses.stopActions"))
                .accessibilityIdentifier("bus-stop-menu-\(stop.code)")
        }
        .padding(.leading, Spacing[3])
        .padding(.trailing, Spacing[1])
        .padding(.top, Spacing[2])
        .padding(.bottom, Spacing[2])
    }

    /// Walking directions in the rider's maps app on a tap, once they picked one; the menu also opens the stop in
    /// the transit apps
    @ViewBuilder private func stopMenu(_ stop: BusStop) -> some View {
        let label = Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 34, height: 34)
        if let mapsApp, stop.hasLocation {
            Menu { stopMenuItems(stop) } label: { label } primaryAction: { onNavigate(stop, mapsApp) }
        } else {
            Menu { stopMenuItems(stop) } label: { label }
        }
    }

    @ViewBuilder private func stopMenuItems(_ stop: BusStop) -> some View {
        if stop.hasLocation {
            Section(NativeStrings.string("buses.navigate")) {
                ForEach(MapsApp.allCases, id: \.self) { app in
                    appButton(app.title, isPreferred: app == mapsApp) { onNavigate(stop, app) }
                }
            }
        }
        Section(NativeStrings.string("buses.openStopIn")) {
            ForEach(TransitApp.allCases, id: \.self) { app in
                appButton(app.title, isPreferred: app == transitApp) { onOpenStop(stop, app) }
            }
        }
    }

    private func appButton(_ title: String, isPreferred: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isPreferred { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private func stopDetails(_ stop: BusStop) -> String {
        let distance = stop.distance.map { NativeStrings.string("buses.distance", $0) }
        let code = stop.name.isEmpty ? nil : NativeStrings.string("buses.stopCode", stop.code)
        return [distance, code].compactMap { $0 }.joined(separator: " · ")
    }

    private func message(_ key: String) -> some View {
        Text(NativeStrings.string(key))
            .font(.heebo(16))
            .foregroundStyle(theme.colors.dim)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing[5])
    }
}

#if DEBUG
#Preview("Buses") {
    let start = Date.now.addingTimeInterval(600)
    func departure(_ id: String, _ line: String, _ destination: String, _ minutes: Double, live: Bool = false) -> BusDeparture {
        BusDeparture(
            lineId: id, line: line, operator: "אגד", destination: destination, stopCode: "42220",
            time: (start.timeIntervalSince1970 + minutes * 60) * 1000, live: live)
    }
    let buses = StationBuses(
        stationId: 3100, time: start.timeIntervalSince1970 * 1000,
        stops: [BusStop(code: "42220", name: "ת.רכבת חדרה מערב/רציפים", distance: 123, lat: 32.4, lon: 34.9)],
        departures: [
            departure("a", "60א", "קידמה/התמדה", 7), departure("b", "20", "מתחם אנרג'י", 9, live: true),
            departure("b", "20", "מתחם אנרג'י", 24), departure("c", "142", "ת. מרכזית חדרה", 12),
        ])
    return NavigationStack {
        BusesSheetContent(
            stationName: "חדרה - מערב", time: start, state: .loaded(buses),
            saved: [SavedBusLine(id: "b", line: "20", destination: "מתחם אנרג'י")], onToggle: { _ in }, onRetry: {},
            onNavigate: { _, _ in }, onOpenStop: { _, _ in }, onOpenLine: { _, _, _ in })
    }
    .appLanguage(.hebrew)
}
#endif
