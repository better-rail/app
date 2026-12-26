import BetterRailKit
import BetterRailUI
import SwiftUI

/// `components/line-stations.tsx`: the line's stations top to bottom, as a strip in its colour, like a route diagram
/// on a platform: where it calls, with the level under the name of each station a disruption names. Tap one for its
/// card.
struct LineStationsStrip: View {
    let stops: [LineStop]
    let color: Color
    var onSelect: (String) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme

    private static let rowHeight: CGFloat = 52

    var body: some View {
        let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.stationId) { index, stop in
                row(stop, isFirst: index == 0, isLast: index == stops.count - 1, text: text)
            }
        }
        .padding(.vertical, Spacing[2])
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityIdentifier("line-stations")
    }

    private func row(_ stop: LineStop, isFirst: Bool, isLast: Bool, text: ServiceStatusText) -> some View {
        let isTerminal = isFirst || isLast
        let note: (text: String, color: Color)? =
            if let level = stop.level, let label = text.stopNote(stop) {
                (label, level.ink.color(for: colorScheme))
            } else if stop.irregular {
                (Localized.string("serviceStatus.someTrainsSkip"), theme.colors.label.color)
            } else {
                nil
            }
        return Button {
            onSelect(stop.stationId)
        } label: {
            HStack(spacing: 0) {
                // The rail: a segment above and below, and the station's mark over them
                VStack(spacing: 0) {
                    Rectangle().fill(isFirst ? Color.clear : color).frame(width: 6)
                    Rectangle().fill(isLast ? Color.clear : color).frame(width: 6)
                }
                .frame(width: 48)
                .overlay { mark(stop, isTerminal: isTerminal) }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(text.stationName(stop.stationId))
                        .font(.heebo(16, weight: isTerminal ? .bold : .regular))
                        .foregroundStyle(theme.colors.text)
                        .lineLimit(1)
                    if let note {
                        Text(note.text).font(.heebo(14)).foregroundStyle(note.color).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, Spacing[4])
            }
            .frame(minHeight: Self.rowHeight)
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("line-station-\(stop.stationId)")
    }

    /// A ring in the line's colour, larger at its ends; a "!" on a disc for a station a disruption names
    @ViewBuilder private func mark(_ stop: LineStop, isTerminal: Bool) -> some View {
        if stop.level != nil {
            let dark = colorScheme == .dark
            Circle()
                .fill(dark ? Color(red: 0.95, green: 0.95, blue: 0.97) : Color(red: 0.11, green: 0.11, blue: 0.12))
                .frame(width: 20, height: 20)
                .overlay {
                    ExclamationMark(
                        color: dark ? Color(red: 0.05, green: 0.07, blue: 0.13) : .white, size: 12)
                }
        } else {
            let size: CGFloat = isTerminal ? 18 : 14
            Circle()
                .fill(theme.colors.tertiaryBackground)
                .frame(width: size, height: size)
                .overlay { Circle().strokeBorder(color, lineWidth: isTerminal ? 4 : 3) }
        }
    }
}

#if DEBUG
#Preview("Line stations") {
    ScrollView {
        if let line = RailLines.line("6") {
            LineStationsStrip(
                stops: line.stops(status: StatusFixtures.snapshot.line("6"), on: .weekday), color: line.fill.color
            )
            .padding(Spacing[4])
        }
    }
    .appLanguage(.english)
}
#endif
