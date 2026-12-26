import BetterRailKit
import BetterRailUI
import SwiftUI

/// The line page's trains that aren't running as scheduled, as one list: by the way they head and then in the order
/// they leave, under a heading that says how many they are, with a filter by what became of them when the list is
/// long. On a day of many changes a card per kind made the rider read the page four times over to find one train. A
/// row is a line of a departure board: the time, right beside it what became of the train after a dot in the colour of
/// how bad that is, and under that the train's number, quieter.
struct LineTrainList: View {
    let trains: LineTrains
    var line: RailLine?

    @State private var filter: LineTrains.Kind?
    /// The ways whose list was opened in full, by the station they head towards
    @State private var opened: Set<String> = []
    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.displayScale) private var displayScale

    /// A list this short is read faster than a filter over it
    private static let maxTrainsUnfiltered = 8
    /// The rows a way opens with when its list is long: more when it is the only way, as the other isn't waiting
    /// under it
    private static let maxTrainsOneWay = 8
    private static let maxTrainsEachWay = 4
    /// A way that is only this many rows longer is shown whole: a button isn't worth the two rows it hides
    private static let maxTrainsSlack = 2

    var body: some View {
        let palette = StatusPalette(theme: theme, density: .full)
        let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
        let kinds = trains.kinds
        let isFiltered = kinds.count > 1 && trains.entries.count > Self.maxTrainsUnfiltered
        // A kind the last refresh emptied is no filter
        let filter = filter.flatMap { isFiltered && kinds.contains($0) ? $0 : nil }
        let directions = LineTrains.directions(of: trains.entries(of: filter), on: line, among: trains.entries)
        let limit = directions.count == 1 ? Self.maxTrainsOneWay : Self.maxTrainsEachWay
        VStack(alignment: .leading, spacing: Spacing[3]) {
            StatusSectionTitle(text: text.trainListTitle(trains), size: 20)
            if isFiltered {
                chips(kinds, selected: filter, text: text, palette: palette)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let stretch = trains.stretch, filter == nil || filter == .partlyCancelled {
                    Text(text.stretchSummary(stretch))
                        .font(.heebo(15, weight: .medium))
                        .foregroundStyle(palette.text)
                        .padding(.horizontal, Spacing[3])
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.inset, in: .rect(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 10)
                        .padding(.vertical, Spacing[1])
                }
                ForEach(directions) { direction in
                    if direction.id != directions.first?.id {
                        Rectangle().fill(palette.separator).frame(height: 1).padding(.top, 6)
                    }
                    self.direction(
                        direction, limit: opened.contains(direction.id) ? nil : limit, text: text, palette: palette)
                }
            }
            .padding(.vertical, 6)
            .statusCard(palette, padding: 0)
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("line-trains")
    }

    /// The trains heading one way, under where that is; a long list opens with its first rows and a button for the rest
    @ViewBuilder
    private func direction(
        _ direction: LineTrains.Direction, limit: Int?, text: ServiceStatusText, palette: StatusPalette
    ) -> some View {
        let entries = direction.entries
        let shown = limit.map { entries.count <= $0 + Self.maxTrainsSlack ? entries : Array(entries.prefix($0)) } ?? entries
        Text(text.trainDirection(direction.towardsStationId))
            .font(.heebo(15, weight: .bold))
            .foregroundStyle(palette.text)
            .padding(.horizontal, Spacing[4])
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
        ForEach(shown) { entry in
            TrainListRow(
                entry: entry, line: line, text: text, palette: palette,
                // Only a train that ends short of where the others head says where
                showsHeading: entry.train.destinationStationId != direction.towardsStationId
            )
            .padding(.vertical, 10)
            .padding(.horizontal, Spacing[4])
            if entry.id != shown.last?.id || shown.count < entries.count {
                Rectangle().fill(palette.separator).frame(height: 1 / displayScale).padding(.horizontal, Spacing[4])
            }
        }
        if shown.count < entries.count {
            Button {
                withAnimation(.snappy(duration: 0.2)) { _ = opened.insert(direction.id) }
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
    /// The others are plain, the card's surface with a hairline around it. A kind carries the dot its rows carry.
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
                opened = []
            }
        } label: {
            HStack(spacing: 6) {
                if let level {
                    Circle().fill(level.fill.color).frame(width: TrainListRow.dotSize, height: TrainListRow.dotSize)
                }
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

/// A train on a list of them: when it leaves, beside the time what became of it (what a train that runs part of its
/// route does instead, how late it is, or that it is cancelled), and under that its number. The news is in the page's
/// ink after a dot in the colour of how bad it is: as coloured text, three colours down a long list were hard on the
/// eye. On a list that isn't under the way its trains head, where it is heading comes first.
struct TrainListRow: View {
    let entry: LineTrains.Entry
    var line: RailLine?
    let text: ServiceStatusText
    let palette: StatusPalette
    var showsHeading = true

    /// The dot that says how bad a piece of news is
    static let dotSize: CGFloat = 7

    var body: some View {
        let note = text.trainNote(entry, on: line)
        let isCancelled = entry.kind == .cancelled
        HStack(alignment: .firstTextBaseline, spacing: Spacing[3]) {
            Text(text.trainTime(entry))
                .font(.heebo(17, weight: .semibold))
                .monospacedDigit()
                .strikethrough(isCancelled)
                .foregroundStyle(isCancelled ? palette.secondary : palette.text)
                .frame(minWidth: 50, alignment: .leading)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)

            VStack(alignment: .leading, spacing: 2) {
                if showsHeading {
                    Text(text.trainHeading(entry))
                        .font(.heebo(15, weight: .semibold))
                        .foregroundStyle(isCancelled ? palette.secondary : palette.text)
                }
                ForEach(note.news, id: \.self) { news in
                    self.news(news, level: entry.kind.level, size: 15)
                }
                if let detail = note.detail {
                    Text(detail).font(.heebo(13)).foregroundStyle(palette.secondary)
                }
                if isCancelled {
                    news(Localized.string("serviceStatus.cancelled"), level: .severeDelays, size: 15)
                } else if let late = text.trainLateness(entry) {
                    let isSevere = entry.train.delayMinutes >= ServiceStatusLevel.severeDelayMinutes
                    // Under a change to the train's route it is the lesser news, and smaller
                    news(late, level: isSevere ? .severeDelays : .minorDelays, size: note.news.isEmpty ? 15 : 13)
                }
                Text(text.trainNumber(entry)).font(.heebo(13)).monospacedDigit().foregroundStyle(palette.secondary)
                if let replacement = note.replacement {
                    Text(replacement).font(.heebo(13)).foregroundStyle(palette.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.trainDescription(entry, on: line))
        .accessibilityIdentifier("line-train-\(entry.train.trainNumber)")
    }

    /// A piece of news about the train: a dot in the colour of how bad it is, level with the first line, and the news
    /// in the page's ink
    private func news(_ news: String, level: ServiceStatusLevel, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(level.fill.color)
                .frame(width: Self.dotSize, height: Self.dotSize)
                // Its middle at the middle of the letters, which stand some 0.7 of the type's size over the baseline
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + (size * 0.7 - Self.dotSize) / 2 }
            Text(news).font(.heebo(size, weight: .semibold)).monospacedDigit().foregroundStyle(palette.text)
        }
    }
}

#if DEBUG
#Preview("Line trains") {
    ScrollView {
        LineTrainList(trains: StatusFixtures.busyLine.trainList(on: RailLines.line("1")), line: RailLines.line("1"))
            .padding(Spacing[4])
    }
    .appLanguage(.hebrew)
}
#endif
