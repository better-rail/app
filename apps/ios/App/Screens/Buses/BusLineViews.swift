import BetterRailKit
import BetterRailUI
import SwiftUI

/// A bus line's number on its operator's brand colour, as on the bus's own sign. A line whose operator has no colour
/// (or a saved line that isn't running) gets the timeline glyphs' grey. Every badge of a size is as wide as the
/// others, so what follows one starts at the same place on every row; a long number ("142א") shrinks inside it.
struct BusLineBadge: View {
    let line: String
    /// "#RRGGBB"
    var color: String?
    var size: CGFloat = 16

    var body: some View {
        let fill = BusBadgeColor(hex: color)
        Text(verbatim: line)
            .font(.system(size: size, weight: .bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(fill.text)
            .padding(.horizontal, size * 0.2)
            .frame(width: Self.width(size: size), height: (size * 1.6).rounded())
            .background(fill.background, in: .rect(cornerRadius: size * 0.4, style: .continuous))
            // A hairline keeps a dark brand colour apart from a dark ground, and a pale one from a light ground
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
            }
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            .accessibilityLabel(NativeStrings.string("buses.line", line))
    }

    /// Room for three digits at full size
    static func width(size: CGFloat) -> CGFloat { (size * 2.85).rounded() }
}

/// A badge's fill from the server's "#RRGGBB", and the text that reads on it
struct BusBadgeColor {
    let background: Color
    let text: Color

    init(hex: String?) {
        guard let hex, hex.count == 7, hex.hasPrefix("#"), let rgb = UInt32(hex.dropFirst(), radix: 16) else {
            background = DynamicColor(light: .argb(0xFF55_5555), dark: .argb(0xFF8E_8E93)).color
            text = .white
            return
        }
        let red = Double((rgb >> 16) & 0xFF) / 255
        let green = Double((rgb >> 8) & 0xFF) / 255
        let blue = Double(rgb & 0xFF) / 255
        background = Color(red: red, green: green, blue: blue)
        // Perceived brightness: dark text on a yellow, white on the rest
        text = 0.299 * red + 0.587 * green + 0.114 * blue > 0.68 ? .black : .white
    }
}

/// One of the rider's lines in route details: only the number and the next departure, the time in the passing
/// stops' type.
struct BusChipView: View {
    let chip: BusChip

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    var body: some View {
        HStack(spacing: 5) {
            BusLineBadge(line: chip.line, color: chip.color, size: 13)
            time
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(theme.colors.text)
                .layoutPriority(1)
                // As the station's time: half a tray has no room to grow into
                .maxFontScale(1.1)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var time: some View {
        let label = Text(verbatim: ClockFormat.time(chip.time, use12Hour: uses12HourClock))
        if let timeFont = theme.timeFont {
            label.font(theme.routeTimeFont(size: 24 * 0.62)).tracking(timeFont.letterSpacing)
        } else {
            label.systemFont(size: 15, weight: .semibold)
        }
    }
}

/// Where the rider's lines will be, before they chose any: an empty line row, dashed, whose star sits where the rows'
/// stars are and fills now and then, which shows the tap better than a sentence explains it.
struct MyLinesSlot: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isFilled = false

    var body: some View {
        let dash = StrokeStyle(lineWidth: 1, dash: [5, 4])
        HStack(spacing: Spacing[3]) {
            Image(systemName: "bus.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.colors.dim)
                .frame(width: BusLineBadge.width(size: 16), height: 26)
                .overlay { RoundedRectangle(cornerRadius: 6.4, style: .continuous).strokeBorder(theme.colors.dim.color.opacity(0.6), style: dash) }
                .accessibilityHidden(true)
            Text(NativeStrings.string("buses.myLinesHint"))
                .font(.heebo(15))
                .foregroundStyle(theme.colors.text.color.opacity(0.8))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: isFilled ? "star.fill" : "star")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Palette.orangeMuted.color)
                .contentTransition(.symbolEffect(.replace))
                .scaleEffect(isFilled ? 1.25 : 1)
                .frame(width: 40, height: 44)
                .accessibilityHidden(true)
        }
        .padding(.leading, Spacing[3])
        .padding(.trailing, Spacing[1])
        .padding(.vertical, Spacing[2])
        .frame(minHeight: 60)
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.colors.dim.color.opacity(0.5), style: dash)
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .task {
            guard !reduceMotion else { return }
            // The star fills, holds and empties, every few seconds
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.spring(duration: 0.35, bounce: 0.5)) { isFilled = true }
                try? await Task.sleep(for: .seconds(0.9))
                withAnimation(.easeOut(duration: 0.3)) { isFilled = false }
            }
        }
    }
}

/// The dot before a departure that follows the bus's position
struct LiveDot: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        Circle()
            .fill(theme.colors.success)
            .frame(width: 7, height: 7)
            .accessibilityLabel(NativeStrings.string("buses.live"))
    }
}

/// A line in the buses sheet: its number, where it goes, who runs it, its next departures, and the star that keeps it
/// among the rider's lines.
struct BusLineRow: View {
    let line: BusLine
    /// Named under the destination for the rider's own lines, which mix stops
    var stopName: String?
    let isSaved: Bool
    /// The answer is in, so a line without departures has none soon
    var isLoaded = true
    var isFirst = false
    let onToggle: () -> Void
    /// The app the rider opens lines in: a tap opens it there, and a touch-and-hold offers the others
    var preferredApp: TransitApp?
    /// Opens the line in another app
    let onOpen: (TransitApp) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock

    var body: some View {
        HStack(spacing: Spacing[3]) {
            // The row opens the line elsewhere; the star beside it is its own button
            AppMenu(
                title: NativeStrings.string("buses.openLineIn", line.line), apps: TransitApp.allCases,
                preferred: preferredApp, name: \.title, onPick: onOpen
            ) {
                HStack(spacing: Spacing[3]) {
                    BusLineBadge(line: line.line, color: line.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: title)
                            .font(.heebo(16.5, weight: .medium))
                            .foregroundStyle(theme.colors.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !subtitle.isEmpty {
                            Text(verbatim: subtitle)
                                .font(.heebo(13))
                                .foregroundStyle(theme.colors.dim)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    times
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.unstyled)
            .accessibilityIdentifier("bus-line-\(line.id)")
            Button(action: onToggle) {
                Image(systemName: isSaved ? "star.fill" : "star")
                    .font(.system(size: 18, weight: .medium))
                    // The favorite routes' star
                    .foregroundStyle(isSaved ? Palette.orangeMuted.color : theme.colors.dim.color.opacity(0.7))
                    .frame(width: 40, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.unstyled)
            .accessibilityLabel(NativeStrings.string(isSaved ? "buses.removeLine" : "buses.addLine", line.line))
            .accessibilityAddTraits(isSaved ? .isSelected : [])
            .accessibilityIdentifier("bus-line-star-\(line.id)")
        }
        .padding(.leading, Spacing[3])
        .padding(.trailing, Spacing[1])
        .padding(.vertical, Spacing[2])
        .frame(minHeight: 60)
        .overlay(alignment: .top) {
            if !isFirst { Rectangle().fill(theme.colors.background).frame(height: 1) }
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    /// Where it goes; a line the rail API names no destination for is known by its operator
    private var title: String {
        line.destination.isEmpty ? (line.operator ?? NativeStrings.string("buses.line", line.line)) : line.destination
    }

    private var subtitle: String {
        let company = line.destination.isEmpty ? nil : line.operator
        return [company, stopName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var times: some View {
        if let next = line.departures.first {
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 5) {
                    if next.live { LiveDot() }
                    Text(verbatim: time(next))
                        .font(.system(size: 17, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(theme.colors.text)
                }
                let later = line.departures.dropFirst().prefix(2).map(time)
                if !later.isEmpty {
                    Text(verbatim: later.joined(separator: " · "))
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(theme.colors.dim)
                }
            }
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .combine)
        } else if isLoaded {
            Text(NativeStrings.string("buses.noUpcoming"))
                .font(.heebo(13))
                .foregroundStyle(theme.colors.dim)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 96, alignment: .trailing)
        }
    }

    private func time(_ departure: BusDeparture) -> String {
        ClockFormat.time(departure.date, use12Hour: uses12HourClock)
    }
}

/// A menu of apps to open something in. Until the rider picked one, a tap shows the menu; after, a tap opens in their
/// app and a touch-and-hold shows the menu, their app checked, to pick another.
struct AppMenu<App: Hashable, Label: View>: View {
    let title: String
    let apps: [App]
    let preferred: App?
    let name: (App) -> String
    let onPick: (App) -> Void
    @ViewBuilder var label: Label

    var body: some View {
        if let preferred {
            Menu { items } label: { label } primaryAction: { onPick(preferred) }
        } else {
            Menu { items } label: { label }
        }
    }

    private var items: some View {
        Section(title) {
            ForEach(apps, id: \.self) { app in
                Button { onPick(app) } label: {
                    if app == preferred { SwiftUI.Label(name(app), systemImage: "checkmark") } else { Text(name(app)) }
                }
            }
        }
    }
}

extension TransitApp {
    /// The app's name, as its makers write it
    var title: String { NativeStrings.string("buses.app.\(rawValue)") }
}

extension MapsApp {
    var title: String {
        switch self {
        case .apple: NativeStrings.string("buses.app.appleMaps")
        case .google: NativeStrings.string("buses.app.googleMaps")
        }
    }
}
