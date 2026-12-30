import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving a train station's stops in the hour after a train's arrival there, from the server's
/// `/stations/:id/buses` (the Ministry of Transport's live data): every line by the stop it leaves from, with a line search.
/// Lines the rider stars here are the ones route details shows. RN has no such screen; the Android app's is
/// `ui/buses/BusesSheet.kt`.
struct BusesSheet: View {
    let stationId: Int
    /// The train's arrival at the station
    let time: Date
    /// The line to open in the list, as route details' card for it was tapped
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
            favorites: buses.data.map {
                BusLines.starredRows(environment.busFavorites.lines(stationId: stationId), $0)
            } ?? [], openLine: openLine,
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

    private func favorite(_ row: BoardRow, in buses: StationBuses) {
        guard let starred = try? environment.busFavorites.toggle(row, in: buses) else { return }
        environment.telemetry.track(starred ? "bus_line_starred" : "bus_line_unstarred")
    }
}

/// A line in another app, as the rider picked it, from the sheet and route details alike. The pick is kept, so the next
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
    /// The ids of the rows the rider starred: a line at one of its stops
    var favorites: Set<String> = []
    var openLine: String?
    /// A row opened, with its line
    let onExpand: (BusLine) -> Void
    /// The row, and the buses it was listed from: a refresh may have moved on since
    var onFavorite: (BoardRow, StationBuses) -> Void = { _, _ in }
    let onRetry: () -> Void
    /// The line, from the stop it leaves from; Bool is true when explicitly chosen from the app menu
    let onOpenLine: (BusLine, BusStop?, TransitApp, Bool) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedRow: String?
    @State private var didOpenLine = false
    @State private var query = ""
    private static let top = "top"
    /// The farther stops, once the rider asks for them
    @State private var showsMore = false
    /// Each stop's header, by the stop's code: a long name wraps
    @State private var headerHeights: [String: CGFloat] = [:]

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
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(RevealTarget(row: row)) }
                }
                // A new search starts at its first result
                .onChange(of: query) { proxy.scrollTo(Self.top, anchor: .top) }
                // The line route details opened the sheet for, open once its departures are in
                .task(id: buses?.time) { openRequestedLine() }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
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
                    stops(buses)
                }
            }
            .padding(.horizontal, Spacing[4])
            .padding(.bottom, Spacing[5])
            .id(Self.top)
        }
        .background(theme.colors.background.color.ignoresSafeArea())
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title)
                    .font(.heebo(18, weight: .bold))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(1)
                    // A long station name shrinks to stay on the line
                    .minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
            }
            // Within the thumb's reach, where it rises with the keyboard
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
        }
        // The sheet's own color, so the lines don't show above the stop pinned under the bar
        .toolbarBackground(theme.colors.background.color, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .searchable(text: $query, prompt: NativeStrings.string("buses.search"))
        .autocorrectionDisabled()
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private var title: String { NativeStrings.string("buses.board.title", stationName) }

    /// Each stop with its lines, narrowed by the search. The stop stays pinned while its lines scroll.
    @ViewBuilder private func stops(_ buses: StationBuses) -> some View {
        let list = BusLines.stopList(buses, query: query)
        if list.near.isEmpty {
            message(buses.departures.isEmpty ? "buses.noBuses" : "buses.noResults")
        } else {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                ForEach(showsMore ? list.all : list.near) { section in
                    Section {
                        lines(section.rows, of: buses, under: headerHeights[section.id] ?? 0)
                            .padding(.bottom, Spacing[2])
                    } header: {
                        BusStopHeader(stop: section.stop)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeights[section.id] = $0 }
                    }
                }
                if !showsMore, !list.more.isEmpty { moreStops(list.more.count) }
            }
        }
    }

    private func moreStops(_ count: Int) -> some View {
        Button { showsMore = true } label: {
            Text(NativeStrings.string("buses.moreStops", String(count)))
                .font(theme.labelFont(size: 16, weight: .medium))
                .foregroundStyle(theme.colors.accentText)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.rect)
        }
        .buttonStyle(.unstyled)
    }

    private func lines(_ rows: [BoardRow], of buses: StationBuses, under headerHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                BusBoardRow(
                    row: row, isExpanded: expandedRow == row.id, onToggle: { toggle(row) },
                    isFavorite: favorites.contains(row.id), onFavorite: { onFavorite(row, buses) },
                    transitApp: transitApp, installedTransitApps: installedTransitApps,
                    onOpen: { onOpenLine(row.line, row.stop, $0, $1) }
                )
                .overlay(alignment: .top) {
                    if index > 0 { BusSeparator().padding(.leading, Spacing[3]) }
                }
                .background {
                    Color.clear.id(RevealTarget(row: row.id)).padding(.top, -headerHeight)
                }
            }
        }
        .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 16, style: .continuous))
    }

    private func openRequestedLine() {
        guard let openLine, !didOpenLine, let buses else { return }
        let list = BusLines.stopList(buses)
        guard let row = list.all.flatMap(\.rows).first(where: { $0.line.id == openLine }) else { return }
        didOpenLine = true
        if list.more.contains(where: { $0.stop.code == row.line.stopCode }) { showsMore = true }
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

/// What an opened row scrolls into view: the row and the room above it that the pinned stop covers
private struct RevealTarget: Hashable {
    let row: String
}

/// A stop's name over its lines, with the number on its sign at the end of the line
private struct BusStopHeader: View {
    let stop: BusStop

    @Environment(\.appTheme) private var theme

    var body: some View {
        let code = NativeStrings.string("buses.stopCode", stop.code)
        HStack(alignment: .firstTextBaseline, spacing: Spacing[3]) {
            // A long name wraps: its end is often what tells two stops apart
            Text(verbatim: stop.name.isEmpty ? code : stop.name)
                .font(theme.labelFont(size: 16.5, weight: .semibold))
                .foregroundStyle(theme.colors.text)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            // The number on the stop's sign, spelled out for VoiceOver
            if !stop.name.isEmpty {
                Text(verbatim: stop.code)
                    .font(theme.labelFont(size: 14))
                    .foregroundStyle(theme.colors.label)
                    .accessibilityLabel(code)
            }
        }
        .padding(.horizontal, Spacing[3])
        .padding(.vertical, Spacing[2])
        // The sheet's own color, so the lines pass under it
        .background(theme.colors.background)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

#if DEBUG
#Preview("Buses") {
    let start = Date.now.addingTimeInterval(600)
    func departure(
        _ id: String, _ line: String, _ destination: String, _ minutes: Double, live: Bool = false, stop: String = "42220"
    ) -> BusDeparture {
        BusDeparture(
            lineId: id, line: line, operator: "אגד", destination: destination, stopCode: stop,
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
            departure("b", "20", "מתחם אנרג'י", 24), departure("c", "142", "ת. מרכזית חדרה", 12, stop: "42221"),
        ])
    return NavigationStack {
        BusesSheetContent(
            stationName: "חדרה - מערב", state: .loaded(buses), onExpand: { _ in }, onRetry: {},
            onOpenLine: { _, _, _, _ in })
    }
    .appLanguage(.hebrew)
}
#endif
