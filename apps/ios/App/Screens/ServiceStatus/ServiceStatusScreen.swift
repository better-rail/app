import BetterRailKit
import BetterRailUI
import SwiftUI

/// `service-status-screen.tsx`: every line's status as a plain list, the rider's own lines (the route being planned,
/// the favourites) first, then what's wrong elsewhere, then the rest. Tap a line for its details.
struct ServiceStatusScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var status = QueryState<ServiceStatusSnapshot>()
    @State private var network = NetworkMonitor()
    @State private var taps = 0

    var body: some View {
        ScrollView {
            LineList(
                status: status, isReachable: network.isReachable,
                userLineIds: environment.railLines.userLineIds(environment.userRoutes),
                onSelectLine: selectLine, onRetry: refetch)
        }
        // A pull refreshes once the first load is in; before that the list shows its own spinner
        .refreshable { await environment.refetchServiceStatus() }
        .modifier(ServiceStatusBackground())
        .navigationTitle(Localized.string("serviceStatus.title"))
        .navigationBarTitleDisplayMode(.inline)
        .haptic(.impactLight, trigger: taps)
        .task {
            for await state in await environment.observeServiceStatus() { status = state }
        }
        // A line's disruptions open on maps: their names are placed while the list is read (`useRailMapWarmup`)
        .task { await RailMapNames.warmUp(language: StatusText.language) }
        .accessibilityIdentifier("service-status-screen")
    }

    private func selectLine(_ lineId: String) {
        taps += 1
        environment.telemetry.track("service_status_line_pressed", ["lineId": lineId, "source": "list"])
        router.open(.serviceStatusLine(lineId: lineId))
    }

    private func refetch() {
        Task { await environment.refetchServiceStatus() }
    }
}

/// The screens' grey, so the cards on it stand out as in iOS's grouped lists
struct ServiceStatusBackground: ViewModifier {
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content.background(theme.colors.background)
    }
}

/// `line-list.tsx`: a headline card for the whole network, the rider's own lines first, then the disrupted ones,
/// worst first, and one row saying the rest run well. Under the rider's own lines the others fold away.
struct LineList: View {
    let status: QueryState<ServiceStatusSnapshot>
    var isReachable = true
    let userLineIds: [String]
    let onSelectLine: (String) -> Void
    var onRetry: () -> Void = {}

    var body: some View {
        let lines = status.data?.lines ?? []
        let mine = userLineIds.compactMap { id in lines.first { $0.lineId == id } }
        let others = lines.filter { !userLineIds.contains($0.lineId) }
        let disrupted = others.filter(\.level.isDisrupted).enumerated()
            .sorted { a, b in
                let order = b.element.level.compare(a.element.level)
                return order != 0 ? order < 0 : a.offset < b.offset
            }
            .map(\.element)
        // With none of the rider's lines and nothing disrupted, the headline already says every line is fine
        let showRestGood = others.contains { $0.level == .goodService } && (!disrupted.isEmpty || !mine.isEmpty)
        // Nothing runs right now (the small hours, the weekend): say so, instead of an empty list
        let nothingRunning =
            status.data != nil
            && !lines.contains { $0.level.isDisrupted || $0.level == .goodService || $0.level == .unknown }

        VStack(alignment: .leading, spacing: Spacing[5]) {
            if status.isInitialLoading {
                ProgressView().controlSize(.large).tint(.gray).frame(maxWidth: .infinity).padding(.vertical, Spacing[5])
            } else if status.data == nil, !isReachable {
                RouteListError(kind: .noInternet)
            } else if status.data == nil, status.isError {
                StatusError(onRetry: onRetry)
            }

            if let snapshot = status.data {
                NetworkHeadline(snapshot: snapshot, nothingRunning: nothingRunning)
            }

            if !mine.isEmpty {
                StatusSection(title: Localized.string("serviceStatus.yourLines")) {
                    ForEach(Array(mine.enumerated()), id: \.element.lineId) { index, line in
                        LineStatusRow(
                            status: line, compact: line.level == .unknown, isLast: index == mine.count - 1
                        ) { onSelectLine(line.lineId) }
                    }
                }
                .accessibilityIdentifier("service-status-user-lines")
            }

            if !disrupted.isEmpty || showRestGood {
                if mine.isEmpty {
                    StatusSection(title: Localized.string("serviceStatus.allLines")) {
                        OtherLineRows(disrupted: disrupted, showRestGood: showRestGood, onSelectLine: onSelectLine)
                    }
                } else {
                    OtherLines(disrupted: disrupted, showRestGood: showRestGood, onSelectLine: onSelectLine)
                }
            }
        }
        .padding(.horizontal, Spacing[4])
        .padding(.top, Spacing[3])
        .padding(.bottom, Spacing[5])
        .accessibilityIdentifier("service-status-list")
    }
}

/// A rounded card of rows, as iOS groups a settings list
struct StatusCard<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .background(theme.colors.secondaryBackground)
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
    }
}

/// A heading over a card
struct StatusSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(title)
                .font(.heebo(13, weight: .semibold))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[4])
                .accessibilityAddTraits(.isHeader)
            StatusCard { content }
        }
    }
}

/// The disrupted lines, worst first, and the row for those running well
private struct OtherLineRows: View {
    let disrupted: [LineStatus]
    let showRestGood: Bool
    let onSelectLine: (String) -> Void

    var body: some View {
        ForEach(Array(disrupted.enumerated()), id: \.element.lineId) { index, line in
            LineStatusRow(status: line, isLast: !showRestGood && index == disrupted.count - 1) {
                onSelectLine(line.lineId)
            }
        }
        if showRestGood { RestGoodRow() }
    }
}

/// The lines other than the rider's, folded into one row that says how many are disrupted; a tap opens the card on
/// their rows, as a disclosure group in iOS's settings
private struct OtherLines: View {
    let disrupted: [LineStatus]
    let showRestGood: Bool
    let onSelectLine: (String) -> Void

    @State private var isOpen = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        StatusCard {
            Button {
                withAnimation(.easeInOut(duration: 0.22)) { isOpen.toggle() }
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
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.colors.label)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .frame(minHeight: 50)
                .padding(.horizontal, Spacing[4])
                .padding(.vertical, Spacing[3])
                .contentShape(.rect)
            }
            .buttonStyle(SettingRowButtonStyle())
            .accessibilityValue(isOpen ? Text(verbatim: "expanded") : Text(verbatim: "collapsed"))
            .accessibilityIdentifier("service-status-other-lines-toggle")
            if isOpen {
                Divider()
                OtherLineRows(disrupted: disrupted, showRestGood: showRestGood, onSelectLine: onSelectLine)
            }
        }
        .accessibilityIdentifier("service-status-other-lines")
    }

    private var summary: String {
        switch disrupted.count {
        case 0: Localized.string("serviceStatus.restGood")
        case 1: Localized.string("serviceStatus.disruptedLine")
        default: Localized.string("serviceStatus.disruptedLines", disrupted.count)
        }
    }
}

/// The lines running well, summed up in one row instead of listed
private struct RestGoodRow: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: Spacing[3]) {
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(StatusColors.fill(.goodService))
            Text(Localized.string("serviceStatus.restGood"))
                .font(.heebo(17))
                .foregroundStyle(theme.colors.text)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 50)
        .padding(.horizontal, Spacing[4])
        .padding(.vertical, Spacing[3])
        .accessibilityIdentifier("service-status-rest-good")
    }
}

/// The whole network in a line: that all is well, how many lines are disrupted, or that nothing runs right now
private struct NetworkHeadline: View {
    let snapshot: ServiceStatusSnapshot
    let nothingRunning: Bool

    var body: some View {
        let disruptedCount = snapshot.lines.filter(\.level.isDisrupted).count
        let allGood =
            !snapshot.lines.isEmpty && snapshot.lines.allSatisfy { $0.level == .goodService || $0.level == .noService }
        if nothingRunning {
            NetworkSummary(
                level: .noService, title: StatusText.levelLabel(.noService),
                detail: Localized.string("serviceStatus.noServiceNow"), realtime: snapshot.realtime)
        } else if disruptedCount > 0 {
            NetworkSummary(
                level: snapshot.network.level,
                title: disruptedCount == 1
                    ? Localized.string("serviceStatus.disruptedLine")
                    : Localized.string("serviceStatus.disruptedLines", disruptedCount),
                realtime: snapshot.realtime)
        } else {
            NetworkSummary(
                level: allGood ? .goodService : .unknown,
                title: allGood ? Localized.string("serviceStatus.allLinesGood") : StatusText.levelLabel(.unknown),
                realtime: snapshot.realtime)
        }
    }
}

/// The headline card: a check, an exclamation mark when lines are disrupted, or a clock when only the timetable is
/// known, in the level's colour; a few words, and how live that is
private struct NetworkSummary: View {
    let level: ServiceStatusLevel
    let title: String
    var detail: String?
    let realtime: ServiceStatusSnapshot.Realtime

    @Environment(\.appTheme) private var theme

    var body: some View {
        let color = StatusColors.fill(level)
        // With no live data the title already says so; the line under it says where the numbers come from
        let source =
            realtime.available
            ? Localized.string("serviceStatus.live")
            : level == .unknown
                ? Localized.string("serviceStatus.fromTimetable") : Localized.string("serviceStatus.liveUnavailable")
        StatusCard {
            HStack(spacing: Spacing[4]) {
                Image(systemName: level == .goodService ? "checkmark" : level == .unknown ? "clock" : "exclamationmark")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: 48, height: 48)
                    .background(color.color.opacity(0.16), in: .circle)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.heebo(20, weight: .bold)).foregroundStyle(theme.colors.text)
                    if let detail { Text(detail).font(.heebo(15)).foregroundStyle(theme.colors.text) }
                    HStack(spacing: 6) {
                        if realtime.available {
                            Circle().fill(StatusColors.fill(.goodService)).frame(width: 8, height: 8)
                        }
                        Text(source).font(.heebo(13)).foregroundStyle(theme.colors.label)
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(Spacing[4])
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("service-status-summary-\(level.rawValue)")
    }
}

/// `line-status-row.tsx`: the line's colour as a slim pill, its name, and its level in words in the level's colour.
/// A line whose state isn't known gets its name only, since the summary already says live data is missing.
struct LineStatusRow: View {
    let status: LineStatus
    var compact = false
    var isLast = false
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        let lineColor = DynamicColor.hex(RailLines.bundled[status.lineId]?.color ?? status.line.color)
        Button(action: action) {
            HStack(spacing: 12) {
                Capsule()
                    .fill(lineColor)
                    .frame(width: 5, height: compact ? 22 : nil)
                    .frame(maxHeight: compact ? nil : .infinity)
                    .padding(.vertical, compact ? 0 : Spacing[3])
                VStack(spacing: 0) {
                    HStack(spacing: Spacing[3]) {
                        if compact {
                            Text(StatusText.lineName(status)).font(.heebo(17)).lineLimit(1)
                                .foregroundStyle(theme.colors.text)
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(StatusText.lineName(status)).font(.heebo(17, weight: .semibold))
                                    .foregroundStyle(theme.colors.text)
                                Text(StatusText.lineLevels(status)).font(.heebo(15, weight: .medium))
                                    .foregroundStyle(StatusColors.ink(status.level))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 50)
                    .padding(.trailing, Spacing[4])
                    .padding(.vertical, Spacing[3])
                    .overlay(alignment: .bottom) { if !isLast { Divider() } }
                }
            }
            .padding(.leading, Spacing[4])
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(.rect)
        }
        .buttonStyle(SettingRowButtonStyle())
        .accessibilityLabel(Text(verbatim: "\(StatusText.lineName(status)), \(StatusText.levelLabel(status.level))"))
        .accessibilityIdentifier("service-status-line-\(status.lineId)")
    }
}

/// `status-error.tsx`
struct StatusError: View {
    let onRetry: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "info.circle")
                .font(.system(size: 56))
                .foregroundStyle(theme.colors.error)
                .padding(.bottom, Spacing[3])
            Text(Localized.string("serviceStatus.error"))
                .font(.heebo(20, weight: .bold))
                .multilineTextAlignment(.center)
                .padding(.bottom, Spacing[1])
            Text(Localized.string("serviceStatus.errorDescription"))
                .font(.heebo(16))
                .foregroundStyle(theme.colors.label)
                .multilineTextAlignment(.center)
                .padding(.bottom, Spacing[3])
            Button(Localized.string("common.tryAgain"), action: onRetry)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing[5])
        .padding(.top, Spacing[7])
        .accessibilityIdentifier("service-status-error")
    }
}

#Preview("Service Status") {
    ScrollView {
        LineList(
            status: QueryState(data: SimulatedServiceStatus.snapshot(), dataUpdatedAt: .now),
            userLineIds: ["1", "2"], onSelectLine: { _ in })
    }
    .modifier(ServiceStatusBackground())
    .appLanguage(.hebrew)
}
