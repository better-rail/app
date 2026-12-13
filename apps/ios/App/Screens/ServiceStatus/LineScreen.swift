import BetterRailKit
import BetterRailUI
import SwiftUI

/// `line-screen.tsx`: a band in the line's colour with its name and level, what's wrong on it (and where, on the
/// map), and its stations. Tap a station for its card.
struct LineScreen: View {
    let lineId: String

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @State private var status = QueryState<ServiceStatusSnapshot>()
    @State private var taps = 0

    var body: some View {
        let lines = environment.railLines
        LineScreenContent(
            lineId: lineId, line: lines[lineId], status: status,
            // The timetable the line's stations are listed from: today's, unless the line doesn't run today
            dayType: lines.dayType(forLine: lineId), onSelectStation: selectStation,
            onRetry: { Task { await environment.refetchServiceStatus() } })
            .navigationTitle(Localized.string("serviceStatus.lineDetails"))
            .navigationBarTitleDisplayMode(.inline)
            .haptic(.impactLight, trigger: taps)
            .task {
                for await state in await environment.observeServiceStatus() { status = state }
            }
    }

    private func selectStation(_ stationId: String) {
        taps += 1
        environment.telemetry.track("service_status_station_pressed", ["stationId": stationId, "source": "line"])
        router.open(.station(stationId: stationId))
    }
}

struct LineScreenContent: View {
    let lineId: String
    let line: RailLine?
    let status: QueryState<ServiceStatusSnapshot>
    let dayType: DayType
    let onSelectStation: (String) -> Void
    var onRetry: () -> Void = {}

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        let lineStatus = status.data?.lines.first { $0.lineId == lineId }
        let title = line?.name[language] ?? lineStatus.map(StatusText.lineName) ?? ""
        let bandColor = line?.color ?? lineStatus?.line.color ?? "#8E8E93"
        let bandText = line.map { DynamicColor.hex($0.textColor).color } ?? StatusColors.contrastText(bandColor)
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing[5]) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.heebo(22, weight: .bold)).lineLimit(2)
                    Text(
                        lineStatus.map { StatusText.levelLabel($0.level) }
                            ?? (status.isInitialLoading ? "…" : StatusText.levelLabel(.unknown))
                    )
                    .font(.heebo(16, weight: .medium))
                    .opacity(0.9)
                }
                .foregroundStyle(bandText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing[4])
                .background(DynamicColor.hex(bandColor), in: .rect(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("line-status-header")

                LineDetails(
                    lineId: lineId, line: line, status: status, dayType: dayType, onSelectStation: onSelectStation,
                    onRetry: onRetry)
            }
            .padding(Spacing[4])
            .padding(.bottom, Spacing[5])
        }
        .modifier(ServiceStatusBackground())
        .accessibilityIdentifier("line-status-screen")
    }
}

/// `line-details.tsx`: what's wrong on a line (and where, on the map), or that nothing is, and then its stations
struct LineDetails: View {
    let lineId: String
    let line: RailLine?
    let status: QueryState<ServiceStatusSnapshot>
    let dayType: DayType
    let onSelectStation: (String) -> Void
    var onRetry: () -> Void = {}

    @Environment(\.appTheme) private var theme

    var body: some View {
        let lineStatus = status.data?.lines.first { $0.lineId == lineId }
        VStack(alignment: .leading, spacing: Spacing[5]) {
            if status.isInitialLoading {
                ProgressView().controlSize(.large).tint(.gray).frame(maxWidth: .infinity).padding(.top, Spacing[4])
            }
            if status.isError, status.data == nil { StatusError(onRetry: onRetry) }
            if let lineStatus {
                if lineStatus.disruptions.isEmpty {
                    LineStatusSummary(status: lineStatus)
                } else {
                    ForEach(lineStatus.disruptions, id: \.id) { DisruptionCard(disruption: $0, lineId: lineId) }
                }
            }
            if let line {
                VStack(alignment: .leading, spacing: Spacing[3]) {
                    Text(Localized.string("serviceStatus.lineStations"))
                        .font(.heebo(20, weight: .bold))
                        .foregroundStyle(theme.colors.text)
                        .accessibilityAddTraits(.isHeader)
                    LineStations(line: line, status: lineStatus, dayType: dayType, onSelectStation: onSelectStation)
                }
            }
        }
        .accessibilityIdentifier("line-status-details")
    }
}

/// Nothing wrong on the line: how it's running, in a sentence, and how many trains are out
private struct LineStatusSummary: View {
    let status: LineStatus
    @Environment(\.appTheme) private var theme

    var body: some View {
        let color = StatusColors.fill(status.level)
        HStack(spacing: Spacing[3]) {
            Group {
                if status.level == .goodService {
                    Image(systemName: "checkmark").font(.system(size: 17, weight: .bold)).foregroundStyle(color)
                } else {
                    Circle().fill(color).frame(width: 12, height: 12)
                }
            }
            .frame(width: 40, height: 40)
            .background(color.color.opacity(0.16), in: .circle)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(StatusText.levelDescription(status.level)).font(.heebo(16, weight: .semibold))
                if status.trains.active > 0 {
                    Text(Localized.string("serviceStatus.trainsActive", status.trains.active))
                        .font(.heebo(14))
                        .foregroundStyle(theme.colors.label)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing[4])
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("line-status-summary")
    }
}

/// `line-stations.tsx`: the line's stations top to bottom, as a strip in its colour like a route diagram on a
/// platform, with the level under the name of each station a disruption names. Tap one for its card.
struct LineStations: View {
    let line: RailLine
    let status: LineStatus?
    let dayType: DayType
    let onSelectStation: (String) -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let stops = RailLines.bundled.lineStops(line, status: status, dayType: dayType)
        let lineColor = DynamicColor.hex(line.color)
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.stationId) { index, stop in
                let isEnd = index == 0 || index == stops.count - 1
                Button { onSelectStation(stop.stationId) } label: {
                    HStack(spacing: 0) {
                        ZStack {
                            VStack(spacing: 0) {
                                Rectangle().fill(index == 0 ? Color.clear : lineColor.color).frame(width: 6)
                                Rectangle().fill(index == stops.count - 1 ? Color.clear : lineColor.color).frame(width: 6)
                            }
                            if stop.level != nil {
                                // The map's badge for a station a disruption names: a "!" on a disc
                                Image(systemName: "exclamationmark")
                                    .font(.system(size: 11, weight: .black))
                                    .foregroundStyle(colorScheme == .dark ? Color(white: 0.06) : .white)
                                    .frame(width: 20, height: 20)
                                    .background(
                                        colorScheme == .dark ? Color(white: 0.95) : Color(white: 0.11), in: .circle)
                            } else {
                                let size: CGFloat = isEnd ? 18 : 14
                                Circle()
                                    .strokeBorder(lineColor, lineWidth: isEnd ? 4 : 3)
                                    .background(theme.colors.tertiaryBackground, in: .circle)
                                    .frame(width: size, height: size)
                            }
                        }
                        .frame(width: 48)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(StatusText.stationName(stop.stationId))
                                .font(.heebo(16, weight: isEnd ? .bold : .regular))
                                .foregroundStyle(theme.colors.text)
                                .lineLimit(1)
                            if let level = stop.level {
                                Text(StatusText.levelLabel(level)).font(.heebo(14)).foregroundStyle(StatusColors.ink(level))
                            } else if stop.irregular {
                                Text(Localized.string("serviceStatus.someTrainsSkip")).font(.heebo(14))
                                    .foregroundStyle(theme.colors.label)
                            }
                        }
                        .padding(.vertical, Spacing[2])
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 52)
                    .padding(.trailing, Spacing[4])
                    .contentShape(.rect)
                }
                .buttonStyle(SettingRowButtonStyle())
                .accessibilityIdentifier("line-station-\(stop.stationId)")
            }
        }
        .padding(.vertical, Spacing[2])
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("line-stations")
    }
}

#Preview("Line") {
    NavigationStack {
        LineScreenContent(
            lineId: "1", line: RailLines.bundled["1"],
            status: QueryState(data: SimulatedServiceStatus.snapshot(), dataUpdatedAt: .now), dayType: .weekday,
            onSelectStation: { _ in })
    }
    .appLanguage(.english)
}
