import BetterRailActivity
import BetterRailKit
import BetterRailUI
import StoreKit
import SwiftUI
import TipKit

/// `route-details-screen.tsx`: route details (`(main)/route-details`), or the live ride (`active-ride`). Route details
/// shows the route in `NavigationParams` and refreshes it every minute; the active ride shows the ride's route, which
/// its own polling refreshes. Either shows the ride's progress when the live ride is on the route.
struct RouteDetailsScreen: View {
    enum Kind {
        case routeDetails, activeRide
    }

    let kind: Kind

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isSplitDetail) private var isSplitDetail
    @Environment(\.sideStrip) private var sideStrip
    @Environment(\.appTheme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection

    @State private var viewer = TrainViewerState()
    @State private var fresh: (key: PollKey, details: RouteDetails)?
    @State private var now = Date.now
    @State private var lastMinutesLeft = 0
    /// The active ride keeps showing its route after the ride ended
    @State private var lastRideRoute: RouteItem?
    @State private var alert: ScreenAlert?
    @State private var calendarRequest: CalendarRequest?
    @State private var shareRequest: RouteShareRequest?
    @State private var toasts = ToastPresenter()
    @State private var voucher = VoucherAvailability()
    @State private var haptics = HapticTriggers()
    /// The buses leaving the destination station, for the arrival they were asked for
    @State private var buses: (key: StationBusesKey, state: QueryState<StationBuses>)?
    @State private var installedTransitApps: [TransitApp] = []

    var body: some View {
        if let params {
            content(params)
        } else {
            Color.clear
        }
    }

    // MARK: Data

    private struct Params {
        var route: RouteItem
        var originId: String
        var destinationId: String
        var askedOriginId: String?
        var askedDestinationId: String?
    }

    private var params: Params? {
        switch kind {
        case .routeDetails:
            guard let params = environment.navigationParams.routeDetails else { return nil }
            return Params(
                route: params.route, originId: params.originId, destinationId: params.destinationId,
                askedOriginId: params.askedOriginId, askedDestinationId: params.askedDestinationId)
        case .activeRide:
            guard let route = environment.liveRide.ride.route ?? lastRideRoute, let first = route.trains.first,
                let last = route.trains.last
            else { return nil }
            return Params(
                route: route, originId: String(first.originStationId), destinationId: String(last.destinationStationId))
        }
    }

    private var rideRoute: RouteItem? { environment.liveRide.ride.route }

    /// Another station's train: the list's banner texts, naming the open stations and the searched ones
    private func alternativeTexts(_ params: Params) -> AlternativeRunTexts? {
        guard let askedOriginId = params.askedOriginId, let askedDestinationId = params.askedDestinationId else {
            return nil
        }
        return AlternativeRunTexts(
            AlternativeStations(originId: params.originId, destinationId: params.destinationId),
            originId: askedOriginId, destinationId: askedDestinationId, stations: environment.stations,
            language: language)
    }

    private static let stripFade = Animation.easeInOut(duration: 0.28)

    /// Route details in the map layout; the live ride, presented over it, keeps its own buttons
    private var showsActionsInStrip: Bool { kind == .routeDetails && sideStrip != nil }

    /// What the refresh follows: a new route, change station or ride state starts it over
    private struct PollKey: Hashable {
        var departure: Date
        var trainNumbers: [Int]
        var viaStationId: String?
        var originId: String
        var destinationId: String
        var isRide: Bool
    }

    private func pollKey(_ params: Params, isRide: Bool) -> PollKey {
        PollKey(
            departure: params.route.departureTime, trainNumbers: params.route.trainNumbers,
            viaStationId: params.route.viaStationId, originId: params.originId, destinationId: params.destinationId,
            isRide: isRide)
    }

    // MARK: Content

    private func content(_ params: Params) -> some View {
        let isRide = RouteItem.isSameRoute(rideRoute, params.route)
        let key = pollKey(params, isRide: isRide)
        // The ride's route has the latest data; otherwise the refreshed one
        let route =
            isRide ? (rideRoute ?? params.route) : (fresh?.key == key ? fresh?.details.route : nil) ?? params.route
        let progress = route.rideProgress(at: now, enabled: isRide)
        let busesArrival = destinationArrival(route)
        let busesKey = busesArrival.flatMap(stationBusesKey)
        let busesState = buses?.key == busesKey ? buses?.state : nil
        let stationBuses = busesState?.data
        // Failed with nothing to show, and not trying again
        let busesFailed = busesState.map { $0.data == nil && $0.error != nil && !$0.isFetching } ?? false

        return RouteDetailsView(
            route: route, originId: params.originId, destinationId: params.destinationId,
            alternativeTexts: alternativeTexts(params),
            isActiveRide: kind == .activeRide, isRideOnThisRoute: isRide, stopStates: progress.stations,
            showsThemeBackground: environment.settings.settings.showThemeBackground,
            now: now,
            buses: busesArrival.map {
                BusLines.summary(
                    stationBuses, arrival: $0.time, now: now,
                    favorites: environment.busFavorites.lines(stationId: $0.stationId), failed: busesFailed)
            } ?? .hidden,
            busesActions: busesActions(busesKey),
            trainPictures: trainPictures, viewer: viewer,
            onOpenOvertaking: { Task { await openOvertakingRoute(route, params) } },
            onChangeStation: { changeStation(route, after: $0, tipShown: $1, params: params, isRide: isRide) }
        ) {
            bottomBar(route: route, isRide: isRide, progress: progress)
        }
        .transparentOverPhotoBar(overPhoto: !isSplitDetail)
        .toolbar { if kind == .routeDetails, !showsActionsInStrip { menu(route, params) } }
        .onChange(
            of: StripKey(route: route, hasRecurringRide: hasRecurringRide(route, params), isRide: isRide),
            initial: true
        ) {
            guard showsActionsInStrip, let sideStrip else { return }
            // While riding this route, the live panel takes Start Ride's place
            let startRide =
                isRide || !environment.ride.canRunLiveActivities
                ? nil
                : StripStartRide(
                    route: route, onStart: { startRide(route) },
                    onDisabledTap: { explainBlockedRide(route, showsAlert: false) })
            // Arriving, they fade in as the screen slides over; later refreshes swap them in place
            withAnimation(sideStrip.actions.isEmpty ? Self.stripFade.delay(0.12) : nil) {
                sideStrip.actions = stripActions(route, params)
                sideStrip.startRide = startRide
            }
        }
        .onDisappear {
            guard showsActionsInStrip, let sideStrip else { return }
            withAnimation(Self.stripFade) {
                sideStrip.actions = []
                sideStrip.startRide = nil
            }
        }
        .toastHost(toasts)
        .screenAlert($alert)
        .sheet(item: $calendarRequest) { request in
            CalendarEventEditor(draft: request.draft) { _ in calendarRequest = nil }.ignoresSafeArea()
        }
        .routeShareSheet($shareRequest)
        .trainViewer(viewer, language: language)
        .onChange(of: viewer.opened != nil) { _, isOpen in
            guard isOpen else { return }
            environment.telemetry.track("train_viewer_opened")
            haptics.impactLight += 1
        }
        .haptics(haptics)
        .userActivity(WebsiteActivity.activityType, isActive: true) { activity in
            guard
                let handoff = WebsiteActivity.route(
                    originId: params.originId, destinationId: params.destinationId, time: route.departureTime,
                    trainNumbers: route.trainNumbers, viaStationId: route.viaStationId, language: language,
                    stations: environment.stations)
            else { return }
            activity.title = handoff.title
            activity.webpageURL = handoff.webpageURL
            activity.userInfo = handoff.userInfo
            activity.isEligibleForHandoff = true
            activity.isEligibleForSearch = false
        }
        .task(id: key) { await poll(params, key: key) }
        .task(id: busesKey) { await observeBuses(busesKey) }
        .task(
            id: [VoucherHelpers.voucherTrain(of: route)?.trainNumber, environment.featureFlags.vouchersEnabled]
                as [AnyHashable?]
        ) {
            await voucher.load(VoucherHelpers.voucherTrain(of: route), environment: environment)
        }
        .task {
            // RN re-reads the clock every minute
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                now = .now
            }
        }
        .onChange(of: route) { now = .now }
        .onChange(of: progress.minutesLeft) { _, minutes in if let minutes { lastMinutesLeft = minutes } }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            now = .now
            installedTransitApps = BusOpener.installedApps()
            environment.ride.refreshAuthorization()
        }
        .onChange(of: environment.ride.startFailures) {
            toasts.show(Localized.string("ride.error"), preset: .error, duration: 3)
        }
        .onChange(of: rideRoute, initial: true) { _, route in if let route { lastRideRoute = route } }
        .onAppear {
            installedTransitApps = BusOpener.installedApps()
            environment.ride.refreshAuthorization()
        }
    }

    /// Route details refreshes its route every minute; a ride's route is refreshed into the ride (`useRideRoute`)
    private func poll(_ params: Params, key: PollKey) async {
        let route = key.isRide ? (rideRoute ?? params.route) : params.route
        let observation = await environment.routes.details(
            of: route, originId: params.originId, destinationId: params.destinationId)
        for await state in observation {
            guard let details = state.data else { continue }
            if key.isRide {
                environment.ride.updateRoute(details.route)
            } else {
                fresh = (key, details)
            }
        }
    }

    // MARK: Buses

    /// The last train's arrival at the destination station, delay included
    private func destinationArrival(_ route: RouteItem) -> (stationId: Int, time: Date)? {
        guard let train = route.trains.last else { return nil }
        let delay = train.displayedStationDelay(at: train.destinationStationId)
        return (train.destinationStationId, train.arrivalTime.addingTimeInterval(TimeInterval(delay) * 60))
    }

    /// What to ask the server for the destination station's buses: from the arrival there. Nil for a train that
    /// arrived long ago or is days away, which has no buses to show.
    private func stationBusesKey(_ arrival: (stationId: Int, time: Date)) -> StationBusesKey? {
        guard let time = BusLines.askTime(arrival: arrival.time, now: now) else { return nil }
        return StationBusesKey(stationId: arrival.stationId, time: time, language: language)
    }

    /// Follows the buses while the screen shows, refreshed every minute
    private func observeBuses(_ key: StationBusesKey?) async {
        guard let key else { return }
        let api = BusesAPI(client: environment.api)
        let observation = await environment.queryClient.observe(key, options: .stationBuses) {
            try await api.getBuses(stationId: key.stationId, time: key.time, language: key.language)
        }
        for await state in observation { buses = (key, state) }
    }

    private func openBuses(_ key: StationBusesKey) {
        haptics.impactLight += 1
        router.open(.buses(stationId: key.stationId, time: key.time))
    }

    /// The board, and a starred line opened in place: the line in another app
    private func busesActions(_ key: StationBusesKey?) -> RouteBusesActions {
        let settings = environment.settings.settings
        let opener = BusOpener(environment: environment, language: language)
        return RouteBusesActions(
            transitApp: settings.busTransitApp,
            installedTransitApps: installedTransitApps,
            onOpenBoard: { if let key { openBuses(key) } },
            onExpand: {
                haptics.impactLight += 1
                environment.telemetry.track("bus_row_expanded")
            },
            onOpenLine: opener.open)
    }

    // MARK: Bottom bar

    @ViewBuilder
    private func bottomBar(route: RouteItem, isRide: Bool, progress: RideProgress) -> some View {
        let ride = environment.ride
        let voucherTrain = VoucherHelpers.voucherTrain(of: route)
        let voucherState = voucherTrain.flatMap { voucher.state(for: $0, vouchers: environment.vouchers.vouchers) }
        if isRide {
            VStack(spacing: 0) {
                // Train composition and vouchers matter most while riding, so their actions ride above the panel
                GlassEffectContainer {
                    HStack(spacing: Spacing[3]) {
                        if let voucherTrain, let voucherState { voucherButton(voucherTrain, voucherState) }
                        // The split layout shows the cars under the timeline; the map layout has it in the side strip
                        if !isSplitDetail, !showsActionsInStrip { trainInfoButton(route) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 18)
                .padding(.bottom, Spacing[3])
                livePanel(route: route, progress: progress)
            }
            .transition(.move(edge: .bottom))
        } else if isSplitDetail, ride.canRunLiveActivities || voucherState != nil {
            splitActionBar(route: route, voucherTrain: voucherTrain, voucherState: voucherState)
                .transition(.move(edge: .bottom))
        } else if (ride.canRunLiveActivities && !showsActionsInStrip) || voucherState != nil {
            GlassEffectContainer {
                HStack(spacing: Spacing[3]) {
                    if let voucherTrain, let voucherState { voucherButton(voucherTrain, voucherState) }
                    // The map layout floats these over the map and the side strip
                    if ride.canRunLiveActivities, !showsActionsInStrip {
                        if !isSplitDetail { trainInfoButton(route) }
                        startRideButton(route)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 18)
            .padding(.bottom, 12)
            .transition(.move(edge: .bottom))
        }
    }

    /// The split layout's actions: a centered row with Start Ride as wide as it allows, over a fade so the stops
    /// scrolling under it don't collide with it, and why it's not available yet
    private func splitActionBar(route: RouteItem, voucherTrain: Train?, voucherState: VoucherButtonState?) -> some View {
        let availableAt = rideAvailableAt(route)
        return VStack(spacing: 6) {
            GlassEffectContainer {
                HStack(spacing: Spacing[3]) {
                    if let voucherTrain, let voucherState { voucherButton(voucherTrain, voucherState) }
                    if environment.ride.canRunLiveActivities { startRideButton(route, fillsWidth: true) }
                }
            }
            if let availableAt {
                Text(NativeStrings.string("split.rideAvailableAt", time(availableAt)))
                    .font(theme.labelFont(size: 13))
                    .foregroundStyle(theme.colors.dim)
            }
        }
        .frame(maxWidth: 380)
        .padding(.horizontal, Spacing[4])
        .padding(.top, Spacing[5])
        .padding(.bottom, Spacing[3])
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(
                stops: [
                    .init(color: theme.colors.background.color.opacity(0), location: 0),
                    .init(color: theme.colors.background.color.opacity(0.92), location: 0.35),
                ], startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        }
    }

    /// Start Ride opens an hour before the (delayed) departure; nil once it's open or the route is over
    private func rideAvailableAt(_ route: RouteItem) -> Date? {
        guard environment.ride.canRunLiveActivities else { return nil }
        let opens = route.departureTime.addingTimeInterval(TimeInterval(route.delay - 60) * 60)
        return opens > now ? opens : nil
    }

    private func livePanel(route: RouteItem, progress: RideProgress) -> some View {
        let ride = environment.liveRide.ride
        let alarm = ride.arrivalAlarm
        let nextAlarm = alarm.flatMap { ArrivalAlarmHelpers.nextStop($0.stops, now: now) }
        return LiveRidePanel(
            progressText: progressText(progress),
            alarmText: nextAlarm.map { Localized.string("ride.alarmSetFor", time($0.fireDate)) },
            isStarting: ride.id == nil,
            onStop: stopRide
        ) {
            ArrivalAlarmMenu(
                alarm: alarm, nextAlarmTime: nextAlarm.map { time($0.fireDate) },
                stopOptions: ArrivalAlarmHelpers.stopOptions(
                    route: route, chosen: ride.arrivalAlarmStops, rang: ride.arrivalAlarmRangStops, now: now),
                stopTitle: { Stations.app.name(route.trains[$0].destinationStationId, language) },
                onLeadMinutes: { minutes in
                    haptics.impactLight += 1
                    Task { showAlarmResult(await environment.arrivalAlarms.enable(leadMinutes: minutes), minutes) }
                },
                onToggleStop: { train in
                    haptics.impactLight += 1
                    Task {
                        let result = await environment.arrivalAlarms.toggleStop(train: train)
                        if let result, let lead = environment.liveRide.ride.arrivalAlarm?.leadMinutes {
                            showAlarmResult(result, lead)
                        }
                    }
                },
                onTurnOff: { Task { await environment.arrivalAlarms.disable() } })
        }
    }

    /// `LiveRideSheet`'s countdown
    private func progressText(_ progress: RideProgress) -> String {
        let minutes = progress.minutesLeft ?? lastMinutesLeft
        // Until the ride's leg is known, don't guess between "departs" and "arrives"
        guard environment.liveRide.ride.id != nil, progress.state.status != .loading else {
            return Localized.string("ride.activatingRide")
        }
        switch progress.state.status {
        case .inTransit where minutes < 2: return Localized.string("ride.trainArriving")
        case .inTransit: return Localized.string("ride.arrivingIn", minutes)
        case .arrived: return Localized.string("ride.arrived")
        case .waitForTrain where minutes < 1, .inExchange where minutes < 1: return Localized.string("ride.departsNow")
        default: return Localized.string("ride.departsIn", minutes)
        }
    }

    // MARK: Buttons

    private func trainInfoButton(_ route: RouteItem) -> some View {
        TrainInfoButton(hasWagonData: hasWagonData(route)) { openTrainInfo(route) }
    }

    private func hasWagonData(_ route: RouteItem) -> Bool {
        route.trains.contains { !($0.visaWagonData?.wagons.isEmpty ?? true) }
    }

    /// The downloaded ones, for the way the trains on the screen run: the way the text reads
    private var trainPictures: [String: TrainPicture] {
        environment.trainPictures.current(runsLeft: layoutDirection == .rightToLeft)
    }

    /// The current train up close where every train of the route has a picture, and the sheet with all of them otherwise
    private func openTrainInfo(_ route: RouteItem) {
        guard hasWagonData(route) else {
            alert = ScreenAlert(
                title: Localized.string("routeDetails.trainInformation"),
                message: Localized.string("routeDetails.noTrainDetails"))
            return
        }
        if route.trains.allSatisfy({ viewer.cards[$0.trainNumber] != nil }) {
            viewer.open(route.trains[route.currentTrainIndex(at: .now)], pictures: trainPictures)
            return
        }
        environment.telemetry.track("train_info_sheet_opened")
        haptics.impactLight += 1
        environment.navigationParams.setTrainInfo(route.trains, initialIndex: route.currentTrainIndex(at: .now))
        router.open(.trainInfo)
    }

    private func voucherButton(_ train: Train, _ state: VoucherButtonState) -> some View {
        VoucherButton(state: state) {
            let held = environment.vouchers.vouchers.vouchers(for: VoucherHelpers.trip(of: train)).first
            if held == nil, state.isSoldOut {
                alert = ScreenAlert(title: state.title, message: Localized.string("voucher.soldOut"))
                return
            }
            haptics.impactLight += 1
            if let held {
                router.open(.voucher(.ticket(code: held.confirmationCode)))
            } else {
                environment.navigationParams.voucherTrain = train
                router.open(.voucher(.order))
            }
        }
        .onAppear {
            if !state.isBooked, !state.isSoldOut { environment.telemetry.track("voucher_offer_shown") }
        }
    }

    private func startRideButton(_ route: RouteItem, fillsWidth: Bool = false) -> some View {
        StartRideButton(
            isLoading: environment.ride.isLoading, isDisabled: StartRideBlock.of(route, ride: environment.ride) != nil,
            onStart: { startRide(route) }, onDisabledTap: { explainBlockedRide(route) }, fillsWidth: fillsWidth)
    }

    /// An alert says why Start Ride is off; the map layout's tooltip says it itself (`showsAlert` false)
    private func explainBlockedRide(_ route: RouteItem, showsAlert: Bool = true) {
        haptics.error += 1
        let block = StartRideBlock.of(route, ride: environment.ride) ?? .future
        if showsAlert {
            alert = ScreenAlert(
                title: block.title, message: block.message,
                action: block == .activitiesDisabled ? .openSettings : .ok)
        }
        environment.telemetry.track("start_live_ride_disabled_press", ["reason": block.telemetryReason])
    }

    // MARK: Actions

    private func startRide(_ route: RouteItem) {
        // An active ride asks first; starting the new one stops it
        if let activeId = environment.liveRide.ride.id {
            alert = ScreenAlert(
                title: Localized.string("ride.rideExistsTitle"), message: Localized.string("ride.rideExistsMessage"),
                action: .confirm(Localized.string("ride.startNewRide")) {
                    Task {
                        await environment.ride.stop(rideId: activeId)
                        startRide(route)
                    }
                })
            return
        }
        haptics.success += 1
        let rideCount = environment.liveRide.ride.rideCount
        environment.ride.start(route)
        environment.telemetry.track("start_live_ride")
        // The count goes up once the ride started, so this prompts on the 4th ride
        if StoreReview.shouldPromptOnRideStart(rideCountBeforeStart: rideCount) {
            requestReview()
            environment.telemetry.track("start_live_ride_in_app_review_prompt")
        }
    }

    private func stopRide() {
        if let id = environment.liveRide.ride.id {
            Task { await environment.ride.stop(rideId: id) }
        }
        environment.telemetry.track("stop_live_ride")
        if kind == .activeRide, let modal = router.modals.first(where: { $0.root == .activeRide }) {
            router.dismiss(modal.id)
        }
    }

    /// `RouteExchangeDetails`' button: blocked during the ride, otherwise the picker of the other change stations
    private func changeStation(_ route: RouteItem, after index: Int, tipShown: Bool, params: Params, isRide: Bool) {
        guard index + 1 < route.trains.count else { return }
        if isRide {
            alert = ScreenAlert(
                title: Localized.string("ride.changeStationBlockedTitle"),
                message: Localized.string("ride.changeStationBlockedMessage"))
            return
        }
        let first = route.trains[index]
        let second = route.trains[index + 1]
        let alternatives = ChangeStations.alternativeChangeStations(first, second)
        let currentId = String(first.destinationStationId)
        // In the order the first train reaches them
        let runOrder = first.routeStations.map { String($0.stationId) }
        let stationIds = ([currentId] + alternatives).sorted {
            (runOrder.firstIndex(of: $0) ?? -1) < (runOrder.firstIndex(of: $1) ?? -1)
        }
        let changes = ChangeStations.easyPlatformChanges(first, second, stationIds: stationIds)
        func ids(_ change: PlatformChange) -> String {
            stationIds.filter { changes[$0] == change }.joined(separator: ",")
        }
        haptics.impactLight += 1
        environment.telemetry.track("change_station_btn_press", ["tip_shown": tipShown])
        ChangeStationTip().invalidate(reason: .actionPerformed)
        // Warms the picker, so picking a station doesn't wait on the multi-leg search
        Task {
            await environment.routes.prefetchChangeStations(
                for: route, originId: params.originId, destinationId: params.destinationId, stationIds: alternatives)
        }
        router.open(
            .selectStation(
                SelectStationParams(
                    selectionType: "via", stationIds: stationIds.joined(separator: ","), currentStationId: currentId,
                    trainStartId: ChangeStations.trainStartStation(second), samePlatformIds: ids(.same),
                    acrossPlatformIds: ids(.across))))
    }

    /// The later, faster train in this screen, from the day the refresh fetched or a new search
    private func openOvertakingRoute(_ route: RouteItem, _ params: Params) async {
        guard let target = route.overtakenBy, let first = route.trains.first, let last = route.trains.last else { return }
        func find(_ routes: [RouteItem]) -> RouteItem? {
            routes.first { $0.departureTime == target.departureTime && $0.trainNumbers == target.trainNumbers }
        }
        var next = find(fresh?.details.dayRoutes ?? [])
        if next == nil {
            let (date, hour) = RouteSearch.apiDateAndHour(target.departureTime)
            let routes = try? await environment.routeAPI.getRoutes(
                originId: String(first.originStationId), destinationId: String(last.destinationStationId), date: date,
                hour: hour, viaStation: route.viaStationId)
            next = find(routes ?? [])
        }
        guard var next else { return }
        next.viaStationId = route.viaStationId
        environment.navigationParams.routeDetails = RouteDetailsParams(
            route: next, originId: params.originId, destinationId: params.destinationId,
            askedOriginId: params.askedOriginId, askedDestinationId: params.askedDestinationId)
    }

    // MARK: Menu

    @ToolbarContentBuilder
    private func menu(_ route: RouteItem, _ params: Params) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu(Localized.string("routes.routeActions"), systemImage: "ellipsis") {
                ForEach(menuActions(route, params, inStrip: false)) {
                    Button($0.title, systemImage: $0.systemImage, action: $0.action)
                }
            }
            // RN's bar item and the menu's icons are white over the photo, like the back button, not the accent
            .tint(.white)
            .accessibilityIdentifier("route-details-menu")
        }
    }

    /// The unfolded Duo's side strip: share and train info as their own buttons, and the rest in a menu
    /// Train info only when there's a composition to show, rather than a button that explains there isn't
    private func stripActions(_ route: RouteItem, _ params: Params) -> [BarAction] {
        let trainInfo = BarAction(
            id: "trainInfo", title: Localized.string("routeDetails.trainInformation"), systemImage: "info.circle"
        ) { openTrainInfo(route) }
        return [shareAction(route, params)] + (hasWagonData(route) ? [trainInfo] : [])
            + [
                BarAction(
                    id: "more", title: Localized.string("routes.routeActions"), systemImage: "ellipsis",
                    menu: menuActions(route, params, inStrip: true))
            ]
    }

    private func menuActions(_ route: RouteItem, _ params: Params, inStrip: Bool) -> [BarAction] {
        let calendar = BarAction(
            id: "calendar", title: Localized.string("routeDetails.addToCalendar"), systemImage: "calendar"
        ) {
            environment.telemetry.track("add_route_to_calendar")
            if let draft = RouteSharing.calendarEvent(for: route, language: language, stations: environment.stations) {
                calendarRequest = CalendarRequest(draft: draft)
            }
        }
        let fares = BarAction(id: "fares", title: Localized.string("fares.title"), systemImage: "shekelsign.circle") {
            haptics.impactMedium += 1
            router.open(.fares(originId: params.originId, destinationId: params.destinationId))
        }
        let recurring = BarAction(
            id: "recurring",
            title: Localized.string(
                hasRecurringRide(route, params) ? "recurringRides.menuEdit" : "recurringRides.menuAction"),
            systemImage: "repeat"
        ) {
            environment.telemetry.track("recurring_ride_sheet_opened")
            router.open(
                .recurringRide(
                    RecurringRideParams(
                        originId: params.originId, destinationId: params.destinationId,
                        viaStationId: route.viaStationId.flatMap { Int($0) }.map(String.init),
                        departureAt: IsraelTime.legacyMillis(of: route.departureTime).map { String(Int64($0)) })))
        }
        if inStrip { return [calendar, fares, recurring] }
        return [shareAction(route, params), calendar, fares, recurring]
    }

    private func shareAction(_ route: RouteItem, _ params: Params) -> BarAction {
        BarAction(id: "share", title: NativeStrings.string("menu.share"), systemImage: "square.and.arrow.up") {
            share(route, params)
        }
    }

    /// What the strip's actions show or capture; publishing again when it changes keeps them current
    private struct StripKey: Equatable {
        var route: RouteItem
        var hasRecurringRide: Bool
        var isRide: Bool
    }

    private func share(_ route: RouteItem, _ params: Params) {
        haptics.impactMedium += 1
        shareRequest = RouteShareRequest(
            route: route, originId: params.originId, destinationId: params.destinationId, language: language,
            stations: environment.stations)
    }

    private func hasRecurringRide(_ route: RouteItem, _ params: Params) -> Bool {
        guard let originId = Int(params.originId), let destinationId = Int(params.destinationId) else { return false }
        let trip = RecurringTrip(
            originId: originId, destinationId: destinationId, viaStationId: route.viaStationId.flatMap { Int($0) },
            departureTime: ClockFormat.time(route.departureTime, use12Hour: false))
        return environment.recurringRides.state.findRide(
            trip, date: VoucherHelpers.voucherDate(departure: route.departureTime)) != nil
    }

    // MARK: Alerts

    /// `showEnableArrivalAlarmResult`
    private func showAlarmResult(_ result: EnableArrivalAlarmResult, _ leadMinutes: Int) {
        switch result {
        case .tooLate:
            alert = ScreenAlert(
                title: Localized.string("ride.alarmTooLateTitle"),
                message: Localized.string("ride.alarmTooLateMessage", leadMinutes))
        case .denied:
            alert = ScreenAlert(
                title: Localized.string("ride.alarmDeniedTitle"), message: Localized.string("ride.alarmDeniedMessage"),
                action: .openSettings)
        case .enabledWithoutUpdates:
            alert = ScreenAlert(
                title: Localized.string("ride.alarmNoUpdatesTitle"),
                message: Localized.string("ride.alarmNoUpdatesMessage"), action: .openSettings)
        case .failed:
            alert = ScreenAlert(title: Localized.string("ride.alarmFailed"))
        case .enabled, .superseded:
            break
        }
    }

    private func time(_ date: Date) -> String {
        ClockFormat.time(date, use12Hour: uses12HourClock)
    }
}

/// Counters whose changes play RN's `HapticFeedback.trigger` calls
struct HapticTriggers: Equatable {
    var impactLight = 0
    var impactMedium = 0
    var success = 0
    var error = 0
}

extension View {
    func haptics(_ triggers: HapticTriggers) -> some View {
        haptic(.impactLight, trigger: triggers.impactLight)
            .haptic(.impactMedium, trigger: triggers.impactMedium)
            .haptic(.success, trigger: triggers.success)
            .haptic(.error, trigger: triggers.error)
    }
}
