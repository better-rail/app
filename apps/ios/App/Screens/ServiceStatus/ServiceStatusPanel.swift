import BetterRailKit
import BetterRailUI
import SwiftUI

/// `service-status-screen.tsx` and `components/line-list.tsx`: how every line is running, the rider's own lines (the
/// route planned, the favourites) first. Plain vertical content: the caller scrolls it and gives it its margins.
struct ServiceStatusPanel: View {
    let density: StatusDensity
    let openLine: (String) -> Void
    let openUpdate: (String) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var observedStatus = QueryState<ServiceStatusSnapshot>(isFetching: true)
    @State private var network = NetworkMonitor()
    @State private var taps = 0

    init(density: StatusDensity, openLine: @escaping (String) -> Void, openUpdate: @escaping (String) -> Void) {
        self.density = density
        self.openLine = openLine
        self.openUpdate = openUpdate
    }

    var body: some View {
        LineListContent(
            state: state,
            updatedAt: status.dataUpdatedAt,
            userLineIds: environment.userLineIds,
            density: density,
            isOnUpdates: Binding(get: { router.isOnUpdates }, set: { router.isOnUpdates = $0 }),
            seenUpdateIds: environment.settings.settings.seenServiceUpdateIds,
            onSelectLine: select,
            onSelectUpdate: { id in
                taps += 1
                openUpdate(id)
            },
            onSeeUpdates: { try? environment.settings.markServiceUpdatesSeen($0) },
            onRetry: { Task { await environment.refetchServiceStatus() } }
        )
        // A newer catalogue of lines and stations is a new picture
        .id(environment.catalogueRevision)
        .haptic(.impactLight, trigger: taps)
        .task {
            for await state in await environment.observeServiceStatus() { observedStatus = state }
        }
    }

    private var status: QueryState<ServiceStatusSnapshot> { observedStatus.bridged(by: environment.cachedServiceStatus) }

    private var state: LineListContent.LoadState {
        if let snapshot = status.data { return .loaded(snapshot) }
        if status.error == nil { return .loading }
        return network.isReachable ? .failed : .offline
    }

    private func select(_ lineId: String) {
        taps += 1
        environment.telemetry.track("service_status_line_pressed", ["lineId": lineId, "source": "list"])
        openLine(lineId)
    }
}

/// `LineList`: a headline card for the whole network, then the rider's own lines, or without any the disrupted ones,
/// worst first. The other lines fold away under them, and opening the fold names every one of them. Beside the lines,
/// what Israel Railways announced (`ServiceUpdatesList`).
struct LineListContent: View {
    enum LoadState {
        case loading, offline, failed
        case loaded(ServiceStatusSnapshot)
    }

    let state: LoadState
    /// When the snapshot was fetched, which the headline gives in place of "Live"
    var updatedAt: Date?
    /// The rider's own lines, brought up first in this order
    var userLineIds: [String] = []
    var density = StatusDensity.full
    /// The announced changes the list of them has shown before: any other puts a badge on its tab
    var seenUpdateIds: [String] = []
    var onSelectLine: (String) -> Void = { _ in }
    var onSelectUpdate: (String) -> Void = { _ in }
    /// The list of announced changes is showing these
    var onSeeUpdates: ([String]) -> Void = { _ in }
    var onRetry: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @State private var showsOthers = false
    @State private var tab: StatusTab
    @Binding private var isOnUpdates: Bool

    init(
        state: LoadState, updatedAt: Date? = nil, userLineIds: [String] = [], density: StatusDensity = .full,
        isOnUpdates: Binding<Bool> = .constant(false), seenUpdateIds: [String] = [],
        onSelectLine: @escaping (String) -> Void = { _ in }, onSelectUpdate: @escaping (String) -> Void = { _ in },
        onSeeUpdates: @escaping ([String]) -> Void = { _ in }, onRetry: @escaping () -> Void = {}
    ) {
        self.state = state
        self.updatedAt = updatedAt
        self.userLineIds = userLineIds
        self.density = density
        self.seenUpdateIds = seenUpdateIds
        self.onSelectLine = onSelectLine
        self.onSelectUpdate = onSelectUpdate
        self.onSeeUpdates = onSeeUpdates
        self.onRetry = onRetry
        _isOnUpdates = isOnUpdates
        // Where it was before the Duo was folded, or in the card a line's led back to
        _tab = State(initialValue: isOnUpdates.wrappedValue ? .updates : .lines)
    }

    private var text: ServiceStatusText {
        ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: density == .full ? Spacing[5] : Spacing[4]) {
            switch state {
            case .loading: StatusLoadingView(density: density)
            case .offline: RouteListError(kind: .noInternet)
            case .failed: StatusErrorView(density: density, onRetry: onRetry)
            case .loaded(let snapshot): content(snapshot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-status-list")
        .preference(key: StatusSubtitleKey.self, value: subtitle)
    }

    /// The whole network in a line
    private var subtitle: StatusSubtitle? {
        guard case .loaded(let snapshot) = state else { return nil }
        return StatusSubtitle(level: snapshot.headlineLevel, text: text.networkHeadline(snapshot))
    }

    @ViewBuilder private func content(_ snapshot: ServiceStatusSnapshot) -> some View {
        // Missing from an older server
        if let updates = snapshot.updates {
            let ids = updates.map(\.id)
            StatusTabPicker(selection: $tab, hasUnread: tab == .lines && UnreadUpdates.hasUnread(ids, seen: seenUpdateIds))
                .onChange(of: tab) { isOnUpdates = tab == .updates }
                // On their list they are seen, and so is one announced while it is up
                .onChange(of: tab == .updates ? ids : nil, initial: true) { _, shown in
                    if let shown { onSeeUpdates(shown) }
                }
            switch tab {
            case .lines:
                ForEach(updates.filter(\.prominent)) { update in
                    ProminentUpdateCard(update: update, text: text, density: density) { onSelectUpdate(update.id) }
                }
                list(snapshot)
            case .updates:
                ServiceUpdatesList(updates: updates, text: text, density: density, open: onSelectUpdate)
            }
        } else {
            list(snapshot)
        }
    }

    @ViewBuilder private func list(_ snapshot: ServiceStatusSnapshot) -> some View {
        let lines = snapshot.listedLines
        let mine = userLineIds.compactMap { id in lines.first { $0.lineId == id } }
        let others = lines.filter { !userLineIds.contains($0.lineId) }
        let disrupted = others.filter(\.level.isDisrupted).sorted { $0.level.severity(over: $1.level) > 0 }
        let undisrupted = others.filter { !$0.level.isDisrupted }

        if density == .compact { NetworkHeadline(snapshot: snapshot, updatedAt: updatedAt, text: text) }

        if !mine.isEmpty {
            section(Localized.string("serviceStatus.yourLines"), of: snapshot) {
                // A line whose state isn't known has nothing to say here: the headline says why
                lineRows(mine, namesUnknown: true)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("service-status-user-lines")
            if !others.isEmpty {
                otherLines(disrupted + undisrupted).listCard(theme: theme, density: density)
            }
        } else if !disrupted.isEmpty {
            section(Localized.string("serviceStatus.allLines"), of: snapshot) {
                lineRows(disrupted, endsCard: undisrupted.isEmpty)
                if !undisrupted.isEmpty { otherLines(undisrupted) }
            }
        } else if density == .full {
            // The headline over the map card says how every line is running; here it is up in the bar, and the page is
            // for the lines themselves
            if lines.isEmpty {
                // The small hours, the weekend
                Text(Localized.string("serviceStatus.noServiceNow"))
                    .font(.heebo(16))
                    .foregroundStyle(theme.colors.label)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, Spacing[4])
            } else {
                section(Localized.string("serviceStatus.allLines"), of: snapshot) { lineRows(lines, namesUnknown: true) }
            }
        }
    }

    /// A heading over a rounded card of rows, as iOS groups a settings list, with how fresh they are across from it
    /// (over the map card the headline says so)
    private func section(
        _ title: String, of snapshot: ServiceStatusSnapshot, @ViewBuilder rows: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            TimelineView(.periodic(from: updatedAt ?? .now, by: 30)) { context in
                StatusHeadingRow(
                    detail: density == .full
                        ? NetworkHeadline.freshness(of: snapshot, updatedAt: updatedAt, now: context.date) : nil
                ) {
                    Text(title)
                        .font(.heebo(13, weight: .semibold))
                        .foregroundStyle(theme.colors.label)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .padding(.horizontal, Spacing[4])
            VStack(spacing: 0) { rows() }
                .listCard(theme: theme, density: density)
        }
    }

    /// A row for each line; `namesUnknown` leaves a line whose state isn't known with its name alone, `endsCard` when no
    /// other row follows them in their card
    private func lineRows(_ lines: [LineStatus], namesUnknown: Bool = false, endsCard: Bool = true) -> some View {
        ForEach(Array(lines.enumerated()), id: \.element.lineId) { index, line in
            LineStatusRow(
                status: line, text: text, nameOnly: namesUnknown && line.level == .unknown,
                isLast: endsCard && index == lines.count - 1
            ) { onSelectLine(line.lineId) }
        }
    }

    /// The lines not listed above, folded into one row that says how they are running; a tap opens their card on all
    /// their rows, as a disclosure group in iOS's settings
    private func otherLines(_ lines: [LineStatus]) -> some View {
        let summary = text.otherLinesSummary(lines)
        return VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.22)) { showsOthers.toggle() }
            } label: {
                HStack(spacing: Spacing[3]) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Localized.string("serviceStatus.otherLines"))
                            .font(.heebo(17, weight: .semibold))
                            .foregroundStyle(theme.colors.text)
                        Text(summary)
                            .font(.heebo(15))
                            .foregroundStyle(theme.colors.label)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.colors.label)
                        .rotationEffect(.degrees(showsOthers ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .padding(.horizontal, Spacing[4])
                .padding(.vertical, Spacing[3])
                .frame(minHeight: 50)
                .contentShape(.rect)
            }
            .buttonStyle(StatusRowButtonStyle())
            .accessibilityValue(NativeStrings.string(showsOthers ? "buses.expanded" : "buses.collapsed"))
            .accessibilityHint(Localized.string(showsOthers ? "common.close" : "serviceStatus.allLines"))
            .accessibilityIdentifier("service-status-other-lines-toggle")
            if showsOthers {
                Rectangle().fill(theme.colors.separator).frame(height: 1 / 3).padding(.leading, Spacing[4])
                lineRows(lines)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-status-other-lines")
    }
}

extension View {
    /// A card of the list: `secondaryBackground` on the grey page; a wash over the map card's material
    func listCard(theme: AppTheme, density: StatusDensity) -> some View {
        let shape = RoundedRectangle(cornerRadius: density == .full ? 18 : 14, style: .continuous)
        return frame(maxWidth: .infinity)
            .background(
                density == .full ? theme.colors.secondaryBackground.color : Color.primary.opacity(0.06), in: shape
            )
            .clipShape(shape)
    }
}

/// RN's `TouchableHighlight` on a row: the placeholder grey under the finger, square so only the card rounds it. A
/// finger that slides along the row is not a tap: a Button alone would open the row wherever on it the finger lifts.
struct StatusRowButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StatusRowButton(configuration: configuration)
    }
}

private struct StatusRowButton: View {
    let configuration: PrimitiveButtonStyleConfiguration
    @State private var isDragged = false

    var body: some View {
        Button(role: configuration.role) {
            if !isDragged { configuration.trigger() }
        } label: {
            configuration.label
        }
        .buttonStyle(Highlight(isDragged: isDragged))
        .gesture(TouchDragObserver { isDragged = $0 })
    }

    private struct Highlight: ButtonStyle {
        let isDragged: Bool
        @Environment(\.appTheme) private var theme

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(
                    configuration.isPressed && !isDragged ? theme.colors.inputPlaceholderBackground.color : .clear,
                    in: Rectangle())
        }
    }
}

/// `NetworkHeadline`: the whole network in a line (that all is well, how many lines are disrupted, or that nothing
/// runs right now) with how fresh the data is, as the first card over the network map.
private struct NetworkHeadline: View {
    let snapshot: ServiceStatusSnapshot
    let updatedAt: Date?
    let text: ServiceStatusText

    @Environment(\.appTheme) private var theme

    private static let badge: CGFloat = 40

    var body: some View {
        let level = snapshot.headlineLevel
        HStack(spacing: Spacing[3]) {
            Circle()
                .fill(level.fill.color.opacity(ServiceStatusColors.washOpacity))
                .frame(width: Self.badge, height: Self.badge)
                .overlay {
                    switch level {
                    case .goodService:
                        Image(systemName: "checkmark").font(.system(size: Self.badge * 0.42, weight: .bold))
                            .foregroundStyle(level.fill)
                    case .unknown:
                        Image(systemName: "clock").font(.system(size: Self.badge * 0.46, weight: .semibold))
                            .foregroundStyle(level.fill)
                    default:
                        ExclamationMark(color: level.fill.color, size: Self.badge * 0.46)
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text.networkHeadline(snapshot))
                    .font(.heebo(17, weight: .bold))
                    .foregroundStyle(theme.colors.text)
                // Nothing runs right now (the small hours, the weekend): say so, instead of an empty list
                if level == .noService {
                    Text(Localized.string("serviceStatus.noServiceNow"))
                        .font(.heebo(15)).foregroundStyle(theme.colors.label)
                }
                TimelineView(.periodic(from: updatedAt ?? .now, by: 30)) { context in
                    Text(Self.freshness(of: snapshot, updatedAt: updatedAt, now: context.date))
                        .font(.heebo(13)).foregroundStyle(theme.colors.label)
                }
                .accessibilityIdentifier("service-status-updated")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Spacing[3])
        .listCard(theme: theme, density: .compact)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("service-status-summary-\(level.rawValue)")
    }

    /// "Updated just now", "Updated 2 min ago", "Updated 1 hr ago"; with no live data, where the numbers come from
    static func freshness(of snapshot: ServiceStatusSnapshot, updatedAt: Date?, now: Date) -> String {
        guard snapshot.realtime?.available == true else {
            return Localized.string(
                snapshot.headlineLevel == .unknown ? "serviceStatus.fromTimetable" : "serviceStatus.liveUnavailable")
        }
        guard let updatedAt else { return Localized.string("serviceStatus.live") }
        let minutes = max(0, Int(now.timeIntervalSince(updatedAt) / 60))
        if minutes == 0 { return NativeStrings.string("serviceStatus.updatedJustNow") }
        if minutes < 60 { return NativeStrings.plural("serviceStatus.updatedMinutesAgo", minutes) }
        return NativeStrings.plural("serviceStatus.updatedHoursAgo", minutes / 60)
    }
}

/// `line-status-row.tsx`: the line's colour, its name, and how it is running in the level's ink. The line's number
/// never shows: a line is its colour and its name.
struct LineStatusRow: View {
    let status: LineStatus
    let text: ServiceStatusText
    /// The name alone, on one line (a line with nothing to say about it)
    var nameOnly = false
    var isLast = false
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        let name = text.lineName(status)
        let color = RailLines.line(status.lineId)?.fill ?? status.line?.fill ?? ThemeColor(argb: 0xFF8E_8E93)
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: Spacing[3]) {
                    Capsule().fill(color).frame(width: 5).frame(height: nameOnly ? 22 : nil)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name)
                            .font(.heebo(17, weight: nameOnly ? .regular : .semibold))
                            .foregroundStyle(theme.colors.text)
                            .lineLimit(nameOnly ? 1 : 2)
                        if !nameOnly {
                            Text(text.lineLevels(status))
                                .font(.heebo(15, weight: .medium))
                                .foregroundStyle(status.level.ink)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .padding(.horizontal, Spacing[4])
                .padding(.vertical, nameOnly ? Spacing[3] : 10)
                .frame(minHeight: 50)
                // As tall as its text: the colour bar takes any height it is offered, and two cards of such rows would
                // split the list's height evenly between them
                .fixedSize(horizontal: false, vertical: true)
                if !isLast {
                    Rectangle().fill(theme.colors.separator).frame(height: 1 / 3).padding(.leading, Spacing[4] + 5 + Spacing[3])
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(text.lineLevels(status))")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("service-status-line-row")
    }
}

#if DEBUG
#Preview("Lines, disrupted") {
    ScrollView {
        LineListContent(state: .loaded(StatusFixtures.snapshot), userLineIds: ["1", "6"])
            .padding(Spacing[4])
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.english)
}

#Preview("Lines, compact, Hebrew") {
    ScrollView {
        LineListContent(state: .loaded(StatusFixtures.snapshot), density: .compact)
            .padding(Spacing[4])
    }
    .frame(width: 290)
    .background(.regularMaterial)
    .appLanguage(.hebrew)
}

#Preview("Lines, failed") {
    LineListContent(state: .failed).padding(Spacing[4]).appLanguage(.english)
}
#endif
