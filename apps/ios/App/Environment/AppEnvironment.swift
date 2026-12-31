import BetterRailActivity
import BetterRailAlarm
import BetterRailKit
import BetterRailTracks
import BetterRailUI
import Foundation
import LegacyImport
import Observation
import UIKit
import UserNotifications
import WidgetKit

/// The composition root: owns the stores, the API and query layer and the controllers, and runs the launch sequence.
/// Views get it (and the router) through `.environment`.
@MainActor
@Observable
final class AppEnvironment {
    // Stores
    @ObservationIgnored let settings: SettingsStore
    @ObservationIgnored let favorites: FavoritesStore
    @ObservationIgnored let recentSearches: RecentSearchesStore
    @ObservationIgnored let recurringRides: RecurringRidesStore
    @ObservationIgnored let vouchers: VouchersStore
    @ObservationIgnored let liveRide: LiveRideStore
    @ObservationIgnored let rideHistory: RideHistoryStore
    @ObservationIgnored let busFavorites: BusFavoritesStore
    @ObservationIgnored let bookkeeping: AppBookkeeping
    @ObservationIgnored let planner = PlannerState()
    @ObservationIgnored let navigationParams = NavigationParams()
    /// The stations of the railway catalogue in use; replaced when a refresh downloads newer ones
    private(set) var stations: Stations
    /// Goes up when a refresh changed the catalogue's stations, lines or tracks: what was drawn from them is redrawn
    private(set) var catalogueRevision = 0

    // Services
    @ObservationIgnored let api: APIClient
    @ObservationIgnored let routeAPI: RouteAPI
    @ObservationIgnored let queryClient: QueryClient
    @ObservationIgnored let routes: RouteRepository
    @ObservationIgnored let liveActivities: LiveActivitiesController
    @ObservationIgnored let alarmDevice: SchedulerArrivalAlarmDevice
    @ObservationIgnored let arrivalAlarms: ArrivalAlarms
    @ObservationIgnored let ride: RideSession
    @ObservationIgnored let deviceSync: DeviceSync
    @ObservationIgnored let importer: LegacyImportCoordinator
    @ObservationIgnored let dataReset: DataReset
    @ObservationIgnored let tipJar: TipJar
    @ObservationIgnored let telemetry: Telemetry
    @ObservationIgnored let pushTokens: PushTokens
    /// Keeps the server's station alerts subscription in step with the followed stations; observable for its status
    let stationAlerts: StationAlertsSyncer
    @ObservationIgnored let router = Router()
    @ObservationIgnored let watch = WatchSync()
    @ObservationIgnored let trainPictures = TrainPictures()

    /// The app's language, which the root view's locale, layout direction and string lookups follow
    private(set) var language = AppLanguage.launched
    /// PostHog's flags as last loaded; unknown until the SDK sends them
    var featureFlags = FeatureFlagSnapshot()

    @ObservationIgnored private var links = PendingLinkQueue()
    @ObservationIgnored private var launched = false
    /// The RN ride is resolved and a push-started ride had its chance to be adopted
    @ObservationIgnored private var rideReady = false
    @ObservationIgnored private var deviceSyncStarted = false
    @ObservationIgnored private var stationAlertsStarted = false
    @ObservationIgnored private let catalogueCache = CatalogueCache.appGroup()
    @ObservationIgnored private var catalogueRefresh: Task<Void, Never>?
    @ObservationIgnored private let networkMonitor = NetworkMonitor()
    @ObservationIgnored private var favoritesPublished = false
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    /// Latest service status snapshot already in memory (e.g. from the planner's glance), so status maps draw on frame 0
    @ObservationIgnored var cachedServiceStatus = QueryState<ServiceStatusSnapshot>()

    nonisolated static let appVersion =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// - Parameters:
    ///   - directory: the App Group container, where every store lives
    ///   - defaults: the App Group's defaults
    init(
        directory: URL?, defaults: UserDefaults, api: APIClient, analytics: any AnalyticsClient,
        crashes: any CrashReporter, tipStore: any TipShop, liveActivitySystem: any LiveActivitySystem,
        alarmSystem: any ArrivalAlarmSystem
    ) {
        let bookkeeping = AppBookkeeping(defaults: defaults)
        let telemetry = Telemetry(analytics: analytics, crashes: crashes, bookkeeping: bookkeeping)
        self.telemetry = telemetry
        self.api = api
        Self.useDownloadedTracks(catalogueCache)
        let stations = (try? Stations.current.get()) ?? Stations([])
        self.stations = stations
        let pushTokens = PushTokens()
        self.pushTokens = pushTokens

        let settings = SettingsStore(defaults: defaults, directory: directory)
        settings.preload()
        let favorites = FavoritesStore(directory: directory)
        let recentSearches = RecentSearchesStore(directory: directory)
        let recurringRides = RecurringRidesStore(directory: directory)
        let vouchers = VouchersStore(directory: directory)
        let liveRide = LiveRideStore(directory: directory)
        let rideHistory = RideHistoryStore(directory: directory)
        self.rideHistory = rideHistory
        let busFavorites = BusFavoritesStore(directory: directory)
        self.busFavorites = busFavorites
        self.settings = settings
        self.favorites = favorites
        self.recentSearches = recentSearches
        self.recurringRides = recurringRides
        self.vouchers = vouchers
        self.liveRide = liveRide
        self.bookkeeping = bookkeeping

        let queryClient = QueryClient { queryName, error in
            Task { @MainActor in telemetry.captureQueryError(error, queryName: queryName) }
        }
        self.queryClient = queryClient
        let routeAPI = RouteAPI(client: api, stations: stations)
        self.routeAPI = routeAPI
        routes = RouteRepository(api: routeAPI, client: queryClient)

        let liveActivities = LiveActivitiesController(
            system: liveActivitySystem, rideAPI: RideAPI(client: api), background: UIKitBackgroundExecution(),
            onRideEvent: { event in Task { @MainActor in rideHistory.record(event) } })
        self.liveActivities = liveActivities
        let alarmDevice = SchedulerArrivalAlarmDevice(
            scheduler: ArrivalAlarmScheduler(store: ArrivalAlarmStore(directory: directory), system: alarmSystem),
            alarmChanged: { await liveActivities.redrawForArrivalAlarm(rideId: $0) })
        self.alarmDevice = alarmDevice

        let identities = DeviceIdentityStore(item: ExpoSecureStoreItem.deviceIdentity)
        let importer = LegacyImportCoordinator(
            targets: LegacyImportTargets(
                favorites: favorites, recentSearches: recentSearches, recurringRides: recurringRides,
                vouchers: vouchers, liveRide: liveRide, settings: settings, bookkeeping: bookkeeping,
                alarms: ArrivalAlarmStore(directory: directory), identities: identities),
            ledgerDirectory: directory,
            isProtectedDataAvailable: { UIApplication.shared.isProtectedDataAvailable })
        self.importer = importer
        let arrivalAlarms = ArrivalAlarms(
            rides: LiveRideAlarmAdapter(store: liveRide), device: alarmDevice, server: RideAlarmAPI(client: api),
            texts: AlarmTexts(stations: stations),
            selectedSound: { settings.settings.arrivalAlarmSound },
            locale: { settings.language.rawValue },
            requestNotificationPermission: {
                (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]))
                    ?? false
            },
            devicePushToken: { try await pushTokens.value() },
            track: { telemetry.track($0, $1) })
        self.arrivalAlarms = arrivalAlarms
        let ride = RideSession(
            store: liveRide, history: rideHistory, activities: liveActivities, alarms: arrivalAlarms,
            telemetry: telemetry,
            refetch: { route in
                guard let first = route.trains.first, let last = route.trains.last else { return nil }
                let (date, hour) = RouteSearch.apiDateAndHour(route.departureTime)
                let routes = try await routeAPI.getRoutes(
                    originId: String(first.originStationId), destinationId: String(last.destinationStationId),
                    date: date, hour: hour, viaStation: route.viaStationId)
                guard var fresh = routes.selectedRide(trainNumbers: route.trainNumbers) else { return nil }
                fresh.viaStationId = route.viaStationId
                return fresh
            })
        self.ride = ride
        let stationAlerts = StationAlertsSyncer(
            settings: settings, backend: StationAlertsAPI(client: api),
            notificationsAllowed: { await NotificationPermission.current() == .granted },
            pushToken: { try await pushTokens.value() })
        self.stationAlerts = stationAlerts
        // RN's `resetRideStore`: the alarm (and the server's copy) goes before the ride, which then ends
        dataReset = DataReset(
            stores: [favorites, recentSearches, recurringRides, vouchers, liveRide, rideHistory, busFavorites],
            settings: settings, bookkeeping: bookkeeping, directory: directory,
            cancelPendingImport: { await importer.cancel() },
            didFinish: { try await importer.resetDidFinish() },
            cleanUp: {
                await arrivalAlarms.disable()
                if let rideId = liveRide.ride.id { await ride.stop(rideId: rideId) }
                // A ride the server started that wasn't adopted yet would come back on the next launch
                await liveActivities.endAllRides()
                vouchers.discardUnsaved()
                // Before the list and the token the subscription is held under are erased
                await stationAlerts.removeFromServer()
            })

        deviceSync = DeviceSync(
            backend: DeviceAPI(client: api, identities: identities), identities: identities, lastSync: bookkeeping,
            authority: importer.deviceSyncAuthority,
            rides: { try await recurringRides.loadedRides() },
            inputs: {
                DeviceSyncInputs(
                    locale: await settings.language, appVersion: Self.appVersion,
                    apnsToken: try await pushTokens.value(), pushToStartToken: await liveActivities.pushToStartToken())
            })

        tipJar = TipJar(store: tipStore, ledger: settings, telemetry: telemetry)
        Localized.language = language
    }

    static func live() -> AppEnvironment {
        AppEnvironment(
            directory: AppGroup.containerURL, defaults: AppGroup.defaults ?? .standard,
            api: APIClient(configuration: apiConfiguration),
            analytics: PostHogAnalytics(), crashes: SentryCrashReporter(), tipStore: StoreKitTipStore(),
            liveActivitySystem: ActivityKitSystem(), alarmSystem: AlarmKitArrivalAlarmSystem())
    }

    /// Production. On a simulator, the `APIBaseURL` standard default replaces it, so upgrade rehearsals of the Release
    /// build keep `/device` and `/ride` writes off production (`apps/ios/QA/upgrade.md`).
    private static var apiConfiguration: APIConfiguration {
        #if targetEnvironment(simulator)
        if let url = UserDefaults.standard.string(forKey: "APIBaseURL").flatMap(URL.init(string:)) {
            return APIConfiguration(baseURL: url)
        }
        #endif
        return .production
    }

    // MARK: Launch

    /// Runs once from `didFinishLaunching`, after Live Activity monitoring started. Every consumer of imported data waits
    /// for its gate; the import runs now, once protected data becomes available, and on every foreground.
    func launch() {
        guard !launched else { return }
        launched = true

        pushTokens.onChange = { [weak self] _ in
            self?.syncDeviceIfStarted()
            // The subscription is held under the token
            if self?.stationAlertsStarted == true { self?.stationAlerts.syncIfWanted() }
        }
        pushTokens.register()

        let gates = importer.gates
        telemetry.onFeatureFlags = { [weak self] in self?.featureFlags = $0 }
        watch.onPairingKnown = { [telemetry] paired, installed in
            telemetry.setUserProperties(["watch_paired": String(paired), "watch_app_installed": String(installed)])
        }
        watch.activate()
        Task { await startTelemetry(after: gates.telemetry) }
        Task { await tipJar.start(after: gates.tips) }
        Task { await startQuickActions(after: gates.favorites) }
        Task { await startDeviceSync(after: gates.deviceSync) }
        Task { await startRide(after: gates.ride) }
        // The settings' gate: RN's followed stations, and the token its subscription is held under, are in
        Task { await followStationAlerts(after: gates.tips) }
        Task { await followNetwork() }
        Task { await followLanguage() }
        // Parse bundled rail tracks off the main thread so opening the status map doesn't wait for JSON decoding
        Task.detached(priority: .utility) { _ = ServiceLines.current }
        refreshCatalogue()

        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.runImport() } },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.willEnterForeground() }
            },
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    self?.queryFocus(true)
                    // Not at launch, which a push may do with no one looking
                    self?.refreshPictures()
                }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.queryFocus(false) }
            },
        ]

        runImport()
    }

    /// Loads the stores, finishes an interrupted "Delete all data", then runs an import pass.
    private func runImport() {
        Task {
            await settings.load()
            for store in [favorites, recentSearches, recurringRides, vouchers, liveRide, busFavorites] as [any PersistentStore] {
                await store.load()
            }
            guard await finishInterruptedReset() else { return }
            // Not loaded with the others: nothing reads it at launch
            rideHistory.retry()
            await importer.run()
            importPassFinished()
        }
    }

    /// False when it can't tell whether a reset is pending: importing then could bring erased data back
    private func finishInterruptedReset() async -> Bool {
        do {
            guard try dataReset.isPending() else { return true }
            try await dataReset.run()
            // The erased rides delete the device on the server
            await deviceSync.sync()
        } catch is DataResetError {
            // Still pending for the next pass; it already cancelled the import, so the pass changes nothing
        } catch {
            return false
        }
        return true
    }

    /// "Delete all data", then the server's copy of the device
    func deleteAllData() async throws {
        // A failed step stays pending for the next launch; what did go is gone either way
        var failure: (any Error)?
        do { try await dataReset.run() } catch { failure = error }
        // RN's restart publishes the emptied favorites and lands on the planner; widgets drop the erased route
        publishFavorites()
        WidgetCenter.shared.reloadAllTimelines()
        planner.date = .now
        planner.dateType = .departure
        planner.prefetchedSearch = nil
        router.goHome()
        if let failure { throw failure }
        await deviceSync.sync()
    }

    private func importPassFinished() {
        // RN's hydration: the planner's and the ride's stores are read
        guard settings.status == .ready, liveRide.status == .ready else { return }
        if !links.isReady, let link = links.markReady() { open(link) }
    }

    private func willEnterForeground() {
        runImport()
        refreshCatalogue()
        if rideReady {
            Task {
                await adoptAutoStartedRide()
                await arrivalAlarms.refresh()
            }
        }
        if deviceSyncStarted { Task { await deviceSync.sync(resetRetries: true) } }
        if favoritesPublished { publishFavorites() }
        if telemetry.isEnabled { LaunchAnalytics.syncAppearance(telemetry: telemetry, settings: settings.settings) }
        Task { await tipJar.recover() }
        // An ordered voucher whose write failed
        Task { try? await vouchers.saveUnsaved() }
    }

    private func queryFocus(_ active: Bool) {
        Task { [queryClient] in
            if active { await queryClient.appDidBecomeActive() } else { await queryClient.appDidResignActive() }
        }
        guard stationAlertsStarted else { return }
        // A failed sync is retried in the foreground only, and a permission changed in the device settings is told
        if active { Task { await stationAlerts.appDidBecomeActive() } } else { stationAlerts.appDidResignActive() }
    }

    // MARK: Gated consumers

    private func startDeviceSync(after gate: ImportGate) async {
        guard (try? await gate.wait()) != nil else { return }
        deviceSyncStarted = true
        // The first value syncs now; every change to the rides syncs again
        for await _ in Observations({ self.recurringRides.rides }) {
            await deviceSync.sync()
        }
    }

    /// `watchStationAlerts`: the list as it stands reaches the server at launch when there is something to tell it,
    /// then every change to it does, once the taps settle
    private func followStationAlerts(after gate: ImportGate) async {
        guard (try? await gate.wait()) != nil else { return }
        stationAlertsStarted = true
        migrateStationAlerts()
        stationAlerts.syncIfWanted()
        var known = settings.settings.stationAlerts
        for await alerts in Observations({ self.settings.settings.stationAlerts }) where alerts != known {
            known = alerts
            stationAlerts.alertsChanged()
        }
    }

    // MARK: Railway catalogue

    /// Asks the server for a newer catalogue of stations, lines and tracks than the one in use, at launch and on every
    /// return to the app. Offline, or with nothing new, the catalogue stays as it is.
    private func refreshCatalogue() {
        guard catalogueRefresh == nil, let cache = catalogueCache else { return }
        let refresher = CatalogueRefresher(
            client: api, cache: cache,
            tracksRead: { TracksCatalogue.reads(network: $0, serviceLines: $1) },
            shippedTracks: { part in
                switch part {
                case .network: TracksCatalogue.shipped("railway-network")
                case .serviceLines: TracksCatalogue.shipped("service-lines")
                case .stations, .lines: nil
                }
            })
        catalogueRefresh = Task {
            let changed = (try? await refresher.refresh()) ?? []
            catalogueRefresh = nil
            if !changed.isEmpty { catalogueChanged(cache) }
        }
    }

    /// Puts a downloaded catalogue in use while the app runs
    private func catalogueChanged(_ cache: CatalogueCache) {
        RailCatalogue.reload(from: cache)
        Self.useDownloadedTracks(cache)
        stations = (try? Stations.current.get()) ?? stations
        catalogueRevision += 1
        if stationAlertsStarted { migrateStationAlerts() }
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func useDownloadedTracks(_ cache: CatalogueCache?) {
        TracksCatalogue.use(network: cache?.url(of: .network), serviceLines: cache?.url(of: .serviceLines))
    }

    /// A followed station limited to a line the railway has since retired follows the lines that took over
    /// (`LineCatalogue.linesInForce`). The change reaches the server as any other change to the list does.
    private func migrateStationAlerts() {
        let alerts = settings.settings.stationAlerts
        let inForce = alerts.inForce(in: RailCatalogue.current.lines)
        guard inForce != alerts else { return }
        try? settings.update { $0.stationAlerts = inForce }
    }

    /// Downloads the pictures of the trains the app draws, for the way they run in the app's language, and then of the stations
    private func refreshPictures() {
        let runsLeft = language.layoutDirection == .rightToLeft
        Task {
            await trainPictures.refresh(names: CarArt.pictures, runsLeft: runsLeft)
            await StationPictures.shared.refresh(names: StationModel.pictures)
        }
    }

    /// Back online: a sync that failed for want of a network goes through now
    private func followNetwork() async {
        var wasReachable = networkMonitor.isReachable
        for await reachable in Observations({ self.networkMonitor.isReachable }) {
            if reachable, !wasReachable, stationAlertsStarted { stationAlerts.networkBecameReachable() }
            wasReachable = reachable
        }
    }

    /// Once the RN ride is resolved: adopt a push-started ride, then let ride links open and catch the alarm up
    private func startRide(after gate: ImportGate) async {
        guard (try? await gate.wait()) != nil else { return }
        // A stored ride whose activity is gone stops (`isRideActive`); a push-started one may have replaced it
        await ride.stopIfActivityEnded()
        await adoptAutoStartedRide()
        ride.refreshAuthorization()
        Task { await ride.monitorArrival() }
        rideReady = true
        if let link = links.markRideReady() { open(link) }
        await arrivalAlarms.refresh()
    }

    /// Stores a ride Siri had the server push-start, whose route the intent already has. False when the store can't
    /// take it (e.g. another ride is on), so the intent doesn't report a ride the app doesn't know.
    /// - Parameter generation: the live ride store's when Siri asked; "Delete all data" since erases this ride too
    func adoptPushStartedRide(rideId: String, route: RouteItem, generation: Int) async -> Bool {
        await liveRide.load()
        guard liveRide.status == .ready, liveRide.storage.generation == generation else { return false }
        // The rider asked Siri for it, though the server started it
        let now = Date()
        let record = RideRecord(id: rideId, route: route, delaysAt: now, source: .manual, startedAt: now)
        if liveRide.ride.id == rideId {
            // The app adopted it first, as a recurring ride
            rideHistory.record(record)
            return true
        }
        guard liveRide.ride.id == nil else { return false }
        do {
            try liveRide.update {
                $0.id = rideId
                $0.route = route
                $0.routeUpdatedAt = now
            }
            rideHistory.record(record)
            return true
        } catch {
            return false
        }
    }

    /// Shows a ride the server started with push-to-start, looking its route up again by its trains, since the push
    /// can't carry it (`adoptAutoStartedRide`)
    func adoptAutoStartedRide() async {
        // "Delete all data" during the search below erases this ride too
        let generation = liveRide.storage.generation
        guard liveRide.status == .ready, liveRide.ride.id == nil,
            let ride = await liveActivities.autoStartedRide(),
            let departure = IsraelTime.date(fromAPI: ride.departureTime)
        else { return }
        let (date, hour) = RouteSearch.apiDateAndHour(departure)
        guard
            let routes = try? await routeAPI.getRoutes(
                originId: String(ride.originId), destinationId: String(ride.destinationId), date: date, hour: hour,
                viaStation: ride.viaStationId.map(String.init)),
            let route = routes.rideOnTrains(trainNumbers: ride.trainNumbers, viaStationId: ride.viaStationId),
            liveRide.ride.id == nil, liveRide.storage.generation == generation
        else { return }
        let now = Date()
        try? liveRide.update {
            $0.id = ride.rideId
            $0.route = route
            $0.routeUpdatedAt = now
        }
        rideHistory.record(RideRecord(id: ride.rideId, route: route, delaysAt: now, source: .automatic))
    }

    /// The settings' language drives string lookups and, through `language`, the root's locale and direction
    private func followLanguage() async {
        for await language in Observations({ self.settings.status == .ready ? self.settings.language : nil }) {
            guard let language, language != self.language || Localized.language != language else { continue }
            Localized.language = language
            self.language = language
            refreshPictures()
            // The alerts are written in the subscription's language
            if stationAlertsStarted { stationAlerts.syncIfWanted() }
            // RN restarts into the planner; presented modals wouldn't rebuild in the new language
            router.goHome()
        }
    }

    private func syncDeviceIfStarted() {
        guard deviceSyncStarted else { return }
        Task { await deviceSync.sync() }
    }

    /// The quick actions and the watch (`syncFavorites`), on every change once the favorites are loaded
    private func startQuickActions(after gate: ImportGate) async {
        guard let resolution = try? await gate.wait() else { return }
        // Registered only now, so a queued reorder isn't applied to the empty store and then overwritten
        watch.onReorder = { [favorites] in try? favorites.reorder($0) }
        for await routes in Observations({ self.favorites.routes }) {
            // Given up: an empty list isn't the rider's, so don't publish it over the RN app's
            if !favoritesPublished, resolution == .givenUp, routes.isEmpty { continue }
            favoritesPublished = true
            publishFavorites()
        }
    }

    private func publishFavorites() {
        QuickActions.publish(favorites.routes, stations: stations, language: settings.language)
        watch.publish(favorites.routes)
        if #available(iOS 27.3, *) { SiriIndex.update(self) }
    }

    /// Starts telemetry once the opt-out and identity are read, then sends the launch's person properties
    private func startTelemetry(after gate: TelemetryGate) async {
        await telemetry.start(after: gate)
        await LaunchAnalytics.send(telemetry: telemetry, settings: settings.settings, language: settings.language)
    }

    // MARK: Links

    /// A URL, Handoff, quick action or notification tap. Waits until the stores are read; only the latest waits.
    func receive(_ link: AppLink) {
        if let ready = links.receive(link) { open(ready) }
    }

    private func open(_ link: AppLink) {
        let resolution = link.resolve(stations: stations)
        if let event = resolution.event { telemetry.track(event.name, event.properties) }
        if let change = resolution.planner {
            try? settings.setRoutePlan(RoutePlan(originId: change.originId, destinationId: change.destinationId))
            if let date = change.date { planner.date = date }
            if let dateType = change.dateType { planner.dateType = dateType }
        }
        if resolution.isWidgetTap {
            WidgetCenter.shared.reloadAllTimelines()
            if let originId = resolution.planner?.originId, let destinationId = resolution.planner?.destinationId {
                RouteIntentDonation.donate(
                    originId: originId, destinationId: destinationId, stations: stations, language: settings.language)
            }
        }
        switch resolution.navigation {
        case .none: break
        case .home: router.goHome()
        case .deepLinkedRouteList(let params): router.openDeepLinkedList(params)
        case .open(let route): router.open(route)
        case .activeRide:
            guard let rideRoute = liveRide.ride.route else { return }
            // Its own route details are already on top (`isViewingRideRoute`)
            if router.top == .routeDetails, let shown = navigationParams.routeDetails?.route,
                RouteItem.isSameRoute(rideRoute, shown)
            {
                return
            }
            router.openActiveRide()
        }
    }

    // MARK: Background pushes

    /// The arrival-alarm push woke the app: move the alarm, in case the notification service extension couldn't (RN's
    /// `better-rail-arrival-alarm-notification` task). Moving it twice to the same time is harmless.
    func handleBackgroundPush(_ push: ArrivalAlarmPush?) async -> UIBackgroundFetchResult {
        guard let push else { return .noData }
        let moved = await alarmDevice.move(
            rideId: push.rideId, alarmId: push.alarmId.uuidString, fireDates: push.fireDates)
        return moved ? .newData : .noData
    }
}
