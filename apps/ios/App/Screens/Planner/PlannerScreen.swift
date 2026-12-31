import BetterRailKit
import BetterRailUI
import SwiftUI

/// `planner-screen.tsx`: the root screen. Reads the stations from the route plan and the date from `PlannerState`,
/// prefetches the route list's search while focused, publishes the website's home page for Handoff, and donates the
/// Siri route intent when the rider searches.
struct PlannerScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.sideStrip) private var sideStrip

    @State private var showsDatePicker = false
    @State private var lastActive = Date.now
    /// When the voucher chip last looked at the clock (`useUpcomingVoucher`)
    @State private var now = Date.now
    @State private var resets = 0
    @State private var voucherTaps = 0
    /// The network's status, glanced at for the header's chip; nil until it is known, and for good where the server has
    /// none
    @State private var serviceStatus: ServiceStatusSnapshot?
    @State private var barWidth: CGFloat = 0

    var body: some View {
        @Bindable var planner = environment.planner
        let stations = environment.stations
        let plan = environment.settings.routePlan
        let voucher = environment.vouchers.vouchers.plannerVoucher(rideRoute: environment.ride.route, now: now)

        PlannerContent(
            origin: plan.originId.flatMap { stations[$0] },
            destination: plan.destinationId.flatMap { stations[$0] },
            dateTypeTitle: Localized.string(planner.dateType == .departure ? "plan.leaveAt" : "plan.arriveAt"),
            dateLabel: RelativeDateFormat.plannerLabel(planner.date, now: .now, language: language),
            showsThemeBackground: environment.settings.settings.showThemeBackground,
            showsTitle: sideStrip == nil,
            onSelectStation: selectStation,
            onSwap: swapStations,
            onOpenDatePicker: { showsDatePicker = true },
            onResetDate: resetDate,
            onFind: findRoutes
        )
        .measuresScreenHeight()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .navigationTitle("")
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            // In the map layout the gear and the status moved to the side strip, so the title takes the bar they left,
            // rather than the bar hiding and jumping back as the list pushes
            if sideStrip != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Text(Localized.string("plan.title"))
                        .textPreset(.header)
                        .fixedSize()
                        .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    rideAndVoucher(voucher)
                        .frame(minWidth: 44, alignment: .trailing)
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                // The bar's title, as wide as the bar: items that don't fit side by side it puts away in a menu, its title
                // never
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 0) {
                        PlannerStatusChip(status: serviceStatus, action: openServiceStatus)
                        Spacer(minLength: Spacing[2])
                        // The status shortens to its icon first, and then the voucher
                        HStack(spacing: Spacing[2]) {
                            rideAndVoucher(voucher)
                                .layoutPriority(-1)
                            PlannerSettingsButton(action: openSettings)
                                .padding(.leading, Spacing[1])
                        }
                        .layoutPriority(1)
                        // Lines the gear up with RN's, 16pt from the screen's edge
                        .offset(x: layoutDirection == .rightToLeft ? -1 : 1)
                    }
                    .offset(y: -1.5)
                    .frame(width: barWidth > 0 ? barWidth - 2 * Spacing[4] : nil)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .sheet(isPresented: $showsDatePicker) {
            DatePickerSheet(initialDate: planner.date, dateType: $planner.dateType) { date in
                planner.date = date
            }
        }
        .onAppear {
            sideStrip?.actions = [
                BarAction(
                    id: "service-status", title: Localized.string("serviceStatus.title"),
                    systemImage: "point.topleft.down.to.point.bottomright.curvepath"
                ) {
                    openServiceStatus()
                },
                BarAction(id: "settings", title: Localized.string("settings.title"), systemImage: "gearshape") {
                    openSettings()
                },
            ]
        }
        .onDisappear { sideStrip?.actions = [] }
        .haptic(.impactLight, trigger: resets)
        .haptic(.impactLight, trigger: voucherTaps)
        .task {
            for await state in await environment.observeServiceStatus(.serviceStatusGlance) {
                serviceStatus = state.data
                environment.cachedServiceStatus = state
            }
        }
        .userActivity(WebsiteActivity.activityType, isActive: isFocused, publishHome)
        .task(id: prefetchKey) { await prefetch(prefetchKey) }
        // "Now" stays now while the planner is open, and the search ahead of Find Routes with it
        .task(id: isFocused && scenePhase == .active) {
            guard isFocused, scenePhase == .active else { return }
            while !Task.isCancelled {
                planner.followClock()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .task(id: voucher?.arrivalTime) { await refreshAfterVoucher(voucher) }
        .task(id: environment.settings.status) {
            if environment.settings.status == .ready { try? environment.settings.recordAppInstallIfNeeded() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            // Back after an hour or more, the planned time is stale: start from now again
            if Date.now.timeIntervalSince(lastActive) >= 60 * 60 { planner.date = .now }
            lastActive = .now
            now = .now
        }
    }

    /// Focused as RN's `useIsFocused`: nothing pushed over it and no modal on top
    private var isFocused: Bool { router.path.isEmpty && router.modals.isEmpty }

    private var prefetchKey: PrefetchKey {
        PrefetchKey(
            plan: environment.settings.routePlan, time: environment.planner.date, isNow: environment.planner.isNow,
            isFocused: isFocused)
    }

    // MARK: Actions

    private func selectStation(isOrigin: Bool) {
        router.open(.selectStation(SelectStationParams(selectionType: isOrigin ? "origin" : "destination")))
    }

    private func swapStations(byFling: Bool) {
        try? environment.settings.switchDirection()
        environment.telemetry.track("switch_stations_btn_press")
        if byFling { environment.telemetry.track("switch_stations_fling") }
    }

    private func resetDate() {
        environment.telemetry.track("reset_date_press")
        resets += 1
        environment.planner.date = .now
    }

    private func findRoutes() {
        let plan = environment.settings.routePlan
        guard let originId = plan.originId, let destinationId = plan.destinationId else { return }
        RouteIntentDonation.donate(
            originId: originId, destinationId: destinationId, stations: environment.stations,
            language: environment.settings.language)
        router.open(
            .routeList(
                RouteListParams(
                    originId: originId, destinationId: destinationId, time: environment.planner.searchTime(),
                    enableQuery: true)))
    }

    private func openActiveRide() {
        // Route details' params, which the active ride reads, as RN's chip sets them
        if let route = environment.ride.route, let first = route.trains.first, let last = route.trains.last {
            environment.navigationParams.routeDetails = RouteDetailsParams(
                route: route, originId: String(first.originStationId), destinationId: String(last.destinationStationId))
        }
        router.open(.activeRide)
        environment.telemetry.track("open_live_ride_modal_pressed")
    }

    private func openVoucher(_ voucher: Voucher) {
        voucherTaps += 1
        router.open(.voucher(.ticket(code: voucher.confirmationCode)))
        environment.telemetry.track("voucher_chip_pressed")
    }

    private func openSettings() {
        router.open(.settings(nil))
        environment.telemetry.track("settings_icon_pressed")
    }

    /// The chips of the ride and the next voucher, RN's 8pt apart
    private func rideAndVoucher(_ voucher: Voucher?) -> some View {
        HStack(spacing: Spacing[2]) {
            if environment.ride.route != nil { LiveRideChip(action: openActiveRide) }
            if let voucher {
                UpcomingVoucherChip(
                    voucher: voucher,
                    departure: VoucherHelpers.chipDeparture(
                        voucher.departureTime, now: .now, language: language, use12Hour: uses12HourClock)
                ) { openVoucher(voucher) }
                // The one to shorten
                .layoutPriority(-1)
            }
        }
    }

    private func openServiceStatus() {
        router.open(.serviceStatus)
        environment.telemetry.track("service_status_icon_pressed")
    }

    // MARK: Effects

    private func publishHome(_ activity: NSUserActivity) {
        guard let home = WebsiteActivity.home(language: language) else { return }
        activity.title = home.title
        activity.webpageURL = home.webpageURL
        activity.userInfo = home.userInfo
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
    }

    private struct PrefetchKey: Equatable {
        var plan: RoutePlan
        var time: Date
        /// `time` is "now", which moves on while the planner is open
        var isNow: Bool
        var isFocused: Bool
    }

    /// Prefetches the list's search (with its day fallback) while focused and both stations are set, kept 2 hours
    private func prefetch(_ key: PrefetchKey) async {
        guard key.isFocused, let originId = key.plan.originId, let destinationId = key.plan.destinationId else { return }
        let observation = await environment.routes.prefetchSearch(
            originId: originId, destinationId: destinationId, time: key.time)
        let searchKey = RouteSearchKey(originId: originId, destinationId: destinationId, time: key.time)
        if key.isNow { environment.planner.ranAheadForNow(searchKey) }
        for await state in observation {
            guard let result = state.data else { continue }
            environment.planner.prefetchedSearch = (searchKey, result)
            // An idle planner's "now" moves every two minutes; Find Routes only ever asks for the newest one
            if key.isNow {
                for passed in environment.planner.passedNowSearches(before: searchKey) {
                    await environment.routes.abandonSearch(passed)
                }
            }
        }
        observation.cancel()
    }

    /// Looks at the clock again once the shown voucher drops off, an hour after its train arrives
    private func refreshAfterVoucher(_ voucher: Voucher?) async {
        guard let voucher else { return }
        let expiry = voucher.arrivalTime.addingTimeInterval([Voucher].arrivalGrace + 1)
        try? await Task.sleep(for: .seconds(max(expiry.timeIntervalSinceNow, 0)))
        guard !Task.isCancelled else { return }
        now = .now
    }
}
