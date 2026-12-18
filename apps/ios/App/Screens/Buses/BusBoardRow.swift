import BetterRailKit
import BetterRailUI
import SwiftUI

/// A departure on the buses board, as a card tinted with the line's colour: its number on that colour, where it goes,
/// the time and the walk to the stop, and how many minutes after the board's start it leaves, large, in green when it
/// follows the bus. A tap opens the card in place, with walking directions to the stop and the line in another app:
/// the tap itself never leaves the app. A departure the rider can't walk to in time shows faded.
struct BusBoardRow: View {
    let row: BoardRow
    /// The minutes count from the train's arrival, not from now
    var isBeforeArrival = true
    let isExpanded: Bool
    let onToggle: () -> Void
    var transitApp: TransitApp?
    var mapsApp: MapsApp?
    let onNavigate: (BusStop, MapsApp) -> Void
    let onOpen: (TransitApp) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.colorScheme) private var colorScheme

    private var fill: BusBadgeColor { BusBadgeColor(hex: row.line.color) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                summary
                    .padding(.horizontal, Spacing[3])
                    .padding(.vertical, 12)
                    .contentShape(.rect)
            }
            .buttonStyle(.unstyled)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenSummary)
            .accessibilityHint(isExpanded ? "" : NativeStrings.string("buses.expandHint"))
            .accessibilityAddTraits(isExpanded ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("bus-row-\(row.line.id)")
            if isExpanded {
                actions
                    .padding(.horizontal, Spacing[3])
                    .padding(.bottom, Spacing[3])
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background {
            let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
            ZStack {
                shape.fill(theme.colors.secondaryBackground)
                shape.fill(fill.background.opacity(colorScheme == .dark ? 0.3 : 0.12))
            }
        }
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
        .opacity(row.isCatchable ? 1 : 0.55)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private var summary: some View {
        HStack(spacing: Spacing[3]) {
            BusLineBadge(line: row.line.line, color: row.line.color, size: 19)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .font(.heebo(17, weight: .semibold))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                details
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            minutes
        }
    }

    /// The minutes, large, in green with the live signal when they follow the bus
    private var minutes: some View {
        let color = row.departure.live ? theme.colors.success.color : theme.colors.text.color
        return VStack(alignment: .trailing, spacing: -2) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if row.departure.live { LiveSignal(color: color) }
                if row.minutes == 0 {
                    Text(NativeStrings.string("buses.now"))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                } else {
                    Text(verbatim: "\(row.minutes)")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
            }
            if row.minutes > 0 {
                Text(NativeStrings.string("buses.minShort"))
                    .font(.heebo(13, weight: .semibold))
            }
        }
        .foregroundStyle(color)
        .lineLimit(1)
        .fixedSize()
    }

    /// The clock time, the walk to the stop, and the line's next departure or that the walk is longer than the wait
    private var details: some View {
        let walk = row.stop?.walkMinutes
        let then = row.later.first.map { NativeStrings.string("buses.then", NativeStrings.ltr(clock($0.date))) }
        return HStack(spacing: 4) {
            Text(verbatim: NativeStrings.ltr(clock(row.departure.date))).fontWeight(.semibold).fixedSize()
            if let walk {
                dot
                Image(systemName: "figure.walk")
                    .font(.system(size: 11, weight: .semibold))
                Text(verbatim: NativeStrings.string("buses.minutes", walk)).fixedSize()
            }
            if !row.isCatchable {
                dot
                Text(NativeStrings.string("buses.hardToCatch")).fontWeight(.semibold).fixedSize()
            } else if let then {
                dot
                Text(verbatim: then).lineLimit(1)
            }
        }
        .font(.heebo(13.5))
        .foregroundStyle(theme.colors.label)
    }

    private var dot: some View { Text(verbatim: "·") }

    /// The stop's full name and code, then the two ways on: on foot to the stop, and the line in another app
    private var actions: some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(verbatim: stopLine)
                .font(.heebo(13.5))
                .foregroundStyle(theme.colors.label)
                .multilineTextAlignment(.leading)
            HStack(spacing: Spacing[2]) {
                if let stop = row.stop, stop.hasLocation {
                    AppMenu(
                        title: NativeStrings.string("buses.navigate"), apps: MapsApp.allCases, preferred: mapsApp,
                        name: \.title, onPick: { onNavigate(stop, $0) }
                    ) {
                        actionLabel(NativeStrings.string("buses.directions"), systemImage: "figure.walk", isPrimary: false)
                    }
                    .accessibilityIdentifier("bus-directions-\(row.line.id)")
                }
                AppMenu(
                    title: NativeStrings.string("buses.openLineIn", NativeStrings.ltr(row.line.line)),
                    apps: TransitApp.allCases, preferred: transitApp, name: \.title, onPick: onOpen
                ) {
                    actionLabel(
                        transitApp.map { NativeStrings.string("buses.openIn", $0.title) }
                            ?? NativeStrings.string("buses.openInApp"),
                        systemImage: "arrow.up.forward.app", isPrimary: true)
                }
                .accessibilityIdentifier("bus-open-\(row.line.id)")
            }
            .menuStyle(.button)
            .buttonStyle(.unstyled)
        }
    }

    /// On the line's colour for the main action; on the card's own background for the other
    private func actionLabel(_ title: String, systemImage: String, isPrimary: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .accessibilityHidden(true)
            Text(title)
                .font(.heebo(15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(isPrimary ? fill.text : theme.colors.text.color)
        .padding(.horizontal, Spacing[3])
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(isPrimary ? fill.background : theme.colors.secondaryBackground.color, in: .capsule)
        .contentShape(.capsule)
    }

    /// Where it goes; a line the rail API names no destination for is known by its operator
    private var title: String {
        let line = row.line
        return line.destination.isEmpty
            ? (line.operator ?? NativeStrings.string("buses.line", NativeStrings.ltr(line.line))) : line.destination
    }

    private var stopLine: String {
        let stop = row.stop.map { stop in
            [stop.name.isEmpty ? nil : stop.name, NativeStrings.string("buses.stopCode", stop.code)].compactMap { $0 }
        } ?? []
        let company = row.line.destination.isEmpty ? nil : row.line.operator
        return (stop + [company].compactMap { $0 }).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func clock(_ date: Date) -> String { ClockFormat.time(date, use12Hour: uses12HourClock) }

    /// "Line 60א, Kidma. 2 min walk. 7 minutes after you arrive, 20:40. Live."
    private var spokenSummary: String {
        let line = row.line
        let when =
            row.minutes == 0
            ? NativeStrings.string("buses.now")
            : NativeStrings.string(isBeforeArrival ? "buses.afterArrival" : "buses.inMinutes", row.minutes)
        let parts: [String?] = [
            [NativeStrings.string("buses.line", line.line), line.destination.isEmpty ? nil : line.destination]
                .compactMap { $0 }.joined(separator: ", "),
            row.stop?.walkMinutes.map { NativeStrings.string("buses.walk", $0) },
            "\(when), \(clock(row.departure.date))",
            row.departure.live ? NativeStrings.string("buses.live") : nil,
            row.isCatchable ? nil : NativeStrings.string("buses.hardToCatch"),
            row.later.first.map { NativeStrings.string("buses.then", clock($0.date)) },
        ]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}
