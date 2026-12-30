import BetterRailKit
import BetterRailUI
import SwiftUI

/// A line’s live status and stations. Plain vertical content: the caller scrolls it and gives it its margins.
struct LinePanel: View {
    let lineId: String
    let density: StatusDensity
    let openStation: (String) -> Void
    let openTrain: (Int) -> Void

    @Environment(AppEnvironment.self) private var environment
    @State private var observedStatus = QueryState<ServiceStatusSnapshot>(isFetching: true)
    @State private var taps = 0

    init(
        lineId: String, density: StatusDensity, openStation: @escaping (String) -> Void,
        openTrain: @escaping (Int) -> Void = { _ in }
    ) {
        // A line the railway has since replaced opens the line that took over
        self.lineId = RailLines.lineInForce(lineId)?.id ?? lineId
        self.density = density
        self.openStation = openStation
        self.openTrain = openTrain
    }

    var body: some View {
        LineContent(
            lineId: lineId, state: state,
            // The timetable the line's stations are listed from: today's, unless the line doesn't run today
            dayType: DayType.forLine(lineId), density: density,
            onSelectStation: select,
            onSelectTrain: selectTrain,
            onRetry: { Task { await environment.refetchServiceStatus() } }
        )
        // A newer catalogue of lines and stations is a new picture
        .id(environment.catalogueRevision)
        .haptic(.impactLight, trigger: taps)
        .task {
            for await state in await environment.observeServiceStatus() { observedStatus = state }
        }
    }

    private var status: QueryState<ServiceStatusSnapshot> { observedStatus.bridged(by: environment.cachedServiceStatus) }

    private var state: LineContent.LoadState {
        if let snapshot = status.data { return .loaded(snapshot.line(lineId)) }
        return status.error == nil ? .loading : .failed
    }

    private func select(_ stationId: String) {
        taps += 1
        environment.telemetry.track("service_status_station_pressed", ["stationId": stationId, "source": "line"])
        openStation(stationId)
    }

    private func selectTrain(_ trainNumber: Int) {
        taps += 1
        openTrain(trainNumber)
    }
}

/// The line's page, from what the status says about it
struct LineContent: View {
    enum LoadState {
        case loading, failed
        /// nil for a line the status doesn't list
        case loaded(LineStatus?)
    }

    let lineId: String
    let state: LoadState
    var dayType = DayType.weekday
    var density = StatusDensity.full
    var onSelectStation: (String) -> Void = { _ in }
    var onSelectTrain: (Int) -> Void = { _ in }
    var onRetry: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.isOverStatusMap) private var isOverStatusMap
    @Environment(\.isBesideStatusMap) private var isBesideStatusMap

    private var status: LineStatus? {
        if case .loaded(let status) = state { status } else { nil }
    }

    var body: some View {
        details(line: RailLines.line(lineId))
    }

    private func details(line: RailLine?) -> some View {
        let palette = StatusPalette(theme: theme, density: density)
        let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
        return VStack(alignment: .leading, spacing: density == .full ? Spacing[5] : Spacing[3]) {
            // On its own page the line's name is the title
            if density == .compact || line == nil { band(line: line, text: text) }

            switch state {
            case .loading: StatusLoadingView(density: density)
            case .failed: StatusErrorView(density: density, onRetry: onRetry)
            case .loaded(let status):
                if let status {
                    if status.disruptions.isEmpty {
                        if density == .compact || line == nil || status.level != .goodService {
                            summary(status, text: text, palette: palette)
                        }
                    } else if density == .full {
                        // What a disruption has to say beyond its trains, then the trains of all of them as one list
                        let notices = status.disruptions.filter { $0.hasNotice || $0.trains.isEmpty }
                        let trains = status.trainList
                        if !notices.isEmpty {
                            DisruptionCards(
                                disruptions: notices, lineId: { _ in lineId }, showsTrains: false,
                                showsMap: !isOverStatusMap && !isBesideStatusMap)
                        }
                        if !trains.entries.isEmpty {
                            LineTrainList(
                                trains: trains, line: line, showsHeading: !notices.isEmpty,
                                onSelectTrain: onSelectTrain)
                        }
                    } else {
                        ForEach(status.disruptions) { disruption in
                            DisruptionCard(disruption: disruption, lineId: lineId, density: density)
                        }
                    }
                }
            }

            if density == .full, let line {
                VStack(alignment: .leading, spacing: Spacing[3]) {
                    StatusHeadingRow(detail: activeTrains) {
                        StatusSectionTitle(text: Localized.string("serviceStatus.stationsOnLine"), size: 20)
                    }
                    LineStationsStrip(
                        stops: line.stops(status: status, on: dayType), color: line.fill.color,
                        onSelect: onSelectStation)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("line-status-details")
        .preference(
            key: StatusSubtitleKey.self,
            value: status.map {
                StatusSubtitle(level: $0.level, text: text.lineLevels($0), short: text.levelLabel($0.level))
            })
    }

    /// How many trains are out, while all is well; otherwise the page has the trouble to tell of
    private var activeTrains: String? {
        guard let status, status.level == .goodService, status.trains.active > 0 else { return nil }
        return Localized.plural("serviceStatus.trainsActive", count: status.trains.active)
    }

    /// The line's name on its colour. The summary or disruption cards under it say how it is running, so the band
    /// doesn't repeat the level
    private func band(line: RailLine?, text: ServiceStatusText) -> some View {
        let fill = line?.fill ?? status?.line?.fill ?? ThemeColor(argb: 0xFF8E_8E93)
        let ink = line?.textOnFill ?? fill.contrastingText
        let title = line?.name(in: language) ?? status.map(text.lineName) ?? ""
        let compact = density == .compact
        return Text(title)
            .font(.heebo(compact ? 18 : 22, weight: .bold))
            .lineLimit(2)
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .padding(compact ? Spacing[3] : Spacing[4])
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: .rect(cornerRadius: 14, style: .continuous))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("line-status-header")
    }

    /// Nothing wrong on the line: how it is running, in a sentence, and how many trains are out
    private func summary(_ status: LineStatus, text: ServiceStatusText, palette: StatusPalette) -> some View {
        HStack(spacing: Spacing[3]) {
            Circle()
                .fill(status.level.fill.color.opacity(ServiceStatusColors.washOpacity))
                .frame(width: 40, height: 40)
                .overlay {
                    if status.level == .goodService {
                        Image(systemName: "checkmark").font(.system(size: 16, weight: .bold))
                            .foregroundStyle(status.level.fill)
                    } else {
                        Circle().fill(status.level.fill).frame(width: 12, height: 12)
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text.levelDescription(status.level))
                    .font(.heebo(16, weight: .semibold))
                    .foregroundStyle(palette.text)
                if status.trains.active > 0 {
                    Text(Localized.plural("serviceStatus.trainsActive", count: status.trains.active))
                        .font(.heebo(14))
                        .foregroundStyle(palette.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .statusCard(palette, padding: density == .full ? Spacing[4] : Spacing[3])
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("line-status-summary")
    }
}

#if DEBUG
#Preview("Line, part suspended") {
    LineContent(lineId: "6", state: .loaded(StatusFixtures.snapshot.line("6")))
        .background(AppTheme.default.colors.background)
        .appLanguage(.english)
}

#Preview("Line, a day of changes") {
    LineContent(lineId: "6", state: .loaded(StatusFixtures.busyLine))
        .background(AppTheme.default.colors.background)
        .appLanguage(.hebrew)
}

#Preview("Line, good, Hebrew") {
    LineContent(lineId: "2", state: .loaded(StatusFixtures.snapshot.line("2")))
        .background(AppTheme.default.colors.background)
        .appLanguage(.hebrew)
}

#Preview("Line, compact") {
    LineContent(lineId: "6", state: .loaded(StatusFixtures.snapshot.line("6")), density: .compact)
        .padding(Spacing[4])
        .frame(width: 290)
        .background(.regularMaterial)
        .appLanguage(.english)
}
#endif
