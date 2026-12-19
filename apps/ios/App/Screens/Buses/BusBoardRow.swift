import BetterRailKit
import BetterRailUI
import SwiftUI

/// A departure on the buses board: a `BusRow` with a star that puts the line in route details. A tap opens it in
/// place, with walking directions to the stop and the line in another app: the tap itself never leaves the app.
struct BusBoardRow: View {
    let row: BoardRow
    let isExpanded: Bool
    let onToggle: () -> Void
    /// Starred lines are the ones route details shows
    var isFavorite = false
    var onFavorite: () -> Void = {}
    var transitApp: TransitApp?
    var mapsApp: MapsApp?
    let onNavigate: (BusStop, MapsApp) -> Void
    let onOpen: (TransitApp) -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onToggle) {
                    BusRow(row: row)
                        .padding(.leading, Spacing[3])
                        .contentShape(.rect)
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(BusRowText.spoken(row, uses12HourClock: uses12HourClock))
                .accessibilityValue(NativeStrings.string(isExpanded ? "buses.expanded" : "buses.collapsed"))
                .accessibilityHint(isExpanded ? "" : NativeStrings.string("buses.expandHint"))
                .accessibilityIdentifier("bus-row-\(row.line.id)")
                star
            }
            if isExpanded {
                actions
                    .padding(.leading, BusRow.textInset + Spacing[3])
                    .transition(.opacity)
            }
        }
    }

    private var star: some View {
        Button(action: onFavorite) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(isFavorite ? Palette.orangeMuted.color : theme.colors.label.color)
                .frame(width: 44)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.unstyled)
        .sensoryFeedback(.impact(weight: .light), trigger: isFavorite)
        .accessibilityLabel(
            "\(NativeStrings.string(isFavorite ? "buses.unfavorite" : "buses.favorite")), \(NativeStrings.string("buses.line", row.line.line))")
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
        .accessibilityIdentifier("bus-star-\(row.line.id)")
    }

    /// The line's later times, the stop's code and the operator, then the two ways on as rows of the group: on foot to
    /// the stop, and the line in another app
    private var actions: some View {
        VStack(alignment: .leading, spacing: 0) {
            later
                .padding(.trailing, Spacing[3])
                .padding(.bottom, Spacing[1])
            Text(verbatim: stopLine)
                .font(theme.labelFont(size: 14))
                .foregroundStyle(theme.colors.label)
                .multilineTextAlignment(.leading)
                .padding(.trailing, Spacing[3])
                .padding(.bottom, Spacing[3])
            menus { title in
                link(title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { BusSeparator() }
                    .contentShape(.rect)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.unstyled)
    }

    @ViewBuilder private var later: some View {
        if row.later.isEmpty {
            Text(NativeStrings.string("buses.noLater"))
                .font(theme.labelFont(size: 15))
                .foregroundStyle(theme.colors.label)
        } else {
            let times = row.later.map { NativeStrings.ltr(ClockFormat.time($0.date, use12Hour: uses12HourClock)) }
            Text(verbatim: NativeStrings.string("buses.laterTimes", times.joined(separator: " · ")))
                .font(theme.labelFont(size: 15))
                .foregroundStyle(theme.colors.text)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func menus(@ViewBuilder label: @escaping (String) -> some View) -> some View {
        if let stop = row.stop, stop.hasLocation {
            AppMenu(
                title: NativeStrings.string("buses.navigate"), apps: MapsApp.allCases, preferred: mapsApp,
                name: \.title, onPick: { onNavigate(stop, $0) }
            ) {
                label(NativeStrings.string("buses.directions"))
            }
            .accessibilityIdentifier("bus-directions-\(row.line.id)")
        }
        AppMenu(
            apps: TransitApp.allCases, preferred: transitApp, name: \.title, onPick: onOpen
        ) {
            label(
                transitApp.map { NativeStrings.string("buses.openIn", $0.title) }
                    ?? NativeStrings.string("buses.openInApp"))
        }
        .accessibilityIdentifier("bus-open-\(row.line.id)")
    }

    private func link(_ title: String) -> some View {
        Text(title)
            .font(.heebo(16))
            .foregroundStyle(theme.colors.accentText)
            .lineLimit(1)
            .frame(minHeight: 44)
            .contentShape(.rect)
    }

    private var stopLine: String {
        let stop = row.stop.map { NativeStrings.string("buses.stopCode", $0.code) }
        let company = row.line.destination.isEmpty ? nil : row.line.operator
        return [stop, company].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A departure as a row of a settings-style group: the line's badge, where it goes, then its clock time, the one
/// bold thing. A bus the rider can't walk to in time says so in red.
struct BusRow: View {
    let row: BoardRow

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    private static let gap: CGFloat = 12

    /// Where a row's text starts, for what lines up under it
    static var textInset: CGFloat { BusLineBadge.width(size: 15) + gap }

    var body: some View {
        HStack(spacing: Self.gap) {
            BusLineBadge(line: row.line.line, color: row.line.color, size: 15)
                .opacity(row.isCatchable ? 1 : 0.45)
            details.frame(maxWidth: .infinity, alignment: .leading)
            BusClock(departure: row.departure, isDim: !row.isCatchable).maxFontScale(1.1)
        }
        .padding(.vertical, Spacing[3])
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: BusRowText.title(row.line))
                .font(theme.labelFont(size: 16.5))
                .foregroundStyle(theme.colors.text)
                .lineLimit(1)
                .maxFontScale(1.25)
            if !row.isCatchable {
                Text(NativeStrings.string("buses.hardToCatch"))
                    .font(theme.labelFont(size: 14))
                    .foregroundStyle(theme.colors.destroy)
                    .lineLimit(1)
                    .maxFontScale(1.2)
            }
        }
    }
}

/// A departure's time in the route's time face, marked when it follows the bus's position
struct BusClock: View {
    let departure: BusDeparture
    var size: CGFloat = 18
    var isDim = false

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    var body: some View {
        HStack(spacing: 3) {
            if departure.live {
                Image(systemName: "dot.radiowaves.up.forward")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(theme.colors.success)
                    .frame(width: 10)
                    .accessibilityLabel(NativeStrings.string("buses.live"))
            }
            let label = Text(verbatim: ClockFormat.time(departure.date, use12Hour: uses12HourClock))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(isDim ? theme.colors.label : theme.colors.text)
            if let timeFont = theme.timeFont {
                label.font(theme.routeTimeFont(size: size, weight: .bold)).tracking(timeFont.letterSpacing)
            } else {
                label.systemFont(size: size, weight: .bold).monospacedDigit()
            }
        }
    }
}

/// The line between two rows of a list
struct BusSeparator: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle().fill(theme.colors.separator).frame(height: 1 / displayScale)
    }
}

/// What a bus row says, in words
enum BusRowText {
    /// Where it goes; a line the rail API names no destination for is known by its operator
    static func title(_ line: BusLine) -> String {
        line.destination.isEmpty
            ? (line.operator ?? NativeStrings.string("buses.line", NativeStrings.ltr(line.line))) : line.destination
    }

    /// "Line 60א, Kidma. 20:40. Live."
    static func spoken(_ row: BoardRow, uses12HourClock: Bool) -> String {
        let line = row.line
        let clock = { (date: Date) in ClockFormat.time(date, use12Hour: uses12HourClock) }
        let parts: [String?] = [
            [NativeStrings.string("buses.line", line.line), line.destination.isEmpty ? nil : line.destination]
                .compactMap { $0 }.joined(separator: ", "),
            clock(row.departure.date),
            row.departure.live ? NativeStrings.string("buses.live") : nil,
            row.isCatchable ? nil : NativeStrings.string("buses.hardToCatch"),
        ]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}
