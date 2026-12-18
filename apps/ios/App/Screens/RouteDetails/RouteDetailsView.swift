import BetterRailKit
import BetterRailUI
import SwiftUI
import TipKit

/// `route-details-screen.tsx`'s content: the station header over the origin's photo, then the route's timeline with
/// its warnings and change details. The bottom bar (the ride buttons, or the live ride panel) floats over it.
struct RouteDetailsView<BottomBar: View>: View {
    let route: RouteItem
    let originId: String
    let destinationId: String
    /// Another station's train: the orange banner atop the timeline, as over its run in the list
    var alternativeTexts: AlternativeRunTexts?
    var isActiveRide = false
    /// The live ride is on this route: the timeline shows its progress, and the change station can't change
    var isRideOnThisRoute = false
    /// The timeline's ride states by stop station
    var stopStates: [Int: StopLineState] = [:]
    var showEntireRoute = false
    /// The "Background Pattern" setting
    var showsThemeBackground = false
    var now = Date.now
    /// The buses leaving the destination station, shown under it (`RouteBusesRow`)
    var buses = BusSummary.hidden
    /// The train is yet to arrive there, so the buses' minutes count from its arrival
    var busesBeforeArrival = true
    var onOpenBuses: () -> Void = {}
    var onOpenOvertaking: () -> Void = {}
    /// Picks another change station after the train at this index; also gets whether `ChangeStationTip` showed
    var onChangeStation: (_ index: Int, _ tipShown: Bool) -> Void = { _, _ in }
    @ViewBuilder var bottomBar: BottomBar

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.isSplitDetail) private var isSplitDetail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var splitTimeWidth = SplitTimelineGrid.timeWidth
    /// This screen already counted toward `ChangeStationTip`; coming back from the picker isn't another open
    @State private var countedTipOpen = false

    var body: some View {
        VStack(spacing: 0) {
            // In the split layout the route list beside it already shows the stations
            if !isSplitDetail {
                StationHeader(originId: originId, destinationId: destinationId, photoHeight: isActiveRide ? 155 : 200)
                    .pinned(as: isActiveRide ? nil : .routeDetails)
                    // The pills overlap the timeline's top edge
                    .zIndex(1)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        if !isActiveRide {
                            if let alternativeTexts { AlternativeRouteWarning(texts: alternativeTexts) }
                            warning
                        }
                        ForEach(route.trains.indices, id: \.self) { index in
                            if isSplitDetail { splitTrainSection(index) } else { trainSection(index) }
                        }
                        if isSplitDetail { inlineTrainInfo }
                    }
                    .padding(.top, Spacing[4])
                    .padding(.bottom, Spacing[4])
                    .animation(reduceMotion ? nil : .default, value: buses)
                }
                .onChange(of: showEntireRoute) { _, expanded in
                    guard isSplitDetail else { return }
                    // Keeps the boarding station in view as the stops before it appear, one of them peeking above
                    Task {
                        await Task.yield()
                        withAnimation(reduceMotion ? nil : .smooth) {
                            proxy.scrollTo(Self.boardingAnchor, anchor: expanded ? UnitPoint(x: 0.5, y: 0.12) : .top)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            // Scrolled content stays under the pills, not between them, but runs under the buttons as in RN
            .clipShape(TopEdgeClip())
        }
        .task(id: tipIndex != nil) {
            guard tipIndex != nil, !countedTipOpen else { return }
            countedTipOpen = true
            await ChangeStationTip.routeOpened.donate()
        }
        .background {
            ZStack {
                theme.colors.background.color
                ThemeBackground(isVisible: showsThemeBackground, fade: .uniform)
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private var warning: some View {
        if let overtaking = route.overtakenBy {
            OvertakenWarning(
                departure: time(overtaking.departureTime), arrival: time(overtaking.arrivalTime), onOpen: onOpenOvertaking)
        } else if route.isMuchLonger {
            RouteWarning(
                emoji: "🕰", title: Localized.string("routeDetails.routeWarning"),
                text: Localized.string("routeDetails.routeWarningText"))
        }
    }

    @ViewBuilder private func trainSection(_ index: Int) -> some View {
        let train = route.trains[index]
        RouteChangeWarnings(train: train, language: language)
        if showEntireRoute, let run = FullRun(train) {
            ForEach(Array(run.before.enumerated()), id: \.element.stationId) { offset, station in
                runStop(train, station, top: offset == 0 ? .hidden : .idle, bottom: .idle).opacity(0.7)
            }
            originCard(train).id(originId(index))
            if run.between.isEmpty {
                lineBetweenStations(train)
            } else {
                ForEach(run.between, id: \.stationId) { station in
                    let state = rideState(station.stationId)
                    runStop(train, station, top: state.top, bottom: state.bottom, outside: false)
                }
            }
            destinationCard(train)
            busesBlock(after: index)
            ForEach(Array(run.after.enumerated()), id: \.element.stationId) { offset, station in
                runStop(train, station, top: .idle, bottom: offset == run.after.count - 1 ? .hidden : .idle)
                    .opacity(0.7)
            }
        } else {
            originCard(train).id(originId(index))
            if train.stopStations.isEmpty {
                lineBetweenStations(train)
            } else {
                ForEach(train.stopStations, id: \.stationId) { stop in
                    let state = rideState(stop.stationId)
                    RouteStopCard(
                        stationName: Stations.app.name(stop.stationId, language), time: time(stop.departureTime),
                        delayedTime: ClockFormat.delayedTime(
                            stop.departureTime, delayMinutes: train.displayedStationDelay(at: stop.stationId),
                            use12Hour: uses12HourClock),
                        topLine: state.top, bottomLine: state.bottom, isCancelled: stop.cancelled)
                }
            }
            destinationCard(train)
            busesBlock(after: index)
        }
        if route.isExchange, index < route.trains.count - 1 {
            let next = route.trains[index + 1]
            let hasAlternatives = !ChangeStations.alternativeChangeStations(train, next).isEmpty
            RouteExchangeDetails(
                first: train, second: next, now: now,
                onChangeStation: hasAlternatives ? { onChangeStation(index, $0) } : nil, showsTip: index == tipIndex)
        }
    }

    private static var boardingAnchor: String { "boarding-station" }

    /// The split layout frames the rider's part of each train in a rounded card, like the list's cards beside it; the
    /// full route's stops before and after it run on the page, the line threading through the card's edges
    @ViewBuilder private func splitTrainSection(_ index: Int) -> some View {
        let train = route.trains[index]
        let run = showEntireRoute ? FullRun(train) : nil
        RouteChangeWarnings(train: train, language: language)
        if let run {
            ForEach(Array(run.before.enumerated()), id: \.element.stationId) { offset, station in
                runStop(train, station, top: offset == 0 ? .hidden : .idle, bottom: .idle).opacity(0.7)
            }
            .padding(.horizontal, Spacing[4])
        }
        VStack(spacing: 0) {
            originCard(train).id(originId(index))
            VStack(spacing: 0) {
                if let run {
                    if run.between.isEmpty {
                        lineBetweenStations(train)
                    } else {
                        ForEach(run.between, id: \.stationId) { station in
                            let state = rideState(station.stationId)
                            runStop(train, station, top: state.top, bottom: state.bottom, outside: false)
                        }
                    }
                } else if train.stopStations.isEmpty {
                    lineBetweenStations(train)
                } else {
                    ForEach(train.stopStations, id: \.stationId) { stop in
                        let state = rideState(stop.stationId)
                        RouteStopCard(
                            stationName: Stations.app.name(stop.stationId, language), time: time(stop.departureTime),
                            delayedTime: ClockFormat.delayedTime(
                                stop.departureTime, delayMinutes: train.displayedStationDelay(at: stop.stationId),
                                use12Hour: uses12HourClock),
                            topLine: state.top, bottomLine: state.bottom, isCancelled: stop.cancelled)
                    }
                }
            }
            // The stops sit in a recessed well between the two stations, as the phone's grey between its white bands
            .background(theme.colors.background.color.opacity(0.55))
            destinationCard(train)
        }
        .background(theme.colors.secondaryBackground)
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, Spacing[4])
        busesBlock(after: index)
        if let run {
            ForEach(Array(run.after.enumerated()), id: \.element.stationId) { offset, station in
                runStop(train, station, top: .idle, bottom: offset == run.after.count - 1 ? .hidden : .idle)
                    .opacity(0.7)
            }
            .padding(.horizontal, Spacing[4])
        }
        if route.isExchange, index < route.trains.count - 1 {
            let next = route.trains[index + 1]
            let hasAlternatives = !ChangeStations.alternativeChangeStations(train, next).isEmpty
            RouteExchangeDetails(
                first: train, second: next, now: now,
                onChangeStation: hasAlternatives ? { onChangeStation(index, $0) } : nil, showsTip: index == tipIndex)
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, Spacing[4])
            .padding(.vertical, Spacing[3])
        }
    }

    /// The first change with other stations to pick gets `ChangeStationTip`; none during the ride, which blocks it
    private var tipIndex: Int? {
        guard !isRideOnThisRoute, route.isExchange else { return nil }
        return route.trains.indices.dropLast().first {
            !ChangeStations.alternativeChangeStations(route.trains[$0], route.trains[$0 + 1]).isEmpty
        }
    }

    private func originId(_ index: Int) -> String { index == 0 ? Self.boardingAnchor : "origin-\(index)" }

    /// The split layout has room for the train's cars under the timeline, which the phone opens as a sheet
    @ViewBuilder private var inlineTrainInfo: some View {
        if route.trains.contains(where: { !($0.visaWagonData?.wagons.isEmpty ?? true) }) {
            VStack(alignment: .leading, spacing: 0) {
                Text(Localized.string("routeDetails.trainInformation"))
                    .font(theme.headingFont(size: 18, weight: .semibold))
                    .foregroundStyle(theme.colors.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, Spacing[4])
                    .padding(.top, Spacing[4])
                TrainInfoView(trains: route.trains, initialIndex: route.currentTrainIndex(at: now))
                    .padding(.bottom, Spacing[4])
            }
            .background(theme.colors.secondaryBackground)
            .clipShape(.rect(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, Spacing[4])
            .padding(.top, Spacing[4])
        }
    }

    private func originCard(_ train: Train) -> some View {
        RouteStationCard(
            stationName: Stations.app.name(train.originStationId, language), time: time(train.departureTime),
            delayedTime: ClockFormat.delayedTime(
                train.departureTime, delayMinutes: train.displayedStationDelay(at: train.originStationId),
                use12Hour: uses12HourClock),
            platform: train.originPlatform, platformChanged: train.originPlatformChanged,
            trainNumber: train.trainNumber, lastStop: Stations.app.name(train.lastStopStationId, language),
            lastStopChanged: train.isLastStopChanged)
    }

    /// Under the route's last station only: a change station's buses aren't the rider's
    @ViewBuilder private func busesBlock(after index: Int) -> some View {
        if index == route.trains.count - 1 {
            RouteBusesRow(summary: buses, isBeforeArrival: busesBeforeArrival, onOpen: onOpenBuses)
        }
    }

    private func destinationCard(_ train: Train) -> some View {
        RouteStationCard(
            stationName: Stations.app.name(train.destinationStationId, language), time: time(train.arrivalTime),
            delayedTime: ClockFormat.delayedTime(
                train.arrivalTime, delayMinutes: train.displayedStationDelay(at: train.destinationStationId),
                use12Hour: uses12HourClock),
            platform: train.destinationPlatform, platformChanged: train.destinationPlatformChanged)
    }

    /// A station on the train's whole run, which has a bare clock time
    private func runStop(
        _ train: Train, _ station: RouteStation, top: RouteElementState, bottom: RouteElementState, outside: Bool = true
    ) -> some View {
        RouteStopCard(
            stationName: Stations.app.name(station.stationId, language),
            time: ClockFormat.clockTime(station.arrivalTime, use12Hour: uses12HourClock) ?? station.arrivalTime,
            delayedTime: ClockFormat.delayedClockTime(
                station.arrivalTime, delayMinutes: train.displayedStationDelay(at: station.stationId),
                use12Hour: uses12HourClock),
            topLine: top, bottomLine: bottom, isOutsideJourney: outside, isCancelled: station.cancelled)
    }

    /// Without stops, a line joins the two station cards, under their icons (RN: `start: 35.44%`)
    @ViewBuilder private func lineBetweenStations(_ train: Train) -> some View {
        let state = isRideOnThisRoute ? (stopStates[train.destinationStationId]?.bottom ?? .idle) : .idle
        if isSplitDetail {
            HStack(spacing: 0) {
                Color.clear.frame(width: SplitTimelineGrid.inset + splitTimeWidth + SplitTimelineGrid.gap, height: 0)
                RouteLine(state: state, height: 30).frame(width: SplitTimelineGrid.trackWidth)
                Spacer(minLength: 0)
            }
        } else {
            phoneLineBetweenStations(train)
        }
    }

    private func phoneLineBetweenStations(_ train: Train) -> some View {
        FlexRow {
            Color.clear.frame(height: 0).flex(0.3544)
            RouteLine(state: isRideOnThisRoute ? (stopStates[train.destinationStationId]?.bottom ?? .idle) : .idle, height: 30)
            Color.clear.frame(height: 0).flex(1 - 0.3544)
        }
    }

    private func rideState(_ stationId: Int) -> StopLineState {
        guard isRideOnThisRoute else { return StopLineState(top: .idle, bottom: .idle) }
        return stopStates[stationId] ?? StopLineState(top: .idle, bottom: .idle)
    }

    private func time(_ date: Date) -> String {
        ClockFormat.time(date, use12Hour: uses12HourClock)
    }

    /// The train's whole run around the rider's part of it
    private struct FullRun {
        let before: [RouteStation]
        let between: [RouteStation]
        let after: [RouteStation]

        init?(_ train: Train) {
            let run = train.routeStations
            guard let origin = run.firstIndex(where: { $0.stationId == train.originStationId }),
                let destination = run.firstIndex(where: { $0.stationId == train.destinationStationId }),
                origin < destination
            else { return nil }
            before = Array(run[..<origin])
            between = Array(run[(origin + 1)..<destination])
            after = Array(run[(destination + 1)...])
        }
    }
}

#if DEBUG
private struct RouteDetailsPreview: View {
    let route: RouteItem
    var riding = false

    var body: some View {
        NavigationStack {
            RouteDetailsView(
                route: route, originId: RouteFixtures.originId, destinationId: RouteFixtures.destinationId,
                isRideOnThisRoute: riding,
                stopStates: route.rideProgress(at: .now, enabled: riding).stations
            ) {
                HStack(spacing: Spacing[3]) {
                    TrainInfoButton(hasWagonData: false) {}
                    StartRideButton(isLoading: false, isDisabled: false, onStart: {}, onDisabledTap: {})
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 18)
                .padding(.bottom, 12)
            }
            .transparentOverPhotoBar()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu(Localized.string("routes.routeActions"), systemImage: "ellipsis") {}
                }
            }
        }
    }
}

#Preview("Route details, change") {
    RouteDetailsPreview(route: RouteFixtures.route(9, 5, minutes: 72, legs: 2, delay: 4))
        .appLanguage(.hebrew)
}

#Preview("Route details, English") {
    RouteDetailsPreview(route: RouteFixtures.route(8, 35, delay: 6, overtaken: true))
        .appLanguage(.english)
}
#endif

