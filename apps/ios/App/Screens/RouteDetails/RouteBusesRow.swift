import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving the destination station: a section of its own under the station, set apart by a gap as the
/// change block is (`RouteExchangeDetails`), in neutral colours. It counts the lines leaving in the 30 minutes after
/// the arrival, names the rider's recent ones, and opens the departure board. When no bus leaves then, or the times
/// aren't out yet, it says so instead, and opens nothing. RN has no such section.
struct RouteBusesRow: View {
    let summary: BusSummary
    let onOpen: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.isSplitDetail) private var isSplitDetail
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch summary {
        case .hidden:
            EmptyView()
        case .later, .none:
            section(isButton: false) { caption }
                .accessibilityElement(children: .combine)
                .transition(.opacity)
        case .departures(let lines, let first, let recents):
            Button(action: onOpen) {
                section(isButton: true) { departures(lines: lines, first: first, recents: recents) }
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(NativeStrings.string("buses.title"))
            .accessibilityValue(spoken(lines: lines, first: first, recents: recents))
            .accessibilityHint(NativeStrings.string("buses.row.hint"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("route-buses")
            .transition(.opacity)
        }
    }

    /// The bus in a neutral circle, the title over `content`, and the chevron that says it opens. A band across the
    /// phone's screen, as the stations are; a rounded card beside the route list.
    private func section(isButton: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: Spacing[3]) {
            Image(systemName: "bus.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.colors.text.color.opacity(isButton ? 0.8 : 0.5))
                .frame(width: 40, height: 40)
                .background(colorScheme == .dark ? theme.colors.inputPlaceholderBackground : theme.colors.background, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(NativeStrings.string("buses.title"))
                    .font(theme.subheadingFont(size: 17))
                    .foregroundStyle(theme.colors.text.color.opacity(isButton ? 1 : 0.7))
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isButton {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.colors.label.color.opacity(0.7))
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, Spacing[3])
        .padding(.horizontal, isSplitDetail ? Spacing[4] : Spacing[5])
        .frame(maxWidth: .infinity)
        .background(theme.colors.secondaryBackground.color, in: .rect(cornerRadius: isSplitDetail ? 20 : 0, style: .continuous))
        .contentShape(.rect)
        .maxFontScale(1.2)
        .padding(.top, Spacing[3])
        .padding(.horizontal, isSplitDetail ? Spacing[4] : 0)
    }

    private var caption: some View {
        Text(NativeStrings.string(summary == .later ? "buses.row.later" : "buses.row.none"))
            .font(theme.labelFont(size: 14))
            .foregroundStyle(theme.colors.label)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "8 bus lines" and the rider's recent lines leaving soon, as many as fit on the line, or else when the first bus
    /// leaves ("8 bus lines · from 20:40")
    private func departures(lines: Int, first: Date, recents: [BusChip]) -> some View {
        let count = NativeStrings.plural("buses.row.lines", lines)
        return ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: recents.count, to: 0, by: -1)), id: \.self) { shown in
                HStack(spacing: Spacing[2]) {
                    headlineText(count).fixedSize()
                    dot
                    ForEach(recents.prefix(shown)) { BusChipView(chip: $0) }
                }
                .lineLimit(1)
            }
            headlineText(headline(lines: lines, first: first)).lineLimit(1).fixedSize()
            // Large type
            headlineText(headline(lines: lines, first: first)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var dot: some View {
        Text(verbatim: "·")
            .font(theme.labelFont(size: 15))
            .foregroundStyle(theme.colors.label)
    }

    private func headlineText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(theme.labelFont(size: 15))
            .foregroundStyle(theme.colors.label)
            .multilineTextAlignment(.leading)
    }

    private func headline(lines: Int, first: Date) -> String {
        let from = NativeStrings.string("buses.row.from", NativeStrings.ltr(ClockFormat.time(first, use12Hour: uses12HourClock)))
        return "\(NativeStrings.plural("buses.row.lines", lines)) · \(from)"
    }

    /// "8 bus lines · from 20:40. Line 20, 20:42"
    private func spoken(lines: Int, first: Date, recents: [BusChip]) -> String {
        let chips = recents.map {
            "\(NativeStrings.string("buses.line", $0.line)), \(ClockFormat.time($0.time, use12Hour: uses12HourClock))"
        }
        return ([headline(lines: lines, first: first)] + chips).joined(separator: ". ")
    }
}

#if DEBUG
#Preview("Buses row") {
    let now = Date.now
    VStack(spacing: 24) {
        RouteBusesRow(
            summary: .departures(
                lines: 8, first: now,
                recents: [
                    BusChip(id: "1", line: "60א", color: "#00529B", time: now),
                    BusChip(id: "2", line: "20", time: now.addingTimeInterval(360), live: true),
                ]), onOpen: {})
        RouteBusesRow(summary: .departures(lines: 1, first: now, recents: []), onOpen: {})
        RouteBusesRow(summary: .later, onOpen: {})
        RouteBusesRow(summary: .none, onOpen: {})
    }
    .appLanguage(.hebrew)
}
#endif
