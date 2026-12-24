import BetterRailKit
import BetterRailUI
import SwiftUI

/// `components/disruption-card.tsx`: one thing wrong on a line, laid out to be scanned: what and where, why and until
/// when on one quiet line, a picture of where on the map, then the ways around it and the trains it concerns as two
/// inset blocks. The compact cut keeps the title and one line on it, and the ways around it when asked.
struct DisruptionCard: View {
    let disruption: Disruption
    /// The line it is on: with it, a picture of where on the map, when the disruption names a stretch
    var lineId: String?
    var density = StatusDensity.full
    /// The compact cut's ways around the disruption (a line's card has them, a station's doesn't)
    var showsAlternatives = true

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.openURL) private var openURL

    private static let maxTrainsShown = 12

    private var text: ServiceStatusText {
        ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
    }

    var body: some View {
        let palette = StatusPalette(theme: theme, density: density)
        let text = text
        let title = text.disruptionTitle(disruption)
        let alternatives = disruption.alternatives ?? []
        VStack(alignment: .leading, spacing: Spacing[1]) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing[2]) {
                Circle().fill(disruption.level.fill).frame(width: 10, height: 10)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(title)
                    .font(.heebo(density == .full ? 17 : 15, weight: .bold))
                    .foregroundStyle(palette.text)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(text.levelLabel(disruption.level))")

            if density == .full {
                fullBody(text: text, palette: palette, alternatives: alternatives)
            } else {
                if let summary = text.disruptionSummary(disruption) ?? trainsTitle {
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
        .multilineTextAlignment(.leading)
        .statusCard(palette, padding: density == .full ? Spacing[4] : Spacing[3])
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityIdentifier("disruption-card")
    }

    @ViewBuilder
    private func fullBody(text: ServiceStatusText, palette: StatusPalette, alternatives: [TravelAlternative])
        -> some View
    {
        if let summary = text.disruptionSummary(disruption) {
            Text(summary).font(.heebo(15)).foregroundStyle(palette.text)
        }
        if let reason = text.disruptionReason(disruption) {
            Text(reason).font(.heebo(14)).foregroundStyle(palette.secondary)
        }
        if let meta {
            Text(meta).font(.heebo(14)).foregroundStyle(palette.secondary)
        }
        // A partly cancelled train's stretch is in words on its row, and other trains run it
        if let lineId, let section = disruption.section, !disruption.isPartlyCancelled {
            DisruptionMap(lineId: lineId, section: section, isClosure: disruption.kind.closesTheLine)
                .padding(.top, Spacing[2])
        }
        if !alternatives.isEmpty {
            alternativesBlock(alternatives, text: text, palette: palette)
        }
        if let trainsTitle {
            VStack(alignment: .leading, spacing: Spacing[2]) {
                blockTitle(trainsTitle, palette: palette)
                ForEach(Array(disruption.trains.prefix(Self.maxTrainsShown).enumerated()), id: \.offset) { _, train in
                    trainRow(train, text: text, palette: palette)
                }
                if disruption.trains.count > Self.maxTrainsShown {
                    Text(verbatim: "+\(disruption.trains.count - Self.maxTrainsShown)")
                        .font(.heebo(14))
                        .foregroundStyle(palette.secondary)
                }
            }
            .block(palette)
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

    /// Where it came from and until when, as one line: "Until Mon 19 Oct 16:39 · Announced by Israel Railways"
    private var meta: String? {
        let source: String? =
            switch disruption.source {
            case .announcement: Localized.string("serviceStatus.announced")
            case .timetable: Localized.string("serviceStatus.fromTimetable")
            default: nil
            }
        let parts = [text.disruptionUntil(disruption), source].compactMap(\.self)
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
        .block(palette)
    }

    /// A train by its number on a tag, where it is heading, and under that what has become of it
    private func trainRow(_ train: AffectedTrain, text: ServiceStatusText, palette: StatusPalette) -> some View {
        let details = text.trainDetails(train, of: disruption)
        let isCancelled = train.status == .cancelled && !disruption.isPartlyCancelled
        return HStack(alignment: .top, spacing: Spacing[3]) {
            Text(verbatim: String(train.trainNumber))
                .font(.heebo(14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(palette.text)
                .frame(minWidth: 44)
                .padding(.vertical, 2)
                .padding(.horizontal, 4)
                .background(palette.chip, in: .rect(cornerRadius: 6, style: .continuous))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            VStack(alignment: .leading, spacing: disruption.isPartlyCancelled ? 4 : 0) {
                Text(text.stationName(train.destinationStationId))
                    .font(.heebo(15, weight: .medium))
                    .foregroundStyle(palette.text)
                ForEach(Array(details.enumerated()), id: \.offset) { index, detail in
                    // Where a partly cancelled train doesn't run is the news
                    let isNews = disruption.isPartlyCancelled && index == 1
                    Text(detail)
                        .font(.heebo(14, weight: isNews ? .medium : .regular))
                        .foregroundStyle(isCancelled ? theme.colors.error.color : isNews ? palette.text : palette.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(Localized.string("serviceStatus.trainNumber", train.trainNumber)), "
                + "\(text.stationName(train.destinationStationId)), \(details.joined(separator: ", "))")
    }
}

extension View {
    /// A block set into a disruption's card
    fileprivate func block(_ palette: StatusPalette) -> some View {
        self
            .padding(Spacing[3])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.inset, in: .rect(cornerRadius: 10, style: .continuous))
            .padding(.top, Spacing[2])
    }
}

extension DisruptionKind {
    /// No train runs on the stretch, which the map draws dotted
    var closesTheLine: Bool { self == .suspension || self == .curtailment }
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
