import BetterRailKit
import BetterRailUI
import SwiftUI

// Every change Israel Railways announced, in force or still to come: the Updates half of the service status, on the
// screen and on the card over the map alike.

/// The two halves of the service status: how the lines are running, and what was announced
enum StatusTab: Hashable { case lines, updates }

struct StatusTabPicker: View {
    @Binding var selection: StatusTab

    var body: some View {
        Picker(Localized.string("serviceStatus.title"), selection: $selection) {
            Text(Localized.string("serviceStatus.updates.tabLines")).tag(StatusTab.lines)
            Text(Localized.string("serviceStatus.updates.tab")).tag(StatusTab.updates)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("service-status-tabs")
    }
}

/// The announced changes: those in force, then those to come by date, a card each group. A tap on a change opens its
/// specifics in place, and shows it on the map; one is open at a time.
struct ServiceUpdatesList: View {
    let updates: [ServiceUpdate]
    let text: ServiceStatusText
    var density = StatusDensity.full
    /// The change whose specifics show
    @Binding var openId: String?

    @Environment(\.appTheme) private var theme

    var body: some View {
        if updates.isEmpty {
            Text(Localized.string("serviceStatus.updates.empty"))
                .font(.heebo(16))
                .foregroundStyle(theme.colors.label)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.top, Spacing[4])
                .accessibilityIdentifier("service-updates-empty")
        } else {
            section(Localized.string("serviceStatus.updates.now"), updates.filter { $0.status == .current })
            section(Localized.string("serviceStatus.updates.planned"), updates.filter { $0.status == .upcoming })
            Text(Localized.string("serviceStatus.announced"))
                .font(.heebo(13))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[4])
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
                VStack(spacing: 0) {
                    ForEach(updates) { update in
                        ServiceUpdateRow(
                            update: update, text: text, isOpen: openId == update.id, isLast: update.id == updates.last?.id
                        ) {
                            withAnimation(.easeInOut(duration: 0.22)) { openId = openId == update.id ? nil : update.id }
                        }
                    }
                }
                .listCard(theme: theme, density: density)
            }
        }
    }
}

/// A change: what, when, on which lines, why, and in short what it means; opened, also the specifics, the lines by name and
/// Israel Railways' page
private struct ServiceUpdateRow: View {
    let update: ServiceUpdate
    let text: ServiceStatusText
    let isOpen: Bool
    let isLast: Bool
    let toggle: () -> Void

    @Environment(\.appTheme) private var theme

    private var lines: [RailLine] { text.updateLines(update) }
    private var linkURL: URL? { update.link.flatMap(URL.init(string:)) }
    private var opens: Bool { !update.details.isEmpty || !lines.isEmpty || linkURL != nil }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggle) { heading.contentShape(.rect) }
                .buttonStyle(StatusRowButtonStyle())
                .disabled(!opens)
                .accessibilityElement(children: .combine)
                .accessibilityHint(opens && !isOpen ? Localized.string("serviceStatus.moreInfo") : "")
                .accessibilityIdentifier("service-update")
            if isOpen, opens { specifics }
            if !isLast {
                Rectangle().fill(theme.colors.separator).frame(height: 1 / 3).padding(.leading, Spacing[4])
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var heading: some View {
        HStack(alignment: .top, spacing: Spacing[3]) {
            VStack(alignment: .leading, spacing: 2) {
                Text(update.title.localized(in: text.language))
                    .font(.heebo(17, weight: .semibold))
                    .foregroundStyle(theme.colors.text)
                HStack(spacing: Spacing[2]) {
                    if let dates = text.updateDates(update) {
                        Text(dates)
                            .font(.heebo(15, weight: .medium))
                            .foregroundStyle(theme.colors.label)
                    }
                    HStack(spacing: 4) {
                        ForEach(lines, id: \.id) { LineColorDot(color: $0.fill.color, size: 8) }
                    }
                }
                if let reason = text.updateReason(update) {
                    Text(reason).font(.heebo(15)).foregroundStyle(theme.colors.label)
                }
                Text(update.summary.localized(in: text.language))
                    .font(.heebo(15))
                    .foregroundStyle(theme.colors.text)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.colors.label)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .padding(.top, 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Spacing[4])
        .padding(.vertical, Spacing[3])
    }

    private var specifics: some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            ForEach(Array(update.details.enumerated()), id: \.offset) { _, point in
                HStack(alignment: .firstTextBaseline, spacing: Spacing[2]) {
                    Text(verbatim: "•").accessibilityHidden(true)
                    Text(point.localized(in: text.language)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.heebo(15))
                .foregroundStyle(theme.colors.text)
            }
            if !lines.isEmpty {
                WrappingRow(spacing: Spacing[2]) {
                    ForEach(lines, id: \.id) { line in
                        HStack(spacing: 6) {
                            LineColorDot(color: line.fill.color, size: 8)
                            Text(line.name(in: text.language))
                        }
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.label)
                        .padding(.trailing, Spacing[1])
                    }
                }
                .padding(.top, Spacing[1])
            }
            if let linkURL {
                Button {
                    InAppBrowser.open(linkURL)
                } label: {
                    HStack(spacing: 6) {
                        Text(Localized.string("serviceStatus.moreInfo"))
                        Image(systemName: "arrow.up.forward")
                            .font(.system(size: 12, weight: .semibold))
                            .flipsForRightToLeftLayoutDirection(true)
                            .accessibilityHidden(true)
                    }
                    .font(.heebo(15, weight: .medium))
                    .foregroundStyle(Color.blue)
                    .padding(.vertical, Spacing[1])
                    .contentShape(.rect)
                }
                .contentShape(.interaction, .rect.inset(by: -Spacing[2]))
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                .accessibilityAddTraits(.isLink)
                .accessibilityIdentifier("service-update-link")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing[4])
        .padding(.bottom, Spacing[3])
    }
}

/// A change in force that no line can show ("delays across the network"), above the lines. A tap opens it among the
/// updates.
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
    @Previewable @State var openId: String? = "works"
    ScrollView {
        VStack(alignment: .leading, spacing: Spacing[5]) {
            ServiceUpdatesList(
                updates: StatusFixtures.snapshot.updates ?? [],
                text: ServiceStatusText(language: .english, stations: (try? Stations.current.get()) ?? Stations([])),
                openId: $openId)
        }
        .padding(Spacing[4])
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.english)
}
#endif
