import BetterRailKit
import BetterRailUI
import SwiftUI

/// The buses leaving the destination station: a small tray hanging off the station's own card, a mini of the change
/// block (`RouteExchangeDetails`): its bus node sits on the timeline's track under the train glyph, as large as a
/// passing stop's circle, and what it says starts where the station's name does. Until the rider chose lines it only
/// offers to choose; then it lists theirs, two to a row, each with its number and next departure. Tapping it opens
/// the buses sheet with every line. RN has no such block.
struct RouteBusesBlock: View {
    let buses: InlineBuses
    /// The start of the window the departures cover
    let time: Date
    let onOpen: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.isSplitDetail) private var isSplitDetail
    @ScaledMetric(relativeTo: .body) private var splitTimeWidth = SplitTimelineGrid.timeWidth

    /// The tray's margin around the node, which keeps its corners concentric with the node's circle
    private static let inset: CGFloat = 6
    /// `RouteStationCard`'s glyph column
    private static let phoneTrackWidth: CGFloat = 42.5

    /// The phone's is a passing stop's circle
    private var nodeSize: CGFloat { isSplitDetail ? 28 : 30 }

    var body: some View {
        if buses != .hidden {
            Button(action: onOpen) {
                Group {
                    if isSplitDetail { splitRow } else { phoneRow }
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            // The destination card's own fill, so the tray reads as part of the station
            .background(isSplitDetail ? Color.clear : theme.colors.secondaryBackground.color)
            .maxFontScale(1.2)
            .accessibilityIdentifier("route-buses")
            .transition(.opacity)
        }
    }

    /// `RouteStationCard`'s columns: the time's stays empty, and the tray takes the glyph's and the details'
    private var phoneRow: some View {
        FlexRow {
            Color.clear.frame(height: 0).frame(maxWidth: .infinity).flex(0.4)
            Color.clear.frame(width: Self.phoneTrackWidth, height: 0)
            tray(trackWidth: Self.phoneTrackWidth, gap: Spacing[4])
                .padding(.trailing, Spacing[1])
                // Back over the glyph's column, which the row measures as the card does
                .padding(.leading, -Self.phoneTrackWidth)
                .flex(1)
        }
        .padding(.bottom, Spacing[3])
        .padding(.leading, Spacing[5] + 8)
        .padding(.trailing, Spacing[2])
    }

    private var splitRow: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: splitTimeWidth + SplitTimelineGrid.gap, height: 0)
            tray(trackWidth: SplitTimelineGrid.trackWidth, gap: SplitTimelineGrid.gap)
        }
        .padding(.horizontal, SplitTimelineGrid.inset)
        .padding(.bottom, Spacing[3])
    }

    /// The node on the track, the content on the details' edge, and the chevron that says it opens
    private func tray(trackWidth: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: 0) {
            node.frame(width: trackWidth)
            content
                .padding(.leading, gap)
                // Rows of chips keep off the tray's edge; a single row is shorter than the node anyway
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.colors.text.color.opacity(0.35))
                .padding(.leading, 6)
                .padding(.trailing, 10)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Self.inset)
        .background(theme.colors.secondaryLighter, in: .rect(cornerRadius: nodeSize / 2 + Self.inset))
    }

    /// The change block's circle, small
    private var node: some View {
        Image(systemName: "bus.fill")
            .font(.system(size: nodeSize * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: nodeSize, height: nodeSize)
            .background(theme.colors.secondary, in: .circle)
            .accessibilityHidden(true)
    }

    /// "Line 16, 14:51" for VoiceOver
    private func spoken(_ chip: BusChip) -> String {
        "\(NativeStrings.string("buses.line", chip.line)) \(ClockFormat.time(chip.time, use12Hour: uses12HourClock))"
    }

    @ViewBuilder private var content: some View {
        switch buses {
        case .hidden:
            EmptyView()
        case .prompt:
            Text(NativeStrings.string("buses.choose"))
                .font(theme.labelFont(size: 15, weight: .medium))
                .foregroundStyle(theme.colors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        case .lines(let chips):
            // Two to a row, in halves of the tray, so a chip starts at the same place whatever the others say
            Grid(alignment: .leading, horizontalSpacing: Spacing[2], verticalSpacing: 6) {
                ForEach(Array(stride(from: 0, to: chips.count, by: 2)), id: \.self) { index in
                    GridRow {
                        BusChipView(chip: chips[index]).frame(maxWidth: .infinity, alignment: .leading)
                        if index + 1 < chips.count {
                            BusChipView(chip: chips[index + 1]).frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Color.clear.frame(height: 0).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(NativeStrings.string("buses.title"))
            .accessibilityValue(chips.map(spoken).joined(separator: ", "))
        case .noDepartures:
            Text(NativeStrings.string("buses.noDepartures", ClockFormat.time(time, use12Hour: uses12HourClock)))
                .font(theme.labelFont(size: 13.5))
                // The label grey is too faint on the tray's tint
                .foregroundStyle(theme.colors.text.color.opacity(0.7))
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
    }
}

#if DEBUG
#Preview("Buses block") {
    let now = Date.now
    VStack(spacing: 24) {
        RouteBusesBlock(buses: .prompt, time: now, onOpen: {})
        RouteBusesBlock(
            buses: .lines([
                BusChip(id: "1", line: "60א", color: "#00529B", time: now),
                BusChip(id: "2", line: "52", time: now.addingTimeInterval(360)),
                BusChip(id: "3", line: "142", color: "#F58220", time: now.addingTimeInterval(900)),
            ]), time: now, onOpen: {})
        RouteBusesBlock(buses: .noDepartures, time: now, onOpen: {})
    }
    .appLanguage(.hebrew)
}
#endif
