import BetterRailKit
import BetterRailUI
import SwiftUI

/// A train whose route changed, pushed from its line's page: where it (and any replacement) runs on Apple Maps, its
/// heading and delay, any replacement train, and its stations in travel order with skipped or cancelled stops struck
/// through in place. Tapping any station opens its card.
struct LineTrainScreen: View {
    let lineId: String
    let trainNumber: Int

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme
    @State private var status = QueryState<ServiceStatusSnapshot>(isFetching: true)
    @State private var lastEntry: LineTrains.Entry?
    @State private var taps = 0

    private var resolvedLineId: String { RailLines.lineInForce(lineId)?.id ?? lineId }

    var body: some View {
        let line = RailLines.line(resolvedLineId)
        let liveEntry = status.data?.line(resolvedLineId)?.trainList.entries.first {
            $0.train.trainNumber == trainNumber
        }
        let entry = liveEntry ?? lastEntry

        ScrollView {
            Group {
                if let line, let entry {
                    LineTrainContent(line: line, entry: entry, onSelectStation: select)
                } else if status.isFetching {
                    StatusLoadingView(density: .full)
                } else if status.error != nil {
                    StatusErrorView(density: .full) { Task { await environment.refetchServiceStatus() } }
                }
            }
            .padding(Spacing[4])
            .padding(.bottom, Spacing[2])
        }
        .statusPageBackground()
        .statusNavigationBar(title: Localized.string("serviceStatus.trainNumber", trainNumber))
        .haptic(.impactLight, trigger: taps)
        .task {
            for await state in await environment.observeServiceStatus() {
                status = state
                if let found = state.data?.line(resolvedLineId)?.trainList.entries.first(where: {
                    $0.train.trainNumber == trainNumber
                }) {
                    lastEntry = found
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("line-train-screen")
    }

    private func select(_ stationId: String) {
        taps += 1
        environment.telemetry.track("service_status_station_pressed", ["stationId": stationId, "source": "line_train"])
        router.open(.serviceStation(stationId: stationId))
    }
}

/// The train detail page's vertical content, decoupled from live loading for previews and tests.
struct LineTrainContent: View {
    let line: RailLine
    let entry: LineTrains.Entry
    var onSelectStation: (String) -> Void = { _ in }

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isOverStatusMap) private var isOverStatusMap

    var body: some View {
        let text = ServiceStatusText(language: language, stations: (try? Stations.current.get()) ?? Stations([]))
        let palette = StatusPalette(theme: theme, density: .full)
        VStack(alignment: .leading, spacing: 0) {
            // Over the status map, that map shows the train
            if !isOverStatusMap {
                LineMap(line: line, entry: entry)
                    .frame(height: LineMap.height)
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                    .padding(.bottom, Spacing[5])
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(text.trainHeading(entry))
                    .font(.heebo(26, weight: .bold))
                    .foregroundStyle(theme.colors.text)
                    .accessibilityAddTraits(.isHeader)
                if let late = text.trainLateness(entry) {
                    Text(late)
                        .font(.heebo(16))
                        .monospacedDigit()
                        .foregroundStyle(theme.colors.label)
                }
            }
            .accessibilityIdentifier("line-train-header")

            if let replacement = entry.train.replacement {
                replacementCard(replacement, text: text, palette: palette)
                    .padding(.top, Spacing[4])
            }

            TrainStopsStrip(
                stops: entry.stops(on: line), color: line.fill.color, grey: Color.closedTrack(isDark: colorScheme == .dark),
                text: text, onSelect: onSelectStation
            )
            .padding(.top, Spacing[4])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private func replacementCard(
        _ replacement: AffectedTrain.Replacement, text: ServiceStatusText, palette: StatusPalette
    ) -> some View {
        HStack(spacing: Spacing[3]) {
            Text(verbatim: String(replacement.trainNumber))
                .font(.heebo(15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(palette.text)
                .frame(minWidth: 44)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .background(palette.chip, in: .rect(cornerRadius: 7, style: .continuous))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            Text(
                Localized.string(
                    "serviceStatus.partlyCancelled.replacement", replacement.trainNumber,
                    text.stationName(replacement.originStationId),
                    ServiceStatusText.clockTime(replacement.departureTime))
            )
            .font(.heebo(15))
            .monospacedDigit()
            .foregroundStyle(palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .statusCard(palette, padding: Spacing[3])
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("line-train-replacement")
    }
}

/// The train's stations in travel order on a strip matching `LineStationsStrip`: running track in the line's colour
/// with hollow rings where it calls, grey track where it doesn't run or passes stations it was due at, and left-out
/// stations struck through in place.
struct TrainStopsStrip: View {
    let stops: [LineTrains.Entry.Stop]
    let color: Color
    let grey: Color
    let text: ServiceStatusText
    var onSelect: (String) -> Void = { _ in }

    @Environment(\.appTheme) private var theme

    private static let rowHeight: CGFloat = 46

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.stationId) { index, stop in
                row(stop, index: index, isFirst: index == 0, isLast: index == stops.count - 1)
            }
        }
        .padding(.vertical, Spacing[2])
        .background(theme.colors.tertiaryBackground, in: .rect(cornerRadius: 14, style: .continuous))
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("train-stops")
    }

    /// The rail from one stop to the next, in the colour the map draws it in (`callingSegments`)
    private func rail(from index: Int) -> Color {
        stops[index].railBelowRuns && stops[index].calls && stops[index + 1].calls ? color : grey
    }

    private func row(_ stop: LineTrains.Entry.Stop, index: Int, isFirst: Bool, isLast: Bool) -> some View {
        let stationName = text.stationName(stop.stationId)
        let clock = stop.time.map(ServiceStatusText.clockTime)
        return Button {
            onSelect(stop.stationId)
        } label: {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    Rectangle().fill(isFirst ? Color.clear : rail(from: index - 1)).frame(width: 6)
                    Rectangle().fill(isLast ? Color.clear : rail(from: index)).frame(width: 6)
                }
                .frame(width: 48)
                .overlay { mark(calls: stop.calls, isEndpoint: stop.isEndpoint) }
                .accessibilityHidden(true)

                Text(stationName)
                    .font(.heebo(16, weight: stop.isEndpoint ? .bold : .regular))
                    .strikethrough(!stop.calls)
                    .foregroundStyle(stop.calls ? theme.colors.text : theme.colors.label)
                    .lineLimit(1)

                Spacer(minLength: Spacing[3])

                if let clock {
                    Text(verbatim: clock)
                        .font(.heebo(16, weight: stop.calls ? .bold : .regular))
                        .monospacedDigit()
                        .strikethrough(!stop.calls)
                        .foregroundStyle(stop.calls ? theme.colors.text : theme.colors.label)
                }
            }
            .padding(.trailing, Spacing[4])
            .frame(minHeight: Self.rowHeight)
            .contentShape(.rect)
        }
        .buttonStyle(StatusRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(station: stationName, clock: clock, calls: stop.calls))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("train-stop-\(stop.stationId)")
    }

    @ViewBuilder private func mark(calls: Bool, isEndpoint: Bool) -> some View {
        if calls {
            let size: CGFloat = isEndpoint ? 18 : 14
            Circle()
                .fill(theme.colors.tertiaryBackground)
                .frame(width: size, height: size)
                .overlay { Circle().strokeBorder(color, lineWidth: isEndpoint ? 4 : 3) }
        }
    }

    private func accessibilityLabel(station: String, clock: String?, calls: Bool) -> String {
        var parts = [station]
        if let clock { parts.append(clock) }
        if !calls { parts.append(Localized.string("serviceStatus.trainList.notStopping")) }
        return parts.joined(separator: ", ")
    }
}

#if DEBUG
#Preview("Train, route change") {
    if let line = RailLines.line("6"),
        let entry = StatusFixtures.busyLine.trainList.entries(of: .partlyCancelled).first
    {
        ScrollView {
            LineTrainContent(line: line, entry: entry)
                .padding(Spacing[4])
        }
        .background(AppTheme.default.colors.background)
        .appLanguage(.hebrew)
    }
}
#endif
