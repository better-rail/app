import BetterRailKit
import BetterRailUI
import SwiftUI

/// The line page's trains that aren't running as scheduled: one crisp row per train (number badge, destination, and
/// trailing status), with a filter by kind and a "Show more" fold when the list is long. A train whose route changed
/// opens its own detail page on tap; a cancelled one says when and where it was due to leave, and delayed and extra
/// trains stay on one line.
struct LineTrainList: View {
    let trains: LineTrains
    var line: RailLine?
    /// Shown when notice cards sit above the list so the trains have a clear section heading
    var showsHeading = false
    var onSelectTrain: ((Int) -> Void)?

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
        let entries = filter == nil ? trains.displayEntries : trains.entries(of: filter)
        let shown =
            showsAll || entries.count <= Self.maxTrains + Self.maxTrainsSlack
            ? entries : Array(entries.prefix(Self.maxTrains))
        VStack(alignment: .leading, spacing: Spacing[3]) {
            if showsHeading {
                StatusSectionTitle(text: text.trainListTitle(trains), size: 20)
            }
            if isFiltered {
                chips(kinds, selected: filter, text: text, palette: palette)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { entry in
                    if entry.id != shown.first?.id {
                        Rectangle()
                            .fill(theme.colors.text.color.opacity(0.12))
                            .frame(height: 1 / displayScale)
                    }
                    TrainListRow(
                        entry: entry, line: line, text: text, palette: palette,
                        onSelect: entry.kind == .partlyCancelled ? onSelectTrain : nil)
                }
                if shown.count < entries.count {
                    Rectangle()
                        .fill(theme.colors.text.color.opacity(0.12))
                        .frame(height: 1 / displayScale)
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

/// One affected train row: its number badge, its destination, and its short status on the trailing edge. Tapping a
/// route-change train on the line page navigates to its dedicated detail page.
struct TrainListRow: View {
    let entry: LineTrains.Entry
    var line: RailLine?
    let text: ServiceStatusText
    let palette: StatusPalette
    var onSelect: ((Int) -> Void)?
    var showsDisclosure = false

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let onSelect {
            Button {
                onSelect(entry.train.trainNumber)
            } label: {
                rowContent(opens: true)
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text.trainDescription(entry, on: line))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("line-train-\(entry.train.trainNumber)")
        } else {
            rowContent(opens: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text.trainDescription(entry, on: line))
                .accessibilityIdentifier("line-train-\(entry.train.trainNumber)")
        }
    }

    private func rowContent(opens: Bool) -> some View {
        HStack(spacing: Spacing[3]) {
            Text(verbatim: String(entry.train.trainNumber))
                .font(.heebo(15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(palette.text)
                .frame(minWidth: 44)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .background(palette.chip, in: .rect(cornerRadius: 7, style: .continuous))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)

            VStack(alignment: .leading, spacing: 1) {
                Text(text.trainHeading(entry))
                    .font(.heebo(17, weight: .medium))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                if let detail = text.trainScheduled(entry)
                    ?? (!opens && entry.kind == .partlyCancelled ? text.trainSummary(entry, on: line) : nil)
                {
                    Text(detail)
                        .font(.heebo(14))
                        .monospacedDigit()
                        .foregroundStyle(palette.secondary)
                        .lineLimit(2)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: Spacing[2])

            if opens || entry.kind != .partlyCancelled {
                Text(text.trainRowStatus(entry))
                    .font(.heebo(16))
                    .monospacedDigit()
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
                    // Never cut short by a long station name beside it
                    .layoutPriority(2)
            }

            if opens || showsDisclosure {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondary)
            }
        }
        // Keeps a two-line detail off the separators
        .padding(.vertical, 6)
        .frame(minHeight: 54)
        .contentShape(.rect)
        .multilineTextAlignment(.leading)
    }

    private var statusColor: Color {
        switch entry.kind {
        case .cancelled: theme.colors.error.color
        case .added: ServiceStatusLevel.goodService.ink.color(for: colorScheme)
        case .partlyCancelled, .delayed: palette.secondary
        }
    }
}

#if DEBUG
#Preview("Line trains") {
    ScrollView {
        LineTrainList(trains: StatusFixtures.busyLine.trainList, line: RailLines.line("6"), onSelectTrain: { _ in })
            .padding(Spacing[4])
    }
    .appLanguage(.hebrew)
}
#endif
