import BetterRailKit
import BetterRailUI
import SwiftUI

/// `service-status-screen.tsx` and `components/line-list.tsx`: how every line is running, the rider's own lines (the
/// route planned, the favourites) first. Plain vertical content: the caller scrolls it and gives it its margins.
struct ServiceStatusPanel: View {
    let density: StatusDensity
    let openLine: (String) -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var status = QueryState<ServiceStatusSnapshot>(isFetching: true)
    @State private var network = NetworkMonitor()
    @State private var taps = 0

    init(density: StatusDensity, openLine: @escaping (String) -> Void) {
        self.density = density
        self.openLine = openLine
    }

    var body: some View {
        LineListContent(
            state: state,
            updatedAt: status.dataUpdatedAt,
            userLineIds: UserLines.lineIds(plan: environment.settings.routePlan, favorites: environment.favorites.routes),
            density: density,
            onSelectLine: select,
            onRetry: { Task { await environment.refetchServiceStatus() } }
        )
        // A newer catalogue of lines and stations is a new picture
        .id(environment.catalogueRevision)
        .haptic(.impactLight, trigger: taps)
        .task {
            for await state in await environment.observeServiceStatus() { status = state }
        }
    }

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

/// `LineList`: a headline card for the whole network, the rider's own lines, then the disrupted ones, worst first, and
/// one row saying the rest run well, without naming them. Under the rider's own lines the others fold away.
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
    var onSelectLine: (String) -> Void = { _ in }
    var onRetry: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @State private var showsOthers = false

    private var text: ServiceStatusText {
        ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: density == .full ? Spacing[5] : Spacing[4]) {
            switch state {
            case .loading: StatusLoadingView(density: density)
            case .offline: RouteListError(kind: .noInternet)
            case .failed: StatusErrorView(density: density, onRetry: onRetry)
            case .loaded(let snapshot): list(snapshot)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-status-list")
    }

    @ViewBuilder private func list(_ snapshot: ServiceStatusSnapshot) -> some View {
        let lines = snapshot.lines
        let mine = userLineIds.compactMap { id in lines.first { $0.lineId == id } }
        let others = lines.filter { !userLineIds.contains($0.lineId) }
        let disrupted = others.filter(\.level.isDisrupted).sorted { $0.level.severity(over: $1.level) > 0 }
        // With none of the rider's lines and nothing disrupted, the headline already says every line is fine
        let showsRestGood = others.contains { $0.level == .goodService } && (!disrupted.isEmpty || !mine.isEmpty)

        NetworkHeadline(snapshot: snapshot, updatedAt: updatedAt, text: text, density: density)

        if !mine.isEmpty {
            section(Localized.string("serviceStatus.yourLines")) {
                ForEach(Array(mine.enumerated()), id: \.element.lineId) { index, line in
                    LineStatusRow(
                        status: line, text: text, nameOnly: line.level == .unknown, isLast: index == mine.count - 1
                    ) { onSelectLine(line.lineId) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("service-status-user-lines")
        }

        if !disrupted.isEmpty || showsRestGood {
            if mine.isEmpty {
                section(Localized.string("serviceStatus.allLines")) {
                    otherRows(disrupted, showsRestGood: showsRestGood)
                }
            } else {
                otherLines(disrupted, showsRestGood: showsRestGood)
            }
        }
    }

    /// A heading over a rounded card of rows, as iOS groups a settings list
    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(title)
                .font(.heebo(13, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[4])
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { rows() }
                .listCard(theme: theme, density: density)
        }
    }

    /// The disrupted lines, worst first, and the row for those running well
    @ViewBuilder private func otherRows(_ disrupted: [LineStatus], showsRestGood: Bool) -> some View {
        ForEach(Array(disrupted.enumerated()), id: \.element.lineId) { index, line in
            LineStatusRow(status: line, text: text, isLast: !showsRestGood && index == disrupted.count - 1) {
                onSelectLine(line.lineId)
            }
        }
        if showsRestGood { restGoodRow }
    }

    /// The lines other than the rider's, folded into one row that says how many are disrupted; a tap opens the card
    /// on their rows, as a disclosure group in iOS's settings
    private func otherLines(_ disrupted: [LineStatus], showsRestGood: Bool) -> some View {
        let summary =
            switch disrupted.count {
            case 0: Localized.string("serviceStatus.restGood")
            case 1: Localized.string("serviceStatus.disruptedLine")
            default: Localized.string("serviceStatus.disruptedLines", disrupted.count)
            }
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
            .accessibilityValue(summary)
            .accessibilityHint(Localized.string(showsOthers ? "common.close" : "serviceStatus.allLines"))
            .accessibilityIdentifier("service-status-other-lines-toggle")
            if showsOthers {
                Rectangle().fill(theme.colors.separator).frame(height: 1 / 3).padding(.leading, Spacing[4])
                otherRows(disrupted, showsRestGood: showsRestGood)
            }
        }
        .listCard(theme: theme, density: density)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-status-other-lines")
    }

    /// The lines running well, summed up in one row instead of listed
    private var restGoodRow: some View {
        HStack(spacing: Spacing[3]) {
            Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(ServiceStatusLevel.goodService.fill)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(Localized.string("serviceStatus.restGood"))
                .font(.heebo(16))
                .foregroundStyle(theme.colors.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Spacing[4])
        .padding(.vertical, Spacing[3])
        .frame(minHeight: 50)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("service-status-rest-good")
    }
}

extension View {
    /// A card of the list: `secondaryBackground` on the grey page; a wash over the map card's material
    fileprivate func listCard(theme: AppTheme, density: StatusDensity) -> some View {
        let shape = RoundedRectangle(cornerRadius: density == .full ? 18 : 14, style: .continuous)
        return frame(maxWidth: .infinity)
            .background(
                density == .full ? theme.colors.secondaryBackground.color : Color.primary.opacity(0.06), in: shape
            )
            .clipShape(shape)
    }
}

/// RN's `TouchableHighlight` on a row: the placeholder grey under the finger, square so only the card rounds it
struct StatusRowButtonStyle: ButtonStyle {
    @Environment(\.appTheme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed ? theme.colors.inputPlaceholderBackground.color : .clear, in: Rectangle())
    }
}

/// `NetworkHeadline`: the whole network in a line (that all is well, how many lines are disrupted, or that nothing
/// runs right now) with how fresh the data is.
private struct NetworkHeadline: View {
    let snapshot: ServiceStatusSnapshot
    let updatedAt: Date?
    let text: ServiceStatusText
    let density: StatusDensity

    @Environment(\.appTheme) private var theme

    var body: some View {
        let level = snapshot.headlineLevel
        // Nothing runs right now (the small hours, the weekend): say so, instead of an empty list
        let detail = level == .noService ? Localized.string("serviceStatus.noServiceNow") : nil
        let isLive = snapshot.realtime?.available == true
        // With no live data the title already says so; the line under it says where the numbers come from
        let source =
            isLive
            ? Localized.string("serviceStatus.live")
            : Localized.string(level == .unknown ? "serviceStatus.fromTimetable" : "serviceStatus.liveUnavailable")
        let badge: CGFloat = density == .full ? 48 : 40
        HStack(spacing: Spacing[3]) {
            Circle()
                .fill(level.fill.color.opacity(ServiceStatusColors.washOpacity))
                .frame(width: badge, height: badge)
                .overlay {
                    switch level {
                    case .goodService:
                        Image(systemName: "checkmark").font(.system(size: badge * 0.42, weight: .bold))
                            .foregroundStyle(level.fill)
                    case .unknown:
                        Image(systemName: "clock").font(.system(size: badge * 0.46, weight: .semibold))
                            .foregroundStyle(level.fill)
                    default:
                        ExclamationMark(color: level.fill.color, size: badge * 0.46)
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text.networkHeadline(snapshot))
                    .font(.heebo(density == .full ? 20 : 17, weight: .bold))
                    .foregroundStyle(theme.colors.text)
                if let detail {
                    Text(detail).font(.heebo(15)).foregroundStyle(theme.colors.label)
                }
                if isLive, let updatedAt {
                    TimelineView(.periodic(from: updatedAt, by: 30)) { context in
                        Text(Self.updated(updatedAt, now: context.date))
                            .font(.heebo(13)).foregroundStyle(theme.colors.label)
                    }
                    .accessibilityIdentifier("service-status-updated")
                } else {
                    Text(source).font(.heebo(13)).foregroundStyle(theme.colors.label)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(density == .full ? Spacing[4] : Spacing[3])
        .listCard(theme: theme, density: density)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("service-status-summary-\(level.rawValue)")
    }

    /// "Updated just now", "Updated 2 min ago", "Updated 1 hr ago"
    static func updated(_ date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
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
                if !isLast {
                    Rectangle().fill(theme.colors.separator).frame(height: 1 / 3).padding(.leading, Spacing[4] + 5 + Spacing[3])
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(text.levelLabel(status.level))")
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
