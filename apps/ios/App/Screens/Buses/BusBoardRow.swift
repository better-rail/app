import BetterRailKit
import BetterRailUI
import SwiftUI

/// A departure on the buses board: the line, where it goes, the stop and the walk to it, and how long after the
/// board's start it leaves. A tap opens the row in place, with walking directions to the stop and the line in another
/// app: the tap itself never leaves the app. A departure the rider can't walk to in time shows faded.
struct BusBoardRow: View {
    let row: BoardRow
    /// The minutes count from the train's arrival, not from now
    var isBeforeArrival = true
    var isFirst = false
    let isExpanded: Bool
    let onToggle: () -> Void
    var transitApp: TransitApp?
    var mapsApp: MapsApp?
    let onNavigate: (BusStop, MapsApp) -> Void
    let onOpen: (TransitApp) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                summary
                    .opacity(row.isCatchable ? 1 : 0.5)
                    .padding(.horizontal, Spacing[3])
                    .padding(.vertical, Spacing[2])
                    .frame(minHeight: 60)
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
        .overlay(alignment: .top) {
            if !isFirst {
                Rectangle()
                    .fill(colorScheme == .dark ? theme.colors.inputPlaceholderBackground : theme.colors.background)
                    .frame(height: 1)
            }
        }
        .clipped()
    }

    private var summary: some View {
        HStack(spacing: Spacing[3]) {
            BusLineBadge(line: row.line.line, color: row.line.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.heebo(16.5, weight: .medium))
                    .foregroundStyle(theme.colors.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                details
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 1) {
                Text(verbatim: wait)
                    .font(.heebo(17, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(theme.colors.text)
                HStack(spacing: 4) {
                    if row.departure.live { LiveDot() }
                    Text(verbatim: NativeStrings.ltr(clock(row.departure.date)))
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(theme.colors.label)
                }
            }
            .lineLimit(1)
            .fixedSize()
        }
    }

    /// The walk to the stop, the line's next departure, and whether the walk is longer than the wait. The stop's
    /// name is in the opened row: the station's stops are named by side ("רציפים", "הורדה"), which says little here.
    private var details: some View {
        let walk = row.stop?.walkMinutes
        let then = row.later.first.map { NativeStrings.string("buses.then", NativeStrings.ltr(clock($0.date))) }
        return HStack(spacing: 4) {
            if let walk {
                Image(systemName: "figure.walk")
                    .font(.system(size: 11, weight: .medium))
                Text(verbatim: NativeStrings.string("buses.minutes", walk)).fixedSize()
            }
            if !row.isCatchable {
                if walk != nil { dot }
                Text(NativeStrings.string("buses.hardToCatch")).fontWeight(.medium).fixedSize()
            } else if let then {
                if walk != nil { dot }
                Text(verbatim: then).lineLimit(1).fixedSize()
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
                        actionLabel(NativeStrings.string("buses.directions"), systemImage: "figure.walk")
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
                        systemImage: "arrow.up.forward.app")
                }
                .accessibilityIdentifier("bus-open-\(row.line.id)")
            }
            .menuStyle(.button)
            .buttonStyle(.unstyled)
        }
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .accessibilityHidden(true)
            Text(title)
                .font(.heebo(15, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(theme.colors.text)
        .padding(.horizontal, Spacing[3])
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(
            colorScheme == .dark ? theme.colors.inputPlaceholderBackground : theme.colors.background,
            in: .capsule)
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

    private var wait: String {
        row.minutes == 0 ? NativeStrings.string("buses.now") : NativeStrings.string("buses.minutes", row.minutes)
    }

    private func clock(_ date: Date) -> String { ClockFormat.time(date, use12Hour: uses12HourClock) }

    /// "Line 60א, Kidma. 2 min walk. 7 min after you arrive, 20:40. Live."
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
