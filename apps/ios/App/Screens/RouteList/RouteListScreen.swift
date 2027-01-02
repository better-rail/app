import BetterRailKit
import BetterRailUI
import SwiftUI

/// `route-list-screen.tsx`: the routes between two stations from the requested time on, under the origin's photo and
/// the station pills. The header's star saves the route as a favorite and its menu opens the fares, the stations' cards and the filters.
/// Changing a station (a pill, the swap button) searches again at the same time, as RN's `setParams`.
struct RouteListScreen: View {
    let params: RouteListParams

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appTheme) private var theme
    @State private var originId: String
    @State private var destinationId: String
    @State private var toasts = ToastPresenter()
    @State private var favoriteAdds = 0
    @State private var favoriteRemovals = 0
    @State private var sheetOpens = 0

    init(params: RouteListParams) {
        self.params = params
        _originId = State(initialValue: params.originId)
        _destinationId = State(initialValue: params.destinationId)
    }

    private var favoriteId: String { FavoriteRoute.routeId(originId: originId, destinationId: destinationId) }

    var body: some View {
        let isFavorite = environment.favorites.isFavorite(id: favoriteId)
        let filterCount = environment.settings.settings.activeFilterCount
        VStack(spacing: 0) {
            StationHeader(
                originId: originId, destinationId: destinationId, isEditable: true,
                onSelectOrigin: { router.open(.selectStation(SelectStationParams(selectionType: "origin"))) },
                onSelectDestination: { router.open(.selectStation(SelectStationParams(selectionType: "destination"))) },
                onSwap: swap
            )
            .pinned(as: .routeList)
            RouteListResults(
                originId: originId, destinationId: destinationId, params: params,
                dateType: environment.planner.dateType, routes: environment.routes,
                cached: environment.planner.prefetched(
                    originId: originId, destinationId: destinationId, time: params.time)
            )
            .id("\(originId)-\(destinationId)")
            // The full-strength art, outside the station pair's identity so it survives a station change
            .background {
                ThemeBackground(isVisible: environment.settings.settings.showThemeBackground, fade: .none)
                    .ignoresSafeArea(edges: [.horizontal, .bottom])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.background)
        .transparentOverPhotoBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: toggleFavorite) {
                    Image(systemName: "star")
                        .foregroundStyle(isFavorite ? Palette.orangeMuted.color : .white)
                }
                .accessibilityLabel(Localized.string("favorites.title"))
                .accessibilityAddTraits(isFavorite ? .isSelected : [])
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(Localized.string("fares.title"), systemImage: "shekelsign") {
                        sheetOpens += 1
                        router.open(.fares(originId: originId, destinationId: destinationId))
                    }
                    Button(NativeStrings.string("station.info"), systemImage: "info.circle") {
                        sheetOpens += 1
                        environment.telemetry.track("route_stations_opened", ["source": "route_list"])
                        router.open(.routeStations(originId: originId, destinationId: destinationId))
                    }
                    // A toggle draws the menu item's "on" state; choosing it only opens the sheet
                    Toggle(
                        isOn: Binding(
                            get: { filterCount > 0 },
                            set: { _ in
                                sheetOpens += 1
                                router.open(.filter)
                            })
                    ) {
                        Label(
                            filterCount > 0
                                ? "\(Localized.string("routes.filter")) (\(filterCount))"
                                : Localized.string("routes.filter"),
                            systemImage: "line.3.horizontal.decrease")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.white)
                        // RN's badge is the filter icon's orange, not the system red, which reads as an alert
                        .overlay(alignment: .topTrailing) {
                            if filterCount > 0 { FilterCountBadge(count: filterCount) }
                        }
                }
                // RN's menu draws its icons in the label color, not the tint
                .tint(.primary)
                .accessibilityLabel(Localized.string("routes.routeActions"))
                .accessibilityValue(filterCount > 0 ? "\(filterCount)" : "")
            }
        }
        .toastHost(toasts)
        .haptic(.impactMedium, trigger: favoriteAdds)
        .haptic(.impactLight, trigger: favoriteRemovals)
        .haptic(.impactMedium, trigger: sheetOpens)
        .onChange(of: environment.settings.routePlan, initial: true) { _, plan in follow(plan) }
    }

    private func toggleFavorite() {
        if environment.favorites.isFavorite(id: favoriteId) {
            favoriteRemovals += 1
            // An "Added" toast still up goes back at once
            toasts.dismiss()
            try? environment.favorites.remove(id: favoriteId)
            environment.telemetry.track("favorite_route_removed")
        } else {
            // Fully open for 2.3s, after its ~0.65s entrance
            toasts.show(
                Localized.string("favorites.added"), preset: .symbol("star.fill", Palette.orangeMuted.color), duration: 2.95)
            favoriteAdds += 1
            try? environment.favorites.add(FavoriteRoute(originId: originId, destinationId: destinationId))
            environment.telemetry.track("favorite_route_added")
        }
    }

    /// This list's own stations swap, and the planner follows
    private func swap() {
        let (origin, destination) = (destinationId, originId)
        Task {
            // RN lets the pills' press animation start first
            try? await Task.sleep(for: .milliseconds(50))
            try? environment.settings.setRoutePlan(RoutePlan(originId: origin, destinationId: destination))
            originId = origin
            destinationId = destination
        }
    }

    /// A station picked in select station searches again, and a list opened with other stations than the planner's takes
    /// the planner's (RN's `setParams` effect, which also runs on mount)
    private func follow(_ plan: RoutePlan) {
        guard let origin = plan.originId, let destination = plan.destinationId,
            origin != originId || destination != destinationId
        else { return }
        originId = origin
        destinationId = destination
    }
}

/// The active filters' count on the menu button: RN's orange badge with black 12pt semibold digits
private struct FilterCountBadge: View {
    let count: Int

    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        Text("\(count)")
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(Palette.black.color)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Palette.orange.color, in: .capsule)
            .fixedSize()
            .offset(x: layoutDirection == .rightToLeft ? -13 : 13, y: -16)
            .dynamicTypeSize(...DynamicTypeSize.large)
            .accessibilityHidden(true)
    }
}

/// One station pair's results (`RouteListResults`), started over when the stations change
private struct RouteListResults: View {
    let originId: String
    let destinationId: String
    let params: RouteListParams
    let dateType: DateType

    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.toastPresenter) private var toasts
    @Environment(\.appTheme) private var theme
    @State private var model: RouteListModel
    @State private var network = NetworkMonitor()
    @State private var calendarRequest: CalendarRequest?
    @State private var shareRequest: RouteShareRequest?
    @State private var calendarTaps = 0
    @State private var topDay: Date?
    @State private var recordedSearch = false
    @State private var handledTrip = false
    /// Goes up on reconnect, to search a website trip again
    @State private var tripAttempt = 0
    @State private var width: CGFloat = 0
    /// The network's status, for a disruption on this route's lines; nil until it is known, and for good where the
    /// server has none
    @State private var serviceStatus: ServiceStatusSnapshot?
    @State private var disruptionTaps = 0

    init(
        originId: String, destinationId: String, params: RouteListParams, dateType: DateType, routes: RouteRepository,
        cached: RouteSearchResult?
    ) {
        self.originId = originId
        self.destinationId = destinationId
        self.params = params
        self.dateType = dateType
        _model = State(
            initialValue: RouteListModel(
                originId: originId, destinationId: destinationId, time: params.time, enableQuery: params.enableQuery,
                routes: routes, cached: cached))
    }

    /// `-ForceDisruptions YES` (Debug): the preview fixture's disruptions, on any route
    private static var forcedDisruptions: [UserDisruption]? {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "ForceDisruptions") else { return nil }
        return UserLines.disruptions(
            in: StatusFixtures.snapshot,
            routes: [
                UserRoute(originId: "9800", destinationId: "5900"), UserRoute(originId: "5000", destinationId: "6300"),
            ])
        #else
        return nil
        #endif
    }

    var body: some View {
        let settings = environment.settings.settings
        let data = model.data
        // Grouped after filtering, so a hidden train between two runs of another station's night trains joins them
        let display = RouteList.groupAlternatives(
            RouteList.filter(data, hideSlowTrains: settings.hideSlowTrains, maxChanges: settings.maxChanges))
        let allHiddenByFilter = data.contains { $0.route != nil } && display.isEmpty
        let warning = RouteList.warning(for: model.results)
        let disruptions = Self.forcedDisruptions ?? UserLines.disruptions(
            in: serviceStatus, routes: [UserRoute(originId: originId, destinationId: destinationId)])

        ZStack(alignment: .top) {
            if !display.isEmpty {
                list(display, settings: settings)
            } else if !network.isReachable && !model.isLoading && data.isEmpty {
                RouteListError(kind: .noInternet)
            } else if network.isReachable && !model.isLoading && model.error != nil && !model.noTrainsFound
                && data.isEmpty
            {
                RouteListError(kind: .requestError)
            } else if model.isLoading && data.isEmpty {
                ProgressView()
                    .controlSize(.large)
                    .tint(.gray)
                    .padding(.top, Spacing[6])
            } else if model.noTrainsFound && !model.isLoading && network.isReachable && data.isEmpty {
                NoTrainsFoundMessage(sameStations: originId == destinationId)
            }
            if allHiddenByFilter {
                FilteredTrainsMessage(
                    maxChanges: settings.maxChanges,
                    onlySlowTrains: !RouteList.filter(data, hideSlowTrains: false, maxChanges: settings.maxChanges)
                        .isEmpty,
                    onShowAll: { showAllTrains(data: data, settings: settings) })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // The cards below are glass and float over the list. The strip the system puts behind a bar, across the whole
        // screen, reads as a solid footer under them.
        .scrollEdgeEffectHidden(true, for: .bottom)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: Spacing[2]) {
                if !disruptions.isEmpty {
                    RouteListDisruptionCard(disruptions: disruptions, action: openDisruption)
                }
                if RouteList.showsFallback(model.results) {
                    RouteListWarningBar(
                        title: NativeStrings.string("routes.fallbackTitle"),
                        message: NativeStrings.string("routes.fallbackMessage"), identifier: "route-list-fallback")
                }
                if let warning {
                    let texts = warning.texts(language: language)
                    RouteListWarningBar(title: texts.title, message: texts.message)
                        .id(warning)
                }
            }
        }
        .task {
            for await state in await environment.observeServiceStatus(.serviceStatusGlance) {
                serviceStatus = state.data
            }
        }
        .haptic(.impactLight, trigger: disruptionTaps)
        .onAppear { model.start() }
        .onDisappear { model.pause() }
        .task(id: isTrainInfoPromptDue(settings)) { await presentTrainInfoPrompt(due: isTrainInfoPromptDue(settings)) }
        .task(id: [tripSourceReady, tripAttempt] as [AnyHashable]) { await openTripIfNeeded() }
        .onChange(of: model.results.isEmpty, initial: true) { _, isEmpty in
            // RN counts a search once its results first arrive, once per list, prefetched ones too
            guard !isEmpty, !recordedSearch else { return }
            recordedSearch = true
            try? environment.settings.recordTrainSearch()
        }
        .onChange(of: network.isReachable) { _, reachable in
            // react-query refetches on reconnect
            if reachable, model.error != nil { model.retry() }
            if reachable, tripSourceReady { tripAttempt += 1 }
        }
        .userActivity(WebsiteActivity.activityType, isActive: handoff != nil) { activity in
            guard let handoff else { return }
            activity.title = handoff.title
            activity.webpageURL = handoff.webpageURL
            activity.userInfo = handoff.userInfo
            activity.isEligibleForHandoff = true
            activity.isEligibleForSearch = false
        }
        .sheet(item: $calendarRequest) { request in
            CalendarEventEditor(draft: request.draft) { saved in
                calendarRequest = nil
                if saved {
                    toasts?.show(Localized.string("routes.addedToCalendar"), preset: .done)
                }
            }
            .ignoresSafeArea()
        }
        .routeShareSheet($shareRequest)
        .haptic(.impactMedium, trigger: calendarTaps)
    }

    private func list(_ display: [RouteListItem], settings: AppSettings) -> some View {
        let ride = environment.liveRide.ride.route
        let vouchers = environment.vouchers.vouchers
        let voucherTitle = Localized.string(VoucherHelpers.titleKey(fromStationId: Int(originId)))
        return RouteListView(
            data: display, originId: originId, destinationId: destinationId, stations: environment.stations,
            time: params.time, dateType: dateType, showTrainInfo: settings.showRouteCardHeader,
            hideSlowTrains: settings.hideSlowTrains, maxChanges: settings.maxChanges,
            hourIndexEnabled: settings.showHourIndex,
            showsDashedLines: showsDashedLines,
            loadingDay: model.loadingDay,
            footer: RouteListFooter(
                day: model.nextDay, isLoading: model.isNextDayLoading, isDisabled: model.isFetching,
                action: model.loadNextDay),
            row: { route in
                RouteRowState(
                    isActiveRide: RouteItem.isOnRideTrains(ride: ride, route: route),
                    voucherLabel: VoucherHelpers.routeVoucher(vouchers, route: route) != nil ? voucherTitle : nil)
            },
            onOpen: open,
            onAddToCalendar: addToCalendar,
            onShare: { route in
                // Another station's night train is shared with the stations it runs between
                shareRequest = RouteShareRequest(
                    route: route, originId: route.alternative?.originId ?? originId,
                    destinationId: route.alternative?.destinationId ?? destinationId, language: language,
                    stations: environment.stations)
            },
            onTopDayChange: { topDay = $0 })
    }

    // MARK: Actions

    /// The disruption card: the line's page
    private func openDisruption(_ found: UserDisruption) {
        disruptionTaps += 1
        environment.telemetry.track(
            "service_status_banner_pressed", ["lineId": found.status.lineId, "disruptionId": found.disruption.id])
        router.open(.serviceLine(lineId: found.status.lineId))
    }

    private func open(_ route: RouteItem) {
        // Another station's night train opens between its own stations, which its details then show
        let isAlternative = route.alternative != nil
        environment.navigationParams.routeDetails = RouteDetailsParams(
            route: route, originId: route.alternative?.originId ?? originId,
            destinationId: route.alternative?.destinationId ?? destinationId,
            askedOriginId: isAlternative ? originId : nil, askedDestinationId: isAlternative ? destinationId : nil)
        router.open(.routeDetails)
    }

    private func addToCalendar(_ route: RouteItem) {
        calendarTaps += 1
        environment.telemetry.track("add_route_to_calendar")
        guard let draft = RouteSharing.calendarEvent(for: route, language: language, stations: environment.stations)
        else { return }
        calendarRequest = CalendarRequest(draft: draft)
    }

    private func showAllTrains(data: [RouteListItem], settings: AppSettings) {
        let onlySlow = !RouteList.filter(data, hideSlowTrains: false, maxChanges: settings.maxChanges).isEmpty
        try? environment.settings.update {
            if onlySlow { $0.hideSlowTrains = false } else { $0.maxChanges = nil }
        }
    }

    // MARK: Dashed lines

    /// The cards' dashed lines need room: a width of 360 or more, a font scale of 1.2 or less, and room for the longest
    /// duration or delay text of the newest day
    private var showsDashedLines: Bool {
        let fontScale = Typography.fontScale(dynamicTypeSize)
        let delayText = Localized.string("routes.delayTime")
        let now = Date.now
        let longest =
            model.newestRoutes.flatMap { route in
                let delay = route.currentDelay(at: now)
                return [
                    delay > 0 ? "\(delay) \(delayText)".utf16.count : 0,
                    DurationFormat.route(route.duration, language: language).utf16.count,
                ]
            }.max() ?? 0
        return fontScale <= 1.2 && width >= 360 && (width / fontScale / 30).rounded() >= CGFloat(longest)
    }

    // MARK: Prompts

    /// Once, after the second search, behind the `show-train-info-prompt` flag
    private func isTrainInfoPromptDue(_ settings: AppSettings) -> Bool {
        let flag = environment.featureFlags.value(FeatureFlagSnapshot.showTrainInfoPrompt)
        let isOn =
            switch flag {
            case .bool(let on)?: on
            case .variant(let variant)?: !variant.isEmpty
            case nil: false
            }
        return isOn && settings.trainSearchCount >= AppSettings.trainInfoPromptSearchThreshold
            && !settings.seenTrainInfoPrompt
    }

    private func presentTrainInfoPrompt(due: Bool) async {
        guard due else { return }
        // Waits for the push transition to settle
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        try? environment.settings.update { $0.seenTrainInfoPrompt = true }
        router.open(.trainInfoPrompt)
    }

    // MARK: Website trips

    /// A website link to a trip opens its route details once the requested day loads, while the list is on top
    private var tripSourceReady: Bool {
        guard params.trip != nil, params.enableQuery, !handledTrip, router.top == .routeList(params) else { return false }
        return params.viaStationId != nil || model.states[params.time]?.data != nil
    }

    private func openTripIfNeeded() async {
        guard tripSourceReady, let trip = params.trip else { return }
        let routes: [RouteItem]
        if let via = params.viaStationId {
            // A failure is searched again on reconnect, as react-query refetches
            guard
                let fetched = try? await environment.routes.websiteTrip(
                    originId: originId, destinationId: destinationId, time: params.time, viaStationId: via)
            else { return }
            routes = fetched
        } else {
            routes = model.states[params.time]?.data?.routes ?? []
        }
        // Left, or another screen covered the list, meanwhile
        guard !Task.isCancelled, tripSourceReady else { return }
        // An unavailable trip is handled once too, so a later refresh doesn't open it
        handledTrip = true
        let day = IsraelTime.calendar.startOfDay(for: params.time)
        guard
            var route = routes.first(where: { route in
                IsraelTime.calendar.isDate(route.departureTime, inSameDayAs: day)
                    && route.trainNumbers.map(String.init).joined(separator: "-") == trip
            })
        else { return }
        route.viaStationId = params.viaStationId
        open(route)
    }

    // MARK: Handoff

    private var handoff: WebsiteActivity? {
        WebsiteActivity.route(
            originId: originId, destinationId: destinationId,
            time: WebsiteActivity.routeListTime(day: topDay, searchTime: params.time), language: language,
            stations: environment.stations)
    }
}
