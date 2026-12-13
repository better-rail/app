import BetterRailKit
import BetterRailUI
import SwiftUI

/// `disruption-card.tsx`: one thing wrong on a line, laid out to be scanned: what and where, why and until when on one
/// quiet line, a picture of where on the map, then the ways around it and the trains it concerns as two inset blocks.
struct DisruptionCard: View {
    let disruption: Disruption
    /// The line it's on: with it, a picture of where on the map, when the disruption names a stretch
    var lineId: String?

    @Environment(\.appTheme) private var theme

    static let maxTrainsShown = 12

    var body: some View {
        let alternatives = disruption.alternatives ?? []
        let trains = Array(disruption.trains.prefix(Self.maxTrainsShown))
        VStack(alignment: .leading, spacing: Spacing[1]) {
            HStack(spacing: Spacing[2]) {
                Circle().fill(StatusColors.fill(disruption.level)).frame(width: 10, height: 10)
                Text(StatusText.disruptionTitle(disruption)).font(.heebo(17, weight: .bold))
                    .foregroundStyle(theme.colors.text)
            }
            .padding(.bottom, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                Text(verbatim: "\(StatusText.disruptionTitle(disruption)), \(StatusText.levelLabel(disruption.level))"))

            if let summary = StatusText.disruptionSummary(disruption) {
                Text(summary).font(.heebo(15)).foregroundStyle(theme.colors.text)
            }
            if let reason = disruption.reason.map(StatusText.localizedText) {
                Text(reason).font(.heebo(14)).foregroundStyle(theme.colors.label)
            }
            if !meta.isEmpty {
                Text(meta).font(.heebo(14)).foregroundStyle(theme.colors.label)
            }

            if let lineId { DisruptionMap(lineId: lineId, disruption: disruption) }

            if !alternatives.isEmpty {
                block(title: Localized.string("serviceStatus.alternatives")) {
                    ForEach(Array(alternatives.enumerated()), id: \.offset) { AlternativeRow(alternative: $0.element) }
                }
            }

            if !trains.isEmpty {
                block(
                    title: disruption.trains.count == 1
                        ? Localized.string("serviceStatus.affectedTrain")
                        : Localized.string("serviceStatus.affectedTrains", disruption.trains.count)
                ) {
                    ForEach(trains, id: \.self) { TrainRow(train: $0) }
                    if disruption.trains.count > trains.count {
                        Text(verbatim: "+\(disruption.trains.count - trains.count)").font(.heebo(14))
                            .foregroundStyle(theme.colors.label)
                    }
                }
            }

            if let link = disruption.link {
                Button { InAppBrowser.open(link) } label: {
                    Text(Localized.string("serviceStatus.moreInfo")).font(.heebo(14, weight: .semibold))
                        .foregroundStyle(theme.colors.link)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
                .padding(.top, Spacing[2])
                .accessibilityIdentifier("disruption-link")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing[4])
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("disruption-\(disruption.id)")
    }

    /// Where it came from and until when, as one line: "Until Mon 19 Oct 16:39 · Announced by Israel Railways"
    private var meta: String {
        let source: String? =
            switch disruption.source {
            case .announcement: Localized.string("serviceStatus.announced")
            case .timetable: Localized.string("serviceStatus.fromTimetable")
            default: nil
            }
        return [StatusText.disruptionUntil(disruption), source].compactMap(\.self).joined(separator: " · ")
    }

    /// The alternatives and the trains each stand on a block of their own, in the screen's grey against the card
    private func block(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing[2]) {
            Text(title).font(.heebo(14, weight: .semibold)).foregroundStyle(theme.colors.label)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing[3])
        .background(theme.colors.background, in: .rect(cornerRadius: 10, style: .continuous))
        .padding(.top, Spacing[2])
    }
}

/// One way around the disruption: an icon for its kind, the kind in bold with a green "free" tag when it costs nothing,
/// and what Israel Railways said about it underneath
private struct AlternativeRow: View {
    let alternative: TravelAlternative
    @Environment(\.appTheme) private var theme

    var body: some View {
        let isRail = alternative.mode == .train || alternative.mode == .lightRail
        HStack(alignment: .top, spacing: Spacing[2]) {
            Image(systemName: isRail ? "tram.fill" : "bus.fill")
                .font(.system(size: 15))
                .foregroundStyle(Color.blue)
                .frame(width: 32, height: 32)
                .background(Color.blue.opacity(0.14), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing[2]) {
                    Text(Localized.string("serviceStatus.modes.\(alternative.mode.rawValue)"))
                        .font(.heebo(14, weight: .semibold))
                    if alternative.free {
                        Text(Localized.string("serviceStatus.free")).font(.heebo(14, weight: .semibold))
                            .foregroundStyle(StatusColors.ink(.goodService))
                    }
                }
                Text(StatusText.localizedText(alternative.description)).font(.heebo(14))
                    .foregroundStyle(theme.colors.label)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A train by its number on a tag, where it's heading, and under that what has become of it
private struct TrainRow: View {
    let train: AffectedTrain
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: Spacing[2]) {
            Text(verbatim: "\(train.trainNumber)")
                .font(.heebo(14, weight: .bold).monospacedDigit())
                .dynamicTypeSize(...DynamicTypeSize.large)
                .frame(minWidth: 44)
                .padding(.horizontal, Spacing[1])
                .padding(.vertical, 2)
                .background(theme.colors.inputPlaceholderBackground, in: .rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 1) {
                Text(StatusText.stationName(train.destinationStationId)).font(.heebo(14, weight: .medium))
                Text(StatusText.trainConsequence(train)).font(.heebo(14))
                    .foregroundStyle(train.status == .cancelled ? theme.colors.error : theme.colors.label)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// `disruption-map.tsx`: where the disruption is, as a still picture of the network map framed on the stretch it
/// names. Nothing when the disruption names no stretch, or the line isn't on the map.
struct DisruptionMap: View {
    let lineId: String
    let disruption: Disruption

    /// The picture's height bounds: a short stretch still gets its names, a long one stays a picture on a card
    static let heightRange: ClosedRange<CGFloat> = 170...560

    /// The big cities an arrow off the picture names, by their stations
    private static let cityStations: [String: String] = [
        "3600": "telAviv", "3700": "telAviv", "4600": "telAviv", "4900": "telAviv", "2100": "haifa", "2200": "haifa",
        "2300": "haifa", "680": "jerusalem", "7300": "beerSheva", "7320": "beerSheva",
    ]
    /// End stations of the network an arrow names by their own name: Nahariya, Karmiel, Ashkelon
    private static let endStations: Set<String> = ["1600", "1840", "5900"]

    @State private var width: CGFloat = 0
    @Environment(\.appTheme) private var theme

    var body: some View {
        if let line = RailLines.bundled[lineId], let section = disruption.section {
            let dayType = RailLines.bundled.dayType(forLine: line.id)
            let height = RailMapView.sectionHeight(
                dayType: dayType, lineId: line.id, section: section, width: width, range: Self.heightRange)
            ZStack {
                // Drawn once the width is known, so the stretch is framed at the height made for it
                if width > 0 {
                    // Only this disruption is drawn: the map gets a status with this line, and this alone on it
                    RailMapView(
                        status: [RailMapView.LineDisruptions(lineId: line.id, disruptions: [disruption])],
                        dayType: dayType, selectedLineId: line.id, focusSection: section,
                        sectionExitLabel: Self.exitLabel, interactive: false)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(theme.colors.background)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .padding(.top, Spacing[2])
            .accessibilityHidden(true)
            .accessibilityIdentifier("disruption-map-\(disruption.id)")
        }
    }

    /// Where the line goes past the picture: the nearest big city or end station along it, else where the line ends.
    /// A city already in the picture is passed over, so a stretch in Haifa points beyond Haifa (`exitLabel`).
    static func exitLabel(beyond: [String], framed: [String]) -> String? {
        let framedCities = Set(framed.compactMap { cityStations[$0] })
        for id in beyond {
            if let city = cityStations[id], !framedCities.contains(city) {
                return Localized.string("serviceStatus.cities.\(city)")
            }
            if endStations.contains(id) { return StatusText.stationName(id) }
        }
        return beyond.last.map(StatusText.stationName)
    }
}

#Preview("Disruptions") {
    ScrollView {
        VStack(spacing: 16) {
            ForEach(SimulatedServiceStatus.snapshot().lines.flatMap(\.disruptions), id: \.self) {
                DisruptionCard(disruption: $0, lineId: "1")
            }
        }
        .padding()
    }
    .modifier(ServiceStatusBackground())
    .appLanguage(.hebrew)
}
