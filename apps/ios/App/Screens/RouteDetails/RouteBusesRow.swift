import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving the destination station: a section of its own under the station, set apart by a gap as the
/// change block is (`RouteExchangeDetails`). Its title opens the departure board; under it, a tile per line in the
/// line's colour says how many minutes after the arrival it leaves, the rider's recent lines first. When no bus leaves
/// then, or the times aren't out yet, it says so instead, and opens nothing. RN has no such section.
struct RouteBusesRow: View {
    let summary: BusSummary
    /// The tiles count minutes from the arrival, not from now
    var isBeforeArrival = true
    let onOpen: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.isSplitDetail) private var isSplitDetail

    var body: some View {
        switch summary {
        case .hidden:
            EmptyView()
        case .later, .none:
            section {
                header(isButton: false)
                Text(NativeStrings.string(summary == .later ? "buses.row.later" : "buses.row.none"))
                    .font(theme.labelFont(size: 14.5))
                    .foregroundStyle(theme.colors.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        case .departures(let lines, let next):
            section {
                Button(action: onOpen) {
                    VStack(alignment: .leading, spacing: 2) {
                        header(isButton: true)
                        Text(verbatim: subtitle(lines: lines))
                            .font(theme.labelFont(size: 14.5))
                            .foregroundStyle(theme.colors.label)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(NativeStrings.string("buses.title"))
                .accessibilityValue(subtitle(lines: lines))
                .accessibilityHint(NativeStrings.string("buses.row.hint"))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("route-buses")
                tiles(next).padding(.top, Spacing[1])
            }
            .transition(.opacity)
        }
    }

    /// A band across the phone's screen, as the stations are; a rounded card beside the route list
    private func section(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) { content() }
            .padding(.vertical, Spacing[4])
            .padding(.horizontal, isSplitDetail ? Spacing[4] : Spacing[5])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                theme.colors.secondaryBackground.color, in: .rect(cornerRadius: isSplitDetail ? 20 : 0, style: .continuous))
            .maxFontScale(1.2)
            .padding(.top, Spacing[3])
            .padding(.horizontal, isSplitDetail ? Spacing[4] : 0)
    }

    private func header(isButton: Bool) -> some View {
        HStack(spacing: Spacing[2]) {
            Image(systemName: "bus.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(theme.colors.text.color.opacity(isButton ? 1 : 0.5))
                .accessibilityHidden(true)
            Text(NativeStrings.string("buses.title"))
                .font(theme.subheadingFont(size: 18))
                .foregroundStyle(theme.colors.text.color.opacity(isButton ? 1 : 0.7))
            Spacer(minLength: 0)
            if isButton {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.colors.label)
                    .accessibilityHidden(true)
            }
        }
    }

    private func subtitle(lines: Int) -> String {
        let unit = NativeStrings.string(isBeforeArrival ? "buses.row.afterArrival" : "buses.row.fromNow")
        return "\(NativeStrings.plural("buses.row.lines", lines)) · \(unit)"
    }

    /// Each line's next departure, on its own colour; any of them opens the board
    private func tiles(_ next: [BusChip]) -> some View {
        let inset = isSplitDetail ? Spacing[4] : Spacing[5]
        return ScrollView(.horizontal) {
            HStack(spacing: Spacing[2]) {
                ForEach(next) { chip in
                    Button(action: onOpen) { BusTile(chip: chip) }
                        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.7))
                        .accessibilityLabel(spoken(chip))
                }
            }
            .padding(.horizontal, inset)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -inset)
    }

    /// "Line 20, 19 minutes after you arrive, live"
    private func spoken(_ chip: BusChip) -> String {
        let when =
            chip.minutes == 0
            ? NativeStrings.string("buses.now")
            : NativeStrings.string(isBeforeArrival ? "buses.afterArrival" : "buses.inMinutes", chip.minutes)
        return [NativeStrings.string("buses.line", chip.line), when, chip.live ? NativeStrings.string("buses.live") : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// A line's next departure on the line's colour, as on the bus's sign: the number, then the minutes, large, with the
/// live signal when it follows the bus.
struct BusTile: View {
    let chip: BusChip

    var body: some View {
        let fill = BusBadgeColor(hex: chip.color)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(verbatim: NativeStrings.ltr(chip.line))
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if chip.live { LiveSignal(color: fill.text) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if chip.minutes == 0 {
                    Text(NativeStrings.string("buses.now"))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                } else {
                    Text(verbatim: "\(chip.minutes)")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(NativeStrings.string("buses.minShort"))
                        .font(.heebo(13, weight: .semibold))
                }
            }
            .lineLimit(1)
        }
        .foregroundStyle(fill.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(minWidth: 82, alignment: .leading)
        .background(fill.background, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }
}

/// The waves of a departure that follows the bus's position, pulsing
struct LiveSignal: View {
    var color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "dot.radiowaves.up.forward")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(color)
            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
            .accessibilityLabel(NativeStrings.string("buses.live"))
    }
}

#if DEBUG
#Preview("Buses section") {
    let now = Date.now
    VStack(spacing: 24) {
        RouteBusesRow(
            summary: .departures(
                lines: 8,
                next: [
                    BusChip(id: "1", line: "60א", color: "#00529B", time: now, minutes: 7),
                    BusChip(id: "2", line: "20", color: "#00875A", time: now, minutes: 19, live: true),
                    BusChip(id: "3", line: "142", color: "#F58220", time: now, minutes: 0),
                ]), onOpen: {})
        RouteBusesRow(summary: .later, onOpen: {})
    }
    .appLanguage(.hebrew)
}
#endif
