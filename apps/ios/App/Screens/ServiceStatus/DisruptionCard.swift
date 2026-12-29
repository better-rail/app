import BetterRailKit
import BetterRailUI
import SwiftUI

/// `components/disruption-card.tsx`: one thing wrong on a line, as a notice in its level's colour laid out to be scanned:
/// what in a few words, where in large type, why and until when on one quiet line, a picture of where on the map, then
/// the ways around it and the trains it concerns as two inset blocks. The compact cut, plain on its card, keeps the title and one line on it, and the ways around it when asked.
struct DisruptionCard: View {
    /// A row of the one card several disruptions share (`DisruptionCards`): plain, with colour in its title alone, and
    /// without its source, which the card gives for all of them
    var inGroup = false
    let disruption: Disruption
    /// The line it is on: with it, a picture of where on the map, when the disruption names a stretch
    var lineId: String?
    var density = StatusDensity.full
    /// The compact cut's ways around the disruption (a line's card has them, a station's doesn't)
    var showsAlternatives = true
    /// The trains it concerns. The line's page lists the trains of all its disruptions together, under the cards.
    var showsTrains = true
    /// Whether to embed a map in the card. The line's page already shows the line on Apple Maps at the top.
    var showsMap = true
    /// Opens the page of a train whose route changed, on the line it was given: the whole card does, being about it
    var onSelectTrain: ((_ lineId: String, _ trainNumber: Int) -> Void)?

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection

    private static let maxTrainsShown = 12

    private var text: ServiceStatusText {
        ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
    }

    private var line: RailLine? { lineId.flatMap(RailLines.line) }

    /// Its trains have a page to open. The other kinds' have nothing to add to their rows.
    private var opensTrains: Bool { onSelectTrain != nil && lineId != nil && disruption.isPartlyCancelled }

    /// What a row opens when the card is about several of them
    private var rowAction: ((Int) -> Void)? {
        guard opensTrains, disruption.trains.count > 1 else { return nil }
        return { selectTrain($0) }
    }

    /// Opens the one train the card is about
    private var openTrain: (() -> Void)? {
        guard opensTrains, disruption.trains.count == 1, let train = disruption.trains.first else { return nil }
        return { selectTrain(train.trainNumber) }
    }

    private func selectTrain(_ trainNumber: Int) {
        if let lineId { onSelectTrain?(lineId, trainNumber) }
    }

    var body: some View {
        if let openTrain {
            Button(action: openTrain) { card.contentShape(.rect) }
                .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
                .accessibilityIdentifier("disruption-card")
        } else {
            card.accessibilityIdentifier("disruption-card")
        }
    }

    private var card: some View {
        let palette = StatusPalette(theme: theme, density: density)
        return Group {
            if inGroup {
                HStack(alignment: .firstTextBaseline, spacing: Spacing[2]) {
                    Image(systemName: disruption.kind.symbol)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(disruption.level.ink)
                        .frame(width: DisruptionCards.iconWidth)
                        .accessibilityHidden(true)
                    content(palette).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Spacing[4])
            } else {
                content(palette)
                    .statusCard(
                        palette, padding: density == .full ? Spacing[4] : Spacing[3],
                        tint: density == .full
                            ? disruption.level.fill.color.opacity(colorScheme == .dark ? 0.2 : 0.09) : .clear)
            }
        }
        .multilineTextAlignment(.leading)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private func content(_ palette: StatusPalette) -> some View {
        let text = text
        let title = text.disruptionTitle(disruption)
        let alternatives = disruption.alternatives ?? []
        return VStack(alignment: .leading, spacing: Spacing[1]) {
            HStack(alignment: .firstTextBaseline, spacing: density == .full ? 6 : Spacing[2]) {
                if density == .compact {
                    Circle().fill(disruption.level.fill).frame(width: 10, height: 10)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                } else if !inGroup {
                    Image(systemName: disruption.kind.symbol).font(.system(size: 14, weight: .bold))
                }
                Text(title).font(.heebo(15, weight: .bold))
            }
            .foregroundStyle(density == .full ? AnyShapeStyle(disruption.level.ink) : AnyShapeStyle(palette.text))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(text.levelLabel(disruption.level))")

            if density == .full {
                fullBody(text: text, palette: palette, alternatives: alternatives)
            } else {
                if let summary = text.disruptionSummary(disruption, on: line) ?? trainsTitle {
                    Text(summary)
                        .font(.heebo(14))
                        .foregroundStyle(palette.text)
                        .lineLimit(2)
                }
                if let until = text.disruptionUntil(disruption) {
                    Text(until).font(.heebo(13)).foregroundStyle(palette.secondary)
                }
                if showsAlternatives, !alternatives.isEmpty {
                    alternativesBlock(alternatives, text: text, palette: palette)
                }
            }
        }
    }

    @ViewBuilder
    private func fullBody(text: ServiceStatusText, palette: StatusPalette, alternatives: [TravelAlternative])
        -> some View
    {
        if let summary = text.disruptionSummary(disruption, on: line) {
            if let section = disruption.section, disruption.kind != .skippedStops {
                stretch(from: text.stationName(section.fromStationId), to: text.stationName(section.toStationId))
                    .foregroundStyle(palette.text)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(summary)
            } else {
                Text(summary).font(.heebo(inGroup ? 16 : 17, weight: .semibold)).foregroundStyle(palette.text)
            }
        }
        let why = [text.disruptionReason(disruption), meta].compactMap(\.self).joined(separator: " · ")
        if !why.isEmpty {
            // The grey of quiet text is too faint on the notice's colour
            Text(why).font(.heebo(14)).foregroundStyle(palette.text.opacity(0.65))
        }
        // A partly cancelled train's stretch is in words on its row, and other trains run it
        if showsMap, let lineId, let section = disruption.section, !disruption.isPartlyCancelled {
            DisruptionMap(lineId: lineId, section: section, kind: disruption.kind)
                .padding(.top, Spacing[2])
        }
        if !alternatives.isEmpty {
            alternativesBlock(alternatives, text: text, palette: palette)
        }
        if showsTrains, let trainsTitle {
            VStack(alignment: .leading, spacing: Spacing[3]) {
                blockTitle(trainsTitle, palette: palette)
                ForEach(Array(disruption.trains.prefix(Self.maxTrainsShown).enumerated()), id: \.offset) { _, train in
                    TrainListRow(
                        entry: LineTrains.Entry(train: train, in: disruption), line: line, text: text, palette: palette,
                        onSelect: rowAction, showsDisclosure: openTrain != nil)
                }
                if disruption.trains.count > Self.maxTrainsShown {
                    Text(verbatim: "+\(disruption.trains.count - Self.maxTrainsShown)")
                        .font(.heebo(14))
                        .foregroundStyle(palette.secondary)
                }
            }
            .block(palette, onNotice: density == .full && !inGroup)
        }
        if let link = disruption.link.flatMap(URL.init(string:)) {
            Button {
                openURL(link)
            } label: {
                Text(Localized.string("serviceStatus.moreInfo"))
                    .font(.heebo(14, weight: .semibold))
                    .foregroundStyle(theme.colors.link)
                    .padding(.vertical, Spacing[2])
                    .contentShape(.rect)
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            .accessibilityAddTraits(.isLink)
            .accessibilityIdentifier("disruption-link")
        }
    }

    /// The two ends of the stretch, with an arrow either way between them: on one line, a little smaller if that is what
    /// it takes, else one over the other beside the arrow, never with the arrow left at the end of a line
    private func stretch(from: String, to: String) -> some View {
        let large: CGFloat = inGroup ? 16 : 19
        return ViewThatFits(in: .horizontal) {
            stretchLine(from: from, to: to, size: large)
            if !inGroup { stretchLine(from: from, to: to, size: 17) }
            HStack(spacing: Spacing[2]) {
                Image(systemName: "arrow.up.and.down")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(disruption.level.ink)
                VStack(alignment: .leading, spacing: 1) {
                    Text(from)
                    Text(to)
                }
                .font(.heebo(inGroup ? 16 : 17, weight: inGroup ? .semibold : .bold))
            }
        }
    }

    private func stretchLine(from: String, to: String, size: CGFloat) -> some View {
        // In the text, to keep to its middle at any size
        let arrow = Text(Image(systemName: "arrow.left.and.right"))
            .font(.heebo(size * 0.74, weight: .bold))
            .baselineOffset(size * 0.08)
            .foregroundStyle(disruption.level.ink)
        // The names are set apart from the text around them, which has no letters of its own to say which way it runs
        let text =
            layoutDirection == .rightToLeft
            ? Text("\u{200F}\(from)  \(arrow)  \(to)") : Text("\u{200E}\(from)  \(arrow)  \(to)")
        return text.font(.heebo(size, weight: inGroup ? .semibold : .bold)).lineLimit(1)
    }

    /// Where it came from and until when, as one line: "Until Mon 19 Oct 16:39 · Announced by Israel Railways"
    private var meta: String? {
        let parts = [text.disruptionUntil(disruption), inGroup ? nil : disruption.sourceText].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var trainsTitle: String? {
        switch disruption.trains.count {
        case 0: nil
        case 1: Localized.string("serviceStatus.affectedTrain")
        default: Localized.string("serviceStatus.affectedTrains", disruption.trains.count)
        }
    }

    private func blockTitle(_ title: String, palette: StatusPalette) -> some View {
        Text(title).font(.heebo(14, weight: .semibold)).foregroundStyle(palette.secondary)
    }

    /// The ways around the disruption: an icon for each one's kind, the kind in bold with a green "free" when it
    /// costs nothing, and what Israel Railways said about it underneath
    private func alternativesBlock(_ alternatives: [TravelAlternative], text: ServiceStatusText, palette: StatusPalette)
        -> some View
    {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            blockTitle(Localized.string("serviceStatus.alternatives"), palette: palette)
            ForEach(Array(alternatives.enumerated()), id: \.offset) { _, alternative in
                HStack(alignment: .top, spacing: Spacing[3]) {
                    let isRail = alternative.mode == .train || alternative.mode == .lightRail
                    Circle()
                        .fill(Color(red: 10 / 255, green: 132 / 255, blue: 1).opacity(0.14))
                        .frame(width: 32, height: 32)
                        .overlay {
                            Image(systemName: isRail ? "tram.fill" : "bus.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(Color.blue)
                        }
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        WrappingRow(spacing: 6) {
                            Text(Localized.string("serviceStatus.modes.\(alternative.mode.rawValue)"))
                                .font(.heebo(14, weight: .semibold))
                                .foregroundStyle(palette.text)
                            if alternative.free {
                                Text(Localized.string("serviceStatus.free"))
                                    .font(.heebo(14, weight: .semibold))
                                    .foregroundStyle(ServiceStatusLevel.goodService.ink)
                            }
                        }
                        let description = text.alternativeDescription(alternative)
                        if !description.isEmpty {
                            Text(description).font(.heebo(14)).foregroundStyle(palette.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .block(palette, onNotice: density == .full && !inGroup)
    }
}

/// Everything wrong on a line or at a station: a lone disruption as a notice in its colour, several as the rows of one
/// plain card, where a notice each would be a stack of colours shouting over one another
struct DisruptionCards: View {
    let disruptions: [Disruption]
    let lineId: (Disruption) -> String?
    var showsTrains = true
    var showsMap = true
    var onSelectTrain: ((_ lineId: String, _ trainNumber: Int) -> Void)?

    @Environment(\.appTheme) private var theme

    fileprivate static let iconWidth: CGFloat = 20

    var body: some View {
        if disruptions.count == 1, let disruption = disruptions.first {
            card(disruption)
        } else {
            VStack(alignment: .leading, spacing: Spacing[2]) {
                VStack(spacing: 0) {
                    ForEach(disruptions) { disruption in
                        if disruption.id != disruptions.first?.id {
                            Rectangle()
                                .fill(theme.colors.separator)
                                .frame(height: 1 / 3)
                                .padding(.leading, Spacing[4] + Self.iconWidth + Spacing[2])
                        }
                        card(disruption, inGroup: true)
                    }
                }
                .statusCard(StatusPalette(theme: theme, density: .full), padding: 0)
                if !sources.isEmpty {
                    Text(sources.joined(separator: " · "))
                        .font(.heebo(13))
                        .foregroundStyle(theme.colors.label)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, Spacing[4])
                }
            }
        }
    }

    private func card(_ disruption: Disruption, inGroup: Bool = false) -> some View {
        DisruptionCard(
            inGroup: inGroup, disruption: disruption, lineId: lineId(disruption), showsTrains: showsTrains,
            showsMap: showsMap, onSelectTrain: onSelectTrain)
    }

    /// Where they came from, each source once
    private var sources: [String] {
        disruptions.compactMap(\.sourceText).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

extension Disruption {
    @MainActor fileprivate var sourceText: String? {
        switch source {
        case .announcement: Localized.string("serviceStatus.announced")
        case .timetable: Localized.string("serviceStatus.fromTimetable")
        default: nil
        }
    }
}

extension View {
    /// A block set into a disruption's card
    /// - Parameter onNotice: the card is in its level's colour, where the page's grey would be mud
    fileprivate func block(_ palette: StatusPalette, onNotice: Bool) -> some View {
        self
            .padding(Spacing[3])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(onNotice ? palette.card : palette.inset, in: .rect(cornerRadius: 10, style: .continuous))
            .padding(.top, Spacing[2])
    }
}

extension DisruptionKind {
    /// No train runs on the stretch, which the map draws dotted
    var closesTheLine: Bool { self == .suspension || self == .curtailment }

    fileprivate var symbol: String {
        switch self {
        case .suspension, .curtailment: "nosign"
        case .delays: "clock.fill"
        case .extraTrains: "plus.circle.fill"
        case .cancellations, .skippedStops, .other: "exclamationmark.triangle.fill"
        }
    }
}

#if DEBUG
#Preview("Disruptions") {
    ScrollView {
        VStack(spacing: Spacing[4]) {
            ForEach(StatusFixtures.snapshot.disruptedLines, id: \.lineId) { line in
                ForEach(line.disruptions, id: \.id) { DisruptionCard(disruption: $0, lineId: line.lineId) }
            }
        }
        .padding(Spacing[4])
    }
    .appLanguage(.english)
}

#Preview("Disruptions, compact") {
    VStack(spacing: Spacing[3]) {
        ForEach(StatusFixtures.snapshot.disruptedLines, id: \.lineId) { line in
            ForEach(line.disruptions, id: \.id) { DisruptionCard(disruption: $0, density: .compact) }
        }
    }
    .padding(Spacing[4])
    .frame(width: 290)
    .background(.regularMaterial)
    .appLanguage(.hebrew)
}
#endif
