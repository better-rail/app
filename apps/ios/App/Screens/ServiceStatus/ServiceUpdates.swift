import BetterRailKit
import BetterRailUI
import SwiftUI

// Every change Israel Railways announced, in force or still to come: the Updates half of the service status, on the
// screen and on the card over the map alike.

/// The two halves of the service status: how the lines are running, and what was announced
enum StatusTab: Hashable { case lines, updates }

struct StatusTabPicker: View {
    @Binding var selection: StatusTab
    /// A change was announced that the list of them hasn't shown yet
    var hasUnread = false

    var body: some View {
        Picker(Localized.string("serviceStatus.title"), selection: $selection) {
            Text(Localized.string("serviceStatus.updates.tabLines")).tag(StatusTab.lines)
            Text(Localized.string("serviceStatus.updates.tab")).tag(StatusTab.updates)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("service-status-tabs")
        .overlay { if hasUnread { unreadBadge } }
    }

    /// A segment takes words or a picture, not both: the dot is drawn over the Updates half, after its words, which
    /// are laid out again unseen to find where they end
    private var unreadBadge: some View {
        HStack(spacing: 0) {
            Color.clear
            Text(Localized.string("serviceStatus.updates.tab"))
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .hidden()
                .overlay(alignment: .trailing) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 7, height: 7)
                        .alignmentGuide(.trailing) { $0[.leading] - 5 }
                        .accessibilityElement()
                        .accessibilityLabel(Localized.string("serviceStatus.updates.unread"))
                        .accessibilityIdentifier("service-updates-unread")
                }
                .frame(maxWidth: .infinity)
        }
        .allowsHitTesting(false)
    }
}

/// The announced changes: those in force, then those to come by date, a card each group. A tap on a change opens its page.
struct ServiceUpdatesList: View {
    let updates: [ServiceUpdate]
    let text: ServiceStatusText
    var density = StatusDensity.full
    let open: (String) -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        if updates.isEmpty {
            NoServiceUpdates()
        } else {
            section(Localized.string("serviceStatus.updates.now"), updates.filter { $0.status == .current })
            section(Localized.string("serviceStatus.updates.planned"), updates.filter { $0.status == .upcoming })
            AnnouncedFootnote()
        }
    }

    @ViewBuilder private func section(_ title: String, _ updates: [ServiceUpdate]) -> some View {
        if !updates.isEmpty {
            VStack(alignment: .leading, spacing: Spacing[2]) {
                Text(title)
                    .font(.heebo(13, weight: .semibold))
                    .foregroundStyle(theme.colors.label)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, Spacing[4])
                ServiceUpdateRows(updates: updates, text: text, density: density, brief: true, open: open)
            }
        }
    }
}

private struct NoServiceUpdates: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(Localized.string("serviceStatus.updates.empty"))
            .font(.heebo(16))
            .foregroundStyle(theme.colors.label)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.top, Spacing[4])
            .accessibilityIdentifier("service-updates-empty")
    }
}

/// Whose word it is
private struct AnnouncedFootnote: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(Localized.string("serviceStatus.announced"))
            .font(.heebo(13))
            .foregroundStyle(theme.colors.label)
            .padding(.horizontal, Spacing[4])
    }
}

/// Changes in a card, a row each: here on the list of all of them, in brief, and on a station's card
struct ServiceUpdateRows: View {
    let updates: [ServiceUpdate]
    let text: ServiceStatusText
    var density = StatusDensity.full
    var brief = false
    let open: (String) -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(updates) { update in
                ServiceUpdateRow(
                    update: update, text: text, density: density, brief: brief, isLast: update.id == updates.last?.id
                ) {
                    open(update.id)
                }
            }
        }
        .listCard(theme: theme, density: density)
    }
}

/// A change: what, when, on which lines, why, and in short what it means. In the compact card, or in `brief`, only what
/// and when.
private struct ServiceUpdateRow: View {
    let update: ServiceUpdate
    let text: ServiceStatusText
    let density: StatusDensity
    let brief: Bool
    let isLast: Bool
    let open: () -> Void

    @Environment(\.appTheme) private var theme

    private var margin: CGFloat { density == .full ? Spacing[4] : Spacing[3] }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: Spacing[3]) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(update.title.localized(in: text.language))
                            .font(.heebo(density == .full ? 17 : 15, weight: .semibold))
                            .foregroundStyle(theme.colors.text)
                        UpdateDates(update: update, text: text, size: density == .full ? 15 : 14)
                        if density == .full, !brief {
                            if let reason = text.updateReason(update) {
                                Text(reason).font(.heebo(15)).foregroundStyle(theme.colors.label)
                            }
                            Text(update.summary.localized(in: text.language))
                                .font(.heebo(15))
                                .foregroundStyle(theme.colors.text)
                                .lineLimit(3)
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.colors.label)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, margin)
                .padding(.vertical, density == .full ? Spacing[3] : Spacing[2])
                .contentShape(.rect)
            }
            .buttonStyle(StatusRowButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("service-update")
            if !isLast {
                Rectangle().fill(theme.colors.separator).frame(height: 1 / 3).padding(.leading, margin)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

/// When a change is, and the colours of its lines
private struct UpdateDates: View {
    let update: ServiceUpdate
    let text: ServiceStatusText
    var size: CGFloat = 15

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: Spacing[2]) {
            if let dates = text.updateDates(update) {
                Text(dates).font(.heebo(size, weight: .medium)).foregroundStyle(theme.colors.label)
            }
            HStack(spacing: 4) {
                ForEach(text.updateLines(update), id: \.id) { LineColorDot(color: $0.fill.color, size: 8) }
            }
        }
    }
}

/// A change's page: what, when and why, what it means, its lines, which open, the specifics, and Israel Railways' own
/// page. The map over or beside it shows where it is. Plain vertical content: the caller scrolls it and gives
/// it its margins.
struct ServiceUpdatePanel: View {
    let updateId: String
    let openLine: (String) -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var observedStatus = QueryState<ServiceStatusSnapshot>(isFetching: true)
    /// As it last was: a change that is over or taken down stays to be read while its page is open
    @State private var last: ServiceUpdate?
    @State private var taps = 0

    private var status: QueryState<ServiceStatusSnapshot> { observedStatus.bridged(by: environment.cachedServiceStatus) }
    private var live: ServiceUpdate? { status.data?.updates?.first { $0.id == updateId } }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing[5]) {
            if let update = live ?? last {
                ServiceUpdateContent(update: update) { lineId in
                    taps += 1
                    environment.telemetry.track("service_status_line_pressed", ["lineId": lineId, "source": "update"])
                    openLine(lineId)
                }
            } else if status.data != nil {
                NoServiceUpdates()
            } else if status.error != nil {
                StatusErrorView(density: .full) { Task { await environment.refetchServiceStatus() } }
            } else {
                StatusLoadingView(density: .full)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        // A newer catalogue of lines and stations is a new picture
        .id(environment.catalogueRevision)
        .haptic(.impactLight, trigger: taps)
        .onChange(of: live, initial: true) { if let live { last = live } }
        .task {
            for await state in await environment.observeServiceStatus() { observedStatus = state }
        }
    }
}

struct ServiceUpdateContent: View {
    let update: ServiceUpdate
    var openLine: (String) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    private var text: ServiceStatusText {
        ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
    }

    var body: some View {
        let text = text
        let whenAndWhy = [text.updateDates(update), text.updateReason(update)].compactMap(\.self)
        let lines = text.updateLines(update)
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(update.title.localized(in: language))
                .font(.heebo(22, weight: .bold))
                .foregroundStyle(theme.colors.text)
                .accessibilityAddTraits(.isHeader)
            if !whenAndWhy.isEmpty {
                Text(whenAndWhy.joined(separator: " · ")).font(.heebo(16)).foregroundStyle(theme.colors.label)
            }
            Text(update.summary.localized(in: language))
                .font(.heebo(17))
                .foregroundStyle(theme.colors.text)
                .padding(.top, Spacing[1])
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, Spacing[1])
        if !lines.isEmpty { linesCard(lines) }
        if !update.details.isEmpty { details }
        if let link = update.link.flatMap(URL.init(string:)) { announcedLink(link) } else { AnnouncedFootnote() }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Spacing[3]) {
            ForEach(Array(update.details.enumerated()), id: \.offset) { _, point in
                HStack(alignment: .firstTextBaseline, spacing: Spacing[2]) {
                    Text(verbatim: "•").accessibilityHidden(true)
                    Text(point.localized(in: language)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.heebo(16))
        .foregroundStyle(theme.colors.text)
        .multilineTextAlignment(.leading)
        .padding(Spacing[4])
        .listCard(theme: theme, density: .full)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("service-update-details")
    }

    /// The lines whose trains change, by colour and name
    private func linesCard(_ lines: [RailLine]) -> some View {
        VStack(spacing: 0) {
            ForEach(lines, id: \.id) { line in
                Button {
                    openLine(line.id)
                } label: {
                    HStack(spacing: Spacing[3]) {
                        LineColorDot(color: line.fill.color, size: 10)
                        Text(line.name(in: language))
                            .font(.heebo(16))
                            .foregroundStyle(theme.colors.text)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.colors.label)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Spacing[4])
                    .padding(.vertical, Spacing[2])
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(StatusRowButtonStyle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("service-update-line")
                if line.id != lines.last?.id {
                    Rectangle().fill(theme.colors.separator).frame(height: 1 / 3).padding(.leading, Spacing[4] + 10 + Spacing[3])
                }
            }
        }
        .listCard(theme: theme, density: .full)
    }

    /// Whose word it is, which opens Israel Railways' own page about it
    private func announcedLink(_ link: URL) -> some View {
        Button {
            InAppBrowser.open(link)
        } label: {
            HStack(spacing: 6) {
                Text(Localized.string("serviceStatus.announced"))
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 11, weight: .semibold))
                    .flipsForRightToLeftLayoutDirection(true)
                    .accessibilityHidden(true)
            }
            .font(.heebo(15))
            .foregroundStyle(Color.blue)
            .contentShape(.rect)
        }
        .contentShape(.interaction, .rect.inset(by: -Spacing[2]))
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
        .padding(.horizontal, Spacing[4])
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("service-update-link")
    }
}

/// A change in force that no line can show ("delays across the network"), above the lines. A tap opens its page.
struct ProminentUpdateCard: View {
    let update: ServiceUpdate
    let text: ServiceStatusText
    var density = StatusDensity.full
    let open: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = StatusPalette(theme: theme, density: density)
        let level = ServiceStatusLevel.minorDelays
        Button(action: open) {
            VStack(alignment: .leading, spacing: Spacing[1]) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .accessibilityHidden(true)
                    Text(update.title.localized(in: text.language)).font(.heebo(15, weight: .bold))
                }
                .foregroundStyle(level.ink)
                if let reason = text.updateReason(update) {
                    // The grey of quiet text is too faint on the notice's colour
                    Text(reason).font(.heebo(14)).foregroundStyle(palette.text.opacity(0.65))
                }
                Text(update.summary.localized(in: text.language))
                    .font(.heebo(density == .full ? 15 : 14))
                    .foregroundStyle(palette.text)
            }
            .multilineTextAlignment(.leading)
            .statusCard(
                palette, padding: density == .full ? Spacing[4] : Spacing[3],
                tint: level.fill.color.opacity(colorScheme == .dark ? 0.2 : 0.09))
            .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
        .accessibilityIdentifier("service-update-prominent")
    }
}

#if DEBUG
#Preview("Updates") {
    ScrollView {
        VStack(alignment: .leading, spacing: Spacing[5]) {
            ServiceUpdatesList(
                updates: StatusFixtures.snapshot.updates ?? [],
                text: ServiceStatusText(language: .english, stations: (try? Stations.current.get()) ?? Stations([]))
            ) { _ in }
        }
        .padding(Spacing[4])
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.english)
}

#Preview("Update") {
    if let works = StatusFixtures.snapshot.updates?.last {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing[5]) { ServiceUpdateContent(update: works) }
                .padding(Spacing[4])
        }
        .background(AppTheme.default.colors.background)
        .appLanguage(.hebrew)
    }
}
#endif
