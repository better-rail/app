import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving a train station's stops in the hour after a train's arrival there, from the server's
/// `/stations/:id/buses` (Israel Railways' onward transport): a departure board by time. Lines the rider
/// stars here are the ones route details shows. RN has no such screen; the Android app's is
/// `ui/buses/BusesSheet.kt`.
struct BusesSheet: View {
    let stationId: Int
    /// The train's arrival at the station
    let time: Date
    /// The line to open on the board, as route details' card for it was tapped
    var openLine: String?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @Environment(\.scenePhase) private var scenePhase
    @State private var buses = QueryState<StationBuses>()
    @State private var expansions = 0
    @State private var installedTransitApps: [TransitApp] = []

    private var key: StationBusesKey { StationBusesKey(stationId: stationId, time: time, language: language) }
    private var opener: BusOpener { BusOpener(environment: environment, language: language) }

    var body: some View {
        let settings = environment.settings.settings
        BusesSheetContent(
            stationName: environment.stations.name(stationId, language), state: state,
            transitApp: settings.busTransitApp, installedTransitApps: installedTransitApps,
            favorites: Set(environment.busFavorites.lines(stationId: stationId).map(\.id)), openLine: openLine,
            onExpand: expand, onFavorite: favorite, onRetry: { Task { await refresh() } },
            onOpenLine: opener.open
        )
        .refreshable { await refresh() }
        .haptic(.selection, trigger: expansions)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task(id: key) { await observe() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { installedTransitApps = BusOpener.installedApps() }
        }
        // Station ids aren't sent, as on Android
        .onAppear {
            installedTransitApps = BusOpener.installedApps()
            environment.telemetry.track("buses_sheet_opened")
        }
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

    private func expand(_ line: BusLine) {
        expansions += 1
        environment.telemetry.track("bus_row_expanded")
    }

    private func favorite(_ line: BusLine) {
        guard let starred = try? environment.busFavorites.toggle(line, stationId: stationId) else { return }
        environment.telemetry.track(starred ? "bus_line_starred" : "bus_line_unstarred")
    }
}

/// A line in another app, as the rider picked it, from the board and route details alike. The pick is kept, so the next
/// tap opens it directly; the pill's menu picks another.
@MainActor
struct BusOpener {
    let environment: AppEnvironment
    let language: AppLanguage

    /// The transit apps currently installed on this phone, in menu order, via `LSApplicationQueriesSchemes`.
    static func installedApps() -> [TransitApp] {
        TransitApp.allCases.filter { app in
            guard let url = URL(string: "\(app.urlScheme)://") else { return false }
            return UIApplication.shared.canOpenURL(url)
        }
    }

    func open(_ line: BusLine, _ stop: BusStop?, _ app: TransitApp, rememberChoice: Bool) {
        if rememberChoice { try? environment.settings.update { $0.busTransitApp = app } }
        track(app.rawValue, "line")
        open(BusLinks.line(line, from: stop, in: app, language: language))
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
    let state: State
    /// The app the rider opens lines in; nil until they pick
    var transitApp: TransitApp?
    /// The transit apps installed on this phone; defaults to all for previews
    var installedTransitApps: [TransitApp] = TransitApp.allCases
    /// The ids of the lines the rider starred at the station
    var favorites: Set<String> = []
    var openLine: String?
    /// A row opened, with its line
    let onExpand: (BusLine) -> Void
    var onFavorite: (BusLine) -> Void = { _ in }
    let onRetry: () -> Void
    /// The line, from the stop it leaves from; Bool is true when explicitly chosen from the app menu
    let onOpenLine: (BusLine, BusStop?, TransitApp, Bool) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedRow: String?
    @State private var didOpenLine = false

    private var buses: StationBuses? {
        if case .loaded(let buses) = state { buses } else { nil }
    }

    var body: some View {
        ScrollViewReader { proxy in
            content
                // An opened row near the sheet's edge scrolls its actions into view
                .task(id: expandedRow) {
                    guard let row = expandedRow else { return }
                    try? await Task.sleep(for: .milliseconds(260))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(row) }
                }
                // The line route details opened the board for, open once its departures are in
                .task(id: buses?.time) { openRequestedLine() }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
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
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private var heading: some View {
        SheetTitle(text: NativeStrings.string("buses.board.title", stationName))
            .padding(.bottom, Spacing[3])
    }

    @ViewBuilder private func board(_ buses: StationBuses) -> some View {
        let rows = BusLines.board(buses)
        if rows.isEmpty {
            message("buses.noBuses")
        } else {
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    BusBoardRow(
                        row: row, isExpanded: expandedRow == row.id, onToggle: { toggle(row) },
                        isFavorite: favorites.contains(row.line.id), onFavorite: { onFavorite(row.line) },
                        transitApp: transitApp, installedTransitApps: installedTransitApps,
                        onOpen: { onOpenLine(row.line, row.stop, $0, $1) }
                    )
                    .overlay(alignment: .top) {
                        if index > 0 { BusSeparator().padding(.leading, Spacing[3]) }
                    }
                    .id(row.id)
                }
            }
            .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 16, style: .continuous))
        }
    }

    private func openRequestedLine() {
        guard let openLine, !didOpenLine, let buses else { return }
        let rows = BusLines.board(buses).filter { $0.line.id == openLine }
        guard let row = rows.first(where: \.isCatchable) ?? rows.first else { return }
        didOpenLine = true
        expandedRow = row.id
    }

    private func toggle(_ row: BoardRow) {
        let opens = expandedRow != row.id
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expandedRow = opens ? row.id : nil }
        if opens { onExpand(row.line) }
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
            stationName: "חדרה - מערב", state: .loaded(buses), onExpand: { _ in }, onRetry: {},
            onOpenLine: { _, _, _, _ in })
    }
    .appLanguage(.hebrew)
}
#endif
