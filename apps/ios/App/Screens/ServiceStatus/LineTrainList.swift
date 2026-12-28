import BetterRailKit
import BetterRailUI
import SwiftUI

/// The line page's trains that aren't running as scheduled, as one list in the order they leave, with a filter by what
/// became of them when it is long. Every row has the same two lines, whatever became of the train, so the list can be
/// run down: rows that each said as much as there was to say were a headache to read.
struct LineTrainList: View {
    let trains: LineTrains
    var line: RailLine?

    @State private var filter: LineTrains.Kind?
    @State private var showsAll = false
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.displayScale) private var displayScale

    /// The rows a long list opens with. One this short is also read faster than a filter over it.
    private static let maxTrains = 8
    /// A list only this many rows longer is shown whole: a button isn't worth the two rows it hides
    private static let maxTrainsSlack = 2

    var body: some View {
        let palette = StatusPalette(theme: theme, density: .full)
        let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
        let kinds = trains.kinds
        let isFiltered = kinds.count > 1 && trains.entries.count > Self.maxTrains
        // A kind the last refresh emptied is no filter
        let filter = filter.flatMap { isFiltered && kinds.contains($0) ? $0 : nil }
        let entries = trains.entries(of: filter)
        let shown =
            showsAll || entries.count <= Self.maxTrains + Self.maxTrainsSlack
            ? entries : Array(entries.prefix(Self.maxTrains))
        VStack(alignment: .leading, spacing: Spacing[3]) {
            StatusSectionTitle(text: text.trainListTitle(trains), size: 20)
            if isFiltered {
                chips(kinds, selected: filter, text: text, palette: palette)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { entry in
                    TrainListRow(entry: entry, line: line, text: text, palette: palette)
                        .padding(.horizontal, Spacing[4])
                    if entry.id != shown.last?.id || shown.count < entries.count {
                        Rectangle().fill(palette.separator).frame(height: 1 / displayScale)
                            .padding(.leading, Spacing[4])
                    }
                }
                if shown.count < entries.count {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { showsAll = true }
                    } label: {
                        Text(Localized.string("serviceStatus.trainList.showMore", entries.count - shown.count))
                            .font(.heebo(15, weight: .semibold))
                            .foregroundStyle(theme.colors.link)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                    .accessibilityIdentifier("line-trains-show-more")
                }
            }
            .statusCard(palette, padding: 0)
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("line-trains")
    }

    private func chips(
        _ kinds: [LineTrains.Kind], selected: LineTrains.Kind?, text: ServiceStatusText, palette: StatusPalette
    ) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                chip(
                    Localized.string("serviceStatus.trainList.all"), count: trains.entries.count, kind: nil,
                    isSelected: selected == nil, palette: palette)
                ForEach(kinds, id: \.self) { kind in
                    chip(
                        text.trainKindLabel(kind), count: trains.count(of: kind), kind: kind,
                        isSelected: selected == kind, palette: palette)
                }
            }
        }
        .scrollIndicators(.hidden)
        // A filter too long for the page runs off the edge of the screen instead of stopping short of it
        .scrollClipDisabled()
    }

    /// The chosen one is the strong one: everything in the page's ink, a kind as a wash of its colour with a border.
    /// The others are plain, the card's surface with a hairline around it.
    private func chip(_ label: String, count: Int, kind: LineTrains.Kind?, isSelected: Bool, palette: StatusPalette)
        -> some View
    {
        let level = kind?.level
        let ink: Color = isSelected && level == nil ? theme.colors.background.color : palette.text
        let fill: Color =
            if !isSelected {
                palette.card
            } else if let level {
                level.fill.color.opacity(ServiceStatusColors.washOpacity)
            } else {
                palette.text
            }
        return Button {
            withAnimation(.snappy(duration: 0.2)) {
                filter = kind
                showsAll = false
            }
        } label: {
            HStack(spacing: 6) {
                Text(label).font(.heebo(14, weight: isSelected ? .semibold : .medium))
                Text(verbatim: String(count)).font(.heebo(14)).monospacedDigit().opacity(0.75)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(fill, in: .capsule)
            .overlay {
                if !isSelected {
                    Capsule().strokeBorder(palette.separator, lineWidth: 1)
                } else if let level {
                    Capsule().strokeBorder(level.fill.color.opacity(0.65), lineWidth: 1.5)
                }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
        .accessibilityLabel("\(label), \(count)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("line-trains-filter-\(kind.map { "\($0)" } ?? "all")")
    }
}

extension LineTrains.Kind {
    /// The status level whose colours the kind takes
    var level: ServiceStatusLevel {
        switch self {
        case .partlyCancelled: .partSuspended
        case .cancelled: .severeDelays
        case .delayed: .minorDelays
        case .added: .goodService
        }
    }
}

/// A train on a list of them: its number on a tag, where it is heading, and under that one quiet line on what became of
/// it. Tapping a train with a change to its route opens the rest: when it leaves, the stations and a map of them.
struct TrainListRow: View {
    let entry: LineTrains.Entry
    var line: RailLine?
    let text: ServiceStatusText
    let palette: StatusPalette

    @State private var isOpen = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        let details = text.trainNote(entry, on: line).details
        let section = line.flatMap(entry.missedSection)
        let opens = !details.isEmpty || section != nil
        VStack(alignment: .leading, spacing: 0) {
            if opens {
                Button {
                    withAnimation(.snappy(duration: 0.25)) { isOpen.toggle() }
                } label: {
                    summary(opens: true)
                }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                .accessibilityValue(NativeStrings.string(isOpen ? "buses.expanded" : "buses.collapsed"))
            } else {
                summary(opens: false)
            }
            if isOpen, opens {
                VStack(alignment: .leading, spacing: Spacing[1]) {
                    ForEach(details, id: \.self) { detail in
                        Text(detail).font(.heebo(14)).foregroundStyle(palette.text)
                    }
                    if let line, let section {
                        DisruptionMap(lineId: line.id, section: section, kind: .skippedStops)
                            .padding(.top, Spacing[1])
                    }
                }
                .padding(.bottom, Spacing[4])
                .transition(.opacity)
            }
        }
        .multilineTextAlignment(.leading)
    }

    private func summary(opens: Bool) -> some View {
        HStack(spacing: Spacing[3]) {
            Text(verbatim: String(entry.train.trainNumber))
                .font(.heebo(14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(palette.text)
                .frame(minWidth: 44)
                .padding(.vertical, 3)
                .padding(.horizontal, 4)
                .background(palette.chip, in: .rect(cornerRadius: 6, style: .continuous))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            VStack(alignment: .leading, spacing: 1) {
                Text(text.trainHeading(entry))
                    .font(.heebo(16, weight: .medium))
                    .foregroundStyle(palette.text)
                Text(text.trainSummary(entry, on: line))
                    .font(.heebo(14))
                    .monospacedDigit()
                    .foregroundStyle(entry.kind == .cancelled ? theme.colors.error.color : palette.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
        }
        .padding(.vertical, 11)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.trainDescription(entry, on: line))
        .accessibilityIdentifier("line-train-\(entry.train.trainNumber)")
    }
}

#if DEBUG
#Preview("Line trains") {
    ScrollView {
        LineTrainList(trains: StatusFixtures.busyLine.trainList, line: RailLines.line("6"))
            .padding(Spacing[4])
    }
    .appLanguage(.hebrew)
}
#endif
