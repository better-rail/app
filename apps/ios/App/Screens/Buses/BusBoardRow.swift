import BetterRailKit
import BetterRailUI
import SwiftUI

/// A line on the buses sheet, under its stop: a `BusRow` with a star that puts the line in route details. A tap opens it in
/// place, with the line's later times and the line in another app: the tap itself
/// never leaves the app.
struct BusBoardRow: View {
    let row: BoardRow
    let isExpanded: Bool
    let onToggle: () -> Void
    /// Starred lines are the ones route details shows
    var isFavorite = false
    var onFavorite: () -> Void = {}
    var transitApp: TransitApp?
    var installedTransitApps: [TransitApp] = TransitApp.allCases
    /// Second argument is true when the rider picked the app from the menu (persists it as their default)
    let onOpen: (TransitApp, Bool) -> Void
    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The star stays by the first line while an opened destination wraps under it
            HStack(alignment: .top, spacing: 0) {
                Button(action: onToggle) {
                    BusRow(row: row, isExpanded: isExpanded)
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
                BusRowDetails(
                    row: row, showsStop: false, transitApp: transitApp, installedTransitApps: installedTransitApps,
                    onOpen: onOpen
                )
                .transition(.opacity)
            }
        }
    }

    private var star: some View {
        Button(action: onFavorite) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(isFavorite ? Palette.orangeMuted.color : theme.colors.label.color)
                // As tall as a one-line row, so it stays by the first line of a wrapped one
                .frame(width: 44, height: BusRow.oneLineHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.unstyled)
        .sensoryFeedback(.impact(weight: .light), trigger: isFavorite)
        // With its stop: the line has a star of its own at each
        .accessibilityLabel(
            [
                NativeStrings.string(isFavorite ? "buses.unfavorite" : "buses.favorite"),
                NativeStrings.string("buses.line", row.line.line), row.stop?.name,
            ].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
        .accessibilityIdentifier("bus-star-\(row.id)")
    }
}

/// What an opened departure adds under its row, from where the row's text starts: the line's later times, the stop's
/// code and the operator, then a pill that opens the line in the rider's transit app. On the buses sheet and in route
/// details alike.
struct BusRowDetails: View {
    let row: BoardRow
    /// Off under a stop's own header, which already has its code
    var showsStop = true
    var transitApp: TransitApp?
    var installedTransitApps: [TransitApp] = TransitApp.allCases
    let onOpen: (TransitApp, Bool) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    private var picker: TransitAppPicker {
        TransitAppPicker.resolve(installed: installedTransitApps, preferred: transitApp)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // After a departure the rider can't make, "no later ones" would read as if they could
            if !row.later.isEmpty || row.isCatchable {
                later
                    .padding(.trailing, Spacing[3])
                    .padding(.bottom, Spacing[1])
            }
            if !stopLine.isEmpty {
                Text(verbatim: stopLine)
                    .font(theme.labelFont(size: 14))
                    .foregroundStyle(theme.colors.label)
                    .multilineTextAlignment(.leading)
                    .padding(.trailing, Spacing[3])
                    .padding(.bottom, Spacing[3])
            }
            if picker != .hidden {
                openPill(picker)
                    .padding(.trailing, Spacing[3])
                    .padding(.bottom, Spacing[3])
            }
        }
        .padding(.leading, BusRow.textInset + Spacing[3])
    }

    /// Each later departure as a time of its own, in the route's time face, live ones marked as on the row
    @ViewBuilder private var later: some View {
        if row.later.isEmpty {
            Text(NativeStrings.string("buses.noLater"))
                .font(theme.labelFont(size: 15))
                .foregroundStyle(theme.colors.label)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let times = row.later.map { NativeStrings.ltr(ClockFormat.time($0.date, use12Hour: uses12HourClock)) }
            BusFlowLayout(spacing: 6) {
                Text(NativeStrings.string("buses.later"))
                    .font(theme.labelFont(size: 14))
                    .foregroundStyle(theme.colors.label)
                    .frame(minHeight: 26)
                ForEach(row.later, id: \.time) { departure in
                    // When the rider can't make the row's departure, they can't make these either
                    BusClock(departure: departure, size: 15, isDim: !row.isCatchable)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.colors.background, in: .rect(cornerRadius: 8, style: .continuous))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                NativeStrings.string("buses.laterTimes", times.joined(separator: ", "))
                    + (row.isCatchable ? "" : ". " + NativeStrings.string("buses.hardToCatch")))
        }
    }

    /// The line in the rider's transit app: hidden if none are installed, a direct button if only one is, and a split
    /// pill (or picker menu until they choose) when several are installed.
    private func openPill(_ picker: TransitAppPicker) -> some View {
        HStack(spacing: 0) {
            switch picker {
            case .hidden:
                EmptyView()
            case .direct(let app):
                Button { onOpen(app, false) } label: {
                    pillLabel(NativeStrings.string("buses.openIn", app.title))
                }
                .accessibilityIdentifier("bus-open-\(row.line.id)")
            case .menu(let preferred, let apps):
                if let preferred {
                    Button { onOpen(preferred, false) } label: {
                        pillLabel(NativeStrings.string("buses.openIn", preferred.title))
                    }
                    .accessibilityIdentifier("bus-open-\(row.line.id)")
                    Rectangle()
                        .fill(theme.colors.accentText.color.opacity(0.3))
                        .frame(width: 1, height: 20)
                        .accessibilityHidden(true)
                    Menu { menuItems(apps: apps, selected: preferred) } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.colors.accentText)
                            .padding(.leading, 8)
                            .padding(.trailing, 12)
                            .frame(maxHeight: .infinity)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel(NativeStrings.string("buses.openInApp"))
                    .accessibilityIdentifier("bus-apps-\(row.line.id)")
                } else {
                    Menu { menuItems(apps: apps, selected: nil) } label: {
                        pillLabel(NativeStrings.string("buses.openInApp"))
                    }
                    .accessibilityIdentifier("bus-open-\(row.line.id)")
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.unstyled)
        .frame(height: 40)
        .background(theme.colors.accentText.color.opacity(0.14), in: .capsule)
        .overlay { Capsule().strokeBorder(theme.colors.accentText.color.opacity(0.3), lineWidth: 1) }
        .clipShape(.capsule)
    }

    private func pillLabel(_ title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.forward.app")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.colors.accentText)
            Text(title)
                .font(.heebo(15, weight: .medium))
                .foregroundStyle(theme.colors.text)
                .lineLimit(1)
        }
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
    }

    /// The installed transit apps, the rider's checked, to pick another
    @ViewBuilder private func menuItems(apps: [TransitApp], selected: TransitApp?) -> some View {
        ForEach(apps, id: \.self) { app in
            Button { onOpen(app, true) } label: {
                if app == selected { Label(app.title, systemImage: "checkmark") } else { Text(app.title) }
            }
        }
    }

    private var stopLine: String {
        let stop = !showsStop ? nil : row.stop.map { NativeStrings.string("buses.stopCode", $0.code) }
        let company = row.line.destination.isEmpty ? nil : row.line.operator
        return [stop, company].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Lays its children out in rows, starting a new one when the next child doesn't fit, each row's children centered on
/// each other. Leading-aligned, so it follows the layout direction.
struct BusFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + row.height / 2), anchor: .leading, proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// A departure as a row of a settings-style group: the line's badge, where it goes, then its clock time, the one
/// bold thing. Opened, the destination shows whole, wrapping under itself; the badge and the time stay by its first
/// line.
struct BusRow: View {
    let row: BoardRow
    var isExpanded = false
    /// The stop it leaves from, under where it goes: for a line listed at several without their headers
    var stopName: String?

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    private static let gap: CGFloat = 12
    /// A row's first line: as tall as its badge
    static let lineHeight: CGFloat = (15 * 1.6).rounded()
    /// A one-line row, with its padding
    static var oneLineHeight: CGFloat { lineHeight + 2 * Spacing[3] }

    /// Where a row's text starts, for what lines up under it
    static var textInset: CGFloat { BusLineBadge.width(size: 15) + gap }

    var body: some View {
        HStack(alignment: .top, spacing: Self.gap) {
            BusLineBadge(line: row.line.line, color: row.line.color, size: 15)
                .opacity(row.isCatchable ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 0) {
                details.frame(minHeight: Self.lineHeight)
                if let stopName { BusRowStop(name: stopName) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            BusClock(departure: row.departure, isDim: !row.isCatchable).maxFontScale(1.1)
                .frame(minHeight: Self.lineHeight)
        }
        .padding(.vertical, Spacing[3])
    }

    // A departure the walk is longer than the wait for shows only dimmed; VoiceOver says it (`BusRowText.spoken`)
    private var details: some View {
        Text(verbatim: BusRowText.title(row.line))
            .font(theme.labelFont(size: 16.5))
            .foregroundStyle(theme.colors.text)
            .lineLimit(isExpanded ? nil : 1)
            .fixedSize(horizontal: false, vertical: isExpanded)
            .maxFontScale(1.25)
    }
}

/// The stop a row's line leaves from, under where it goes
struct BusRowStop: View {
    let name: String

    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(verbatim: name)
            .font(theme.labelFont(size: 14))
            .foregroundStyle(theme.colors.label)
            .lineLimit(1)
            .maxFontScale(1.25)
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

    /// "Line 60א, Kidma. 20:40. Live." With `stopName` after where it goes, when the row shows it.
    static func spoken(_ row: BoardRow, uses12HourClock: Bool, stopName: String? = nil) -> String {
        let line = row.line
        let clock = { (date: Date) in ClockFormat.time(date, use12Hour: uses12HourClock) }
        let parts: [String?] = [
            [NativeStrings.string("buses.line", line.line), line.destination.isEmpty ? nil : line.destination]
                .compactMap { $0 }.joined(separator: ", "),
            stopName,
            clock(row.departure.date),
            row.departure.live ? NativeStrings.string("buses.live") : nil,
            row.isCatchable ? nil : NativeStrings.string("buses.hardToCatch"),
        ]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}
