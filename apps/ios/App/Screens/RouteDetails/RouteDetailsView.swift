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
    /// The last train's stops after the rider's are unfolded
    var showsLaterStops = false
    var onToggleLaterStops: () -> Void = {}
    /// The "Background Pattern" setting
    var showsThemeBackground = false
    var now = Date.now
    /// The buses leaving the destination station, shown under it (`RouteBusesRow`)
    var buses = BusSummary.hidden
    /// What the buses section opens: the board, and a line in another app
    var busesActions = RouteBusesActions()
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
    /// The later stops' fold is low on the screen, so they'd open mostly out of view
    @State private var isLaterFoldLow = false
    /// Room below a timeline too short to scroll, while stops unroll: the scroll that follows them is clamped without it
    @State private var hasScrollRoom = false
    @State private var detent = EarlierStopsDetent()
    @State private var position = ScrollPosition(edge: .top)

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
                        if pullsEarlierStops {
                            earlierStops
                            ZStack(alignment: .top) {
                                // At least a screen tall, so the timeline can rest at the boarding station
                                Color.clear.containerRelativeFrame(.vertical)
                                VStack(spacing: 0) {
                                    EarlierStopsDetentHint(detent: detent)
                                    timeline
                                }
                            }
                        } else {
                            timeline.padding(.top, Spacing[4])
                        }
                    }
                    .modifier(DetentLag(detent: detent))
                    .animation(reduceMotion ? nil : .default, value: buses)
                }
                .scrollPosition($position)
                .scrollTargetBehavior(
                    DetentScrollBehavior(rest: pullsEarlierStops && !detent.isOpen ? detent.rest : nil))
                .onScrollPhaseChange { _, phase in detent.isDragging = phase == .interacting }
                .onScrollGeometryChange(for: CGFloat.self) {
                    $0.contentOffset.y + $0.contentInsets.top
                } action: { _, offset in
                    detent.scrolled(to: offset)
                }
                .onChange(of: pullsEarlierStops) { _, pulls in
                    // The route shown changed to one without any
                    guard !pulls else { return }
                    position.scrollTo(y: max(detent.offset - detent.rest, 0))
                    detent.rests(at: 0)
                }
                .onChange(of: pullsConnectingStops, initial: true) { _, pulls in detent.pullsWithoutStops = pulls }
                .onChange(of: reduceMotion, initial: true) { _, reduces in detent.reducesMotion = reduces }
                .onChange(of: route.trainNumbers) { detent.routeChanged() }
                .onChange(of: showsLaterStops) { keepLaterStopsInView(proxy) }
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

    @ViewBuilder private var timeline: some View {
        VStack(spacing: 0) {
            if !isActiveRide {
                if let alternativeTexts { AlternativeRouteWarning(texts: alternativeTexts) }
                warning
            }
            ForEach(route.trains.indices, id: \.self) { index in
                if isSplitDetail { splitTrainSection(index) } else { trainSection(index) }
            }
            if isSplitDetail { inlineTrainInfo }
            Color.clear.frame(height: hasScrollRoom ? 2000 : 0)
        }
        .padding(.bottom, Spacing[4])
    }

    /// The first train's stops before the rider's, above where the timeline rests
    @ViewBuilder private var earlierStops: some View {
        if let train = route.trains.first {
            let stations = train.stationsOutsideJourney.before
            VStack(spacing: 0) {
                ForEach(Array(stations.enumerated()), id: \.element.stationId) { offset, station in
                    outsideStop(train, station, top: offset == 0 ? .hidden : .idle, bottom: .idle)
                }
            }
            .padding(.top, Spacing[4])
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                // From the top to the station at first; later, whatever the rider is reading stays put
                position.scrollTo(y: detent.offset + height - detent.rest)
                detent.rests(at: height)
            }
        }
    }

    /// The earlier stops wait above the boarding station, and any banner over it, for a pull
    private var pullsEarlierStops: Bool {
        !isSplitDetail && route.trains.first?.stationsOutsideJourney.before.isEmpty == false
    }

    /// Only the trains after a change have earlier stops, so there's nothing above the boarding station
    private var pullsConnectingStops: Bool {
        !isSplitDetail && !pullsEarlierStops
            && route.trains.dropFirst().contains { !$0.stationsOutsideJourney.before.isEmpty }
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
        if index > 0 { connectingStops(train) }
        originCard(train)
        journeyStops(train)
        destinationCard(train)
        laterStops(after: index)
        busesBlock(after: index)
        if route.isExchange, index < route.trains.count - 1 {
            let next = route.trains[index + 1]
            let hasAlternatives = !ChangeStations.alternativeChangeStations(train, next).isEmpty
            RouteExchangeDetails(
                first: train, second: next, now: now,
                onChangeStation: hasAlternatives ? { onChangeStation(index, $0) } : nil, showsTip: index == tipIndex)
        }
    }

    /// The rider's stops on the train, between the two station cards
    @ViewBuilder private func journeyStops(_ train: Train) -> some View {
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
    }

    /// The stops before the change of a train after it, folded above its station until the timeline is pulled
    @ViewBuilder private func connectingStops(_ train: Train) -> some View {
        let stations = train.stationsOutsideJourney.before
        if !stations.isEmpty {
            let isShown = detent.showsConnectingStops
            // Unrolls from the station below, as the first train's
            VStack(spacing: 0) {
                ForEach(Array(stations.enumerated()), id: \.element.stationId) { offset, station in
                    outsideStop(train, station, top: offset == 0 ? .hidden : .idle, bottom: .idle)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: isShown ? nil : 0, alignment: .bottom)
            .clipped()
            .accessibilityHidden(!isShown)
            EarlierStopsHint(showsStops: isShown)
                .accessibilityElement()
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(NativeStrings.plural("routeDetails.earlierStops", stations.count))
                .accessibilityValue(NativeStrings.string(isShown ? "buses.expanded" : "buses.collapsed"))
                .accessibilityAction { detent.showConnectingStops(!isShown) }
        }
    }

    /// The last train's stops after the rider's, folded below the last station
    @ViewBuilder private func laterStops(after index: Int) -> some View {
        let train = route.trains[index]
        let stations = train.stationsOutsideJourney.after
        if index == route.trains.count - 1, !stations.isEmpty {
            laterToggle(count: stations.count)
            // Unrolls from the rider's station, clipped so the stops never pass over the rest of the timeline
            VStack(spacing: 0) {
                ForEach(Array(stations.enumerated()), id: \.element.stationId) { offset, station in
                    outsideStop(train, station, top: .idle, bottom: offset == stations.count - 1 ? .hidden : .idle)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: showsLaterStops ? nil : 0, alignment: .top)
            .clipped()
            .accessibilityHidden(!showsLaterStops)
        }
    }

    private func laterToggle(count: Int) -> some View {
        LaterStopsToggle(count: count, isExpanded: showsLaterStops, onToggle: onToggleLaterStops)
            .id(Self.laterStopsId)
            .onGeometryChange(for: Bool.self) { geometry in
                guard let viewport = geometry.bounds(of: .scrollView)?.height else { return false }
                return geometry.frame(in: .scrollView).minY > viewport * 0.6
            } action: {
                isLaterFoldLow = $0
            }
    }

    /// Opening the later stops low on the screen makes room for them
    private func keepLaterStopsInView(_ proxy: ScrollViewProxy) {
        guard showsLaterStops, isLaterFoldLow else { return }
        var instantly = Transaction()
        instantly.disablesAnimations = true
        withTransaction(instantly) { hasScrollRoom = true }
        // Once the room is laid out, and a frame behind the stops, so the fold never moves up first
        Task {
            try? await Task.sleep(for: .milliseconds(32))
            let animation = reduceMotion ? nil : RouteDetailsMotion.stops
            withAnimation(animation) {
                proxy.scrollTo(Self.laterStopsId, anchor: UnitPoint(x: 0.5, y: Self.toggleRest))
            } completion: {
                withAnimation(animation) { hasScrollRoom = false }
            }
        }
    }

    private static var laterStopsId: String { "laterStops" }

    /// Where an opened fold comes to rest, down the viewport
    private static var toggleRest: CGFloat { 0.42 }

    /// The split layout frames the rider's part of each train in a rounded card, like the list's cards beside it; the
    /// later stops run on the page below it, the line threading through the card's edge
    @ViewBuilder private func splitTrainSection(_ index: Int) -> some View {
        let train = route.trains[index]
        RouteChangeWarnings(train: train, language: language)
        VStack(spacing: 0) {
            originCard(train)
            VStack(spacing: 0) { journeyStops(train) }
            // The stops sit in a recessed well between the two stations, as the phone's grey between its white bands
            .background(theme.colors.background.color.opacity(0.55))
            destinationCard(train)
        }
        .background(theme.colors.secondaryBackground)
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, Spacing[4])
        VStack(spacing: 0) { laterStops(after: index) }
            .padding(.horizontal, Spacing[4])
        busesBlock(after: index)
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
            let train = route.trains[index]
            RouteBusesRow(
                summary: buses, actions: busesActions,
                // Below the train's later stops, "this station" would be another one
                stationName: showsLaterStops && !train.stationsOutsideJourney.after.isEmpty
                    ? Stations.app.name(train.destinationStationId, language) : nil)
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

    /// A station of the train's run outside the rider's part, which has a bare clock time
    private func outsideStop(
        _ train: Train, _ station: RouteStation, top: RouteElementState, bottom: RouteElementState
    ) -> some View {
        RouteStopCard(
            stationName: Stations.app.name(station.stationId, language),
            time: ClockFormat.clockTime(station.arrivalTime, use12Hour: uses12HourClock) ?? station.arrivalTime,
            delayedTime: ClockFormat.delayedClockTime(
                station.arrivalTime, delayMinutes: train.displayedStationDelay(at: station.stationId),
                use12Hour: uses12HourClock),
            topLine: top, bottomLine: bottom, isOutsideJourney: true, isCancelled: station.cancelled
        )
        .opacity(0.7)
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
}

/// How the stops outside the ride unroll
enum RouteDetailsMotion {
    static let stops = Animation.smooth(duration: 0.35)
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

