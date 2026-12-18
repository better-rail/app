import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving a train station's stops in the 30 minutes after a train's arrival there, from the server's
/// `/stations/:id/buses` (Israel Railways' onward transport): a departure board by time. A line the
/// rider opens joins the station's recent lines, which route details names. RN has no such screen; the Android app's
/// older one is `ui/buses/BusesSheet.kt`.
struct BusesSheet: View {
    let stationId: Int
    /// The train's arrival at the station
    let time: Date

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @State private var buses = QueryState<StationBuses>()
    @State private var expansions = 0

    private var key: StationBusesKey { StationBusesKey(stationId: stationId, time: time, language: language) }

    var body: some View {
        let settings = environment.settings.settings
        BusesSheetContent(
            stationName: environment.stations.name(stationId, language), arrival: time, state: state,
            transitApp: settings.busTransitApp, mapsApp: settings.busMapsApp,
            onExpand: expand, onRetry: { Task { await refresh() } },
            onNavigate: { stop, app in
                // The rider's pick is kept; the Buses settings change it
                try? environment.settings.update { $0.busMapsApp = app }
                track(app.rawValue, "directions")
                open(BusLinks.directions(to: stop, in: app))
            },
            onOpenLine: { line, stop, app in
                try? environment.settings.update { $0.busTransitApp = app }
                track(app.rawValue, "line")
                open(BusLinks.line(line, from: stop, in: app, language: language))
            }
        )
        .refreshable { await refresh() }
        .haptic(.selection, trigger: expansions)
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

    /// An opened row's line is one the rider looks at here: route details names it next time
    private func expand(_ line: BusLine) {
        expansions += 1
        try? environment.busRecents.remember(line, stationId: stationId)
        environment.telemetry.track("bus_row_expanded")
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
    /// The train's arrival at the station
    let arrival: Date
    let state: State
    /// The apps the rider opens lines in, and walking directions in; nil until they pick
    var transitApp: TransitApp?
    var mapsApp: MapsApp?
    /// A row opened, with its line
    let onExpand: (BusLine) -> Void
    let onRetry: () -> Void
    /// Walking directions to a stop, in the maps app the rider picked
    let onNavigate: (BusStop, MapsApp) -> Void
    /// The line, from the stop it leaves from
    let onOpenLine: (BusLine, BusStop?, TransitApp) -> Void
    var now = Date.now

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var query = ""
    @State private var isSearching = false
    @FocusState private var isSearchFocused: Bool
    @State private var expandedRow: String?

    private var buses: StationBuses? {
        if case .loaded(let buses) = state { buses } else { nil }
    }

    var body: some View {
        ScrollViewReader { proxy in
            content
                // An opened row near the sheet's edge scrolls its actions into view
                .onChange(of: expandedRow) { _, row in
                    guard let row else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(260))
                        withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(row) }
                    }
                }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                if isSearching { searchField.padding(.bottom, Spacing[3]) }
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
                    board(buses)
                }
            }
            .padding(.horizontal, Spacing[4])
            .padding(.bottom, Spacing[5])
        }
        .background(theme.colors.background.color.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { isSearching.toggle() }
                    if isSearching { isSearchFocused = true } else { query = "" }
                } label: {
                    Image(systemName: isSearching ? "xmark.circle" : "magnifyingglass")
                        .foregroundStyle(Color.primary)
                }
                .accessibilityLabel(isSearching ? Localized.string("common.close") : NativeStrings.string("buses.search"))
                .accessibilityIdentifier("bus-search-button")
            }
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private var isBeforeArrival: Bool { arrival > now }

    private var heading: some View {
        let start = buses?.windowStart ?? max(arrival, now)
        let window =
            isBeforeArrival
            ? NativeStrings.string(
                "buses.board.afterArrival", NativeStrings.ltr(ClockFormat.time(start, use12Hour: uses12HourClock)))
            : NativeStrings.string("buses.board.next")
        return VStack(alignment: .leading, spacing: 2) {
            SheetTitle(text: NativeStrings.string("buses.board.title", stationName))
            Text(verbatim: window)
                .font(.heebo(15))
                .foregroundStyle(theme.colors.dim)
        }
        .padding(.bottom, Spacing[3])
    }

    @ViewBuilder private func board(_ buses: StationBuses) -> some View {
        let rows = BusLines.board(BusLines.search(buses, query: query))
        if rows.isEmpty {
            message(query.trimmingCharacters(in: .whitespaces).isEmpty ? "buses.noBuses" : "buses.noResults")
        } else {
            SheetSettingsGroup {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    BusBoardRow(
                        row: row, isBeforeArrival: isBeforeArrival,
                        isFirst: index == 0, isExpanded: expandedRow == row.id,
                        onToggle: { toggle(row) }, transitApp: transitApp, mapsApp: mapsApp,
                        onNavigate: onNavigate, onOpen: { onOpenLine(row.line, row.stop, $0) }
                    )
                    .id(row.id)
                }
            }
        }
    }

    private func toggle(_ row: BoardRow) {
        let opens = expandedRow != row.id
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expandedRow = opens ? row.id : nil }
        if opens { onExpand(row.line) }
    }

    private var searchField: some View {
        HStack(spacing: Spacing[2]) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.colors.label)
                .accessibilityHidden(true)
            TextField(NativeStrings.string("buses.search"), text: $query)
                .font(.heebo(16))
                .focused($isSearchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("bus-search-field")
        }
        .padding(.horizontal, Spacing[3])
        .frame(minHeight: 40)
        .background(theme.colors.secondaryBackground, in: .capsule)
        .transition(.opacity)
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
        stops: [
            BusStop(code: "42220", name: "ת.רכבת חדרה מערב/רציפים", distance: 123, lat: 32.4, lon: 34.9),
            BusStop(code: "42221", name: "ת.רכבת חדרה מערב/הורדה", distance: 240, lat: 32.4, lon: 34.9),
        ],
        departures: [
            departure("a", "60א", "קידמה/התמדה", 1), departure("b", "20", "מתחם אנרג'י", 9, live: true),
            departure("b", "20", "מתחם אנרג'י", 24), departure("c", "142", "ת. מרכזית חדרה", 12),
        ])
    return NavigationStack {
        BusesSheetContent(
            stationName: "חדרה - מערב", arrival: start, state: .loaded(buses), onExpand: { _ in }, onRetry: {},
            onNavigate: { _, _ in }, onOpenLine: { _, _, _ in })
    }
    .appLanguage(.hebrew)
}
#endif
