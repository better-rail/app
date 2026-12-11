import BetterRailKit
import Foundation

/// Per-store progress, in `legacy-import.json` next to the stores. A file rather than defaults, so a read before the
/// first unlock fails instead of looking empty.
struct LegacyImportLedger: Codable, Sendable, Equatable {
    /// Imported, or absent in the RN data
    var done: Set<String> = []
    /// Still unreadable after `maxAttempts` launches
    var abandoned: Set<String> = []
    /// Launches that found the store unreadable
    var attempts: [String: Int] = [:]
    /// "Delete all data" ran: nothing is ever imported again
    var cancelled = false

    func isResolved(_ store: LegacyStore) -> Bool {
        cancelled || done.contains(store.rawValue) || abandoned.contains(store.rawValue)
    }
}

/// Where the import writes
@MainActor
public struct LegacyImportTargets {
    public var favorites: FavoritesStore
    public var recentSearches: RecentSearchesStore
    public var recurringRides: RecurringRidesStore
    public var vouchers: VouchersStore
    public var liveRide: LiveRideStore
    public var settings: SettingsStore
    public var bookkeeping: AppBookkeeping
    /// `arrival-alarm.json`, read for the alarm merge; never written by the import
    public var alarms: ArrivalAlarmStore
    /// Read only, to tell whether the Keychain is unlocked
    public var identities: DeviceIdentityStore

    public init(
        favorites: FavoritesStore, recentSearches: RecentSearchesStore, recurringRides: RecurringRidesStore,
        vouchers: VouchersStore, liveRide: LiveRideStore, settings: SettingsStore, bookkeeping: AppBookkeeping,
        alarms: ArrivalAlarmStore, identities: DeviceIdentityStore
    ) {
        self.favorites = favorites
        self.recentSearches = recentSearches
        self.recurringRides = recurringRides
        self.vouchers = vouchers
        self.liveRide = liveRide
        self.settings = settings
        self.bookkeeping = bookkeeping
        self.alarms = alarms
        self.identities = identities
    }
}

/// Imports the RN app's data store by store and opens the gates that wait on it (Android's `LegacyMigrator`).
///
/// Call `run()` at launch and again from `protectedDataDidBecomeAvailable`. A store is marked done only once its write
/// succeeded; an unreadable one retries on later launches and is given up after `maxAttempts`; a locked read never
/// counts. `cancel()` (from `DataReset`) stops it for good, across launches.
@MainActor
public final class LegacyImportCoordinator {
    public static let ledgerFileName = "legacy-import.json"
    public static let maxAttempts = 5

    public let gates = LegacyImportGates()

    private let targets: LegacyImportTargets
    private let ledgerFile: VersionedFile<LegacyImportLedger>
    private let isProtectedDataAvailable: @MainActor () -> Bool
    private let legacyDefaults: @Sendable () -> LegacyDefaults
    private let readSnapshot: @Sendable (LegacyDefaults) -> LegacySnapshot

    private(set) var ledger: LegacyImportLedger?
    private var cancelled = false
    private var identityReadable = false
    /// Stores counted as an attempt in this process: only launches count
    private var attemptedThisProcess: Set<LegacyStore> = []
    private var running: Task<Void, Never>?

    /// - Parameters:
    ///   - ledgerDirectory: the App Group container
    ///   - isProtectedDataAvailable: `UIApplication.isProtectedDataAvailable`; while false, standard defaults aren't
    ///     trusted, so the language waits
    ///   - readSnapshot: reads the RN data with the given standard defaults
    public init(
        targets: LegacyImportTargets, ledgerDirectory: URL?,
        isProtectedDataAvailable: @escaping @MainActor () -> Bool,
        legacyDefaults: @escaping @Sendable () -> LegacyDefaults = { .standard() },
        readSnapshot: @escaping @Sendable (LegacyDefaults) -> LegacySnapshot = { LegacySnapshot.read(defaults: $0) }
    ) {
        self.targets = targets
        self.ledgerFile = VersionedFile(
            directory: ledgerDirectory, name: Self.ledgerFileName, schema: StoreSchema(version: 1))
        self.isProtectedDataAvailable = isProtectedDataAvailable
        self.legacyDefaults = legacyDefaults
        self.readSnapshot = readSnapshot
    }

    /// Every store resolved (or the import cancelled) and the gates open
    public var isFinished: Bool {
        cancelled || (LegacyStore.allCases.allSatisfy { ledger?.isResolved($0) ?? false } && identityReadable)
    }

    /// One pass over the stores still pending; passes run one at a time.
    public func run() async {
        let previous = running
        let task = Task {
            await previous?.value
            await self.pass()
        }
        running = task
        await task.value
    }

    /// Stops the import for good: a pass in flight writes nothing more, and later launches import nothing. Every gate
    /// opens, since the native stores are now the rider's. `DataReset`'s `cancelPendingImport`.
    public func cancel() async {
        cancelled = true
        await running?.value
        var ledger = ledger ?? LegacyImportLedger()
        ledger.cancelled = true
        self.ledger = ledger
        // In memory at least; the RN files are erased next, so a lost marker can't bring data back
        try? await ledgerFile.write(ledger, nativeEdited: false)
        await targets.settings.load()
        updateGates()
    }

    private func pass() async {
        if cancelled {
            await targets.settings.load()
            updateGates()
            return
        }
        guard await loadLedger(), var ledger = self.ledger else { return }
        if ledger.cancelled { cancelled = true }
        // The telemetry decision reads the settings' flags
        await targets.settings.load()
        await probeIdentity()
        updateGates()
        let pending = LegacyStore.allCases.filter { !ledger.isResolved($0) }
        guard !pending.isEmpty else { return }

        let available = isProtectedDataAvailable()
        let defaults = available ? legacyDefaults() : LegacyDefaults()
        let read = readSnapshot
        var snapshot = await Task.detached { read(defaults) }.value
        // Before the first unlock the standard defaults read empty, which would pass for "no language picked"
        if !available { snapshot.language = .locked }

        for store in pending {
            guard !cancelled else { return }
            switch snapshot.status(of: store) {
            case .locked:
                continue
            case .unreadable:
                guard attemptedThisProcess.insert(store).inserted else { continue }
                let attempts = (ledger.attempts[store.rawValue] ?? 0) + 1
                ledger.attempts[store.rawValue] = attempts
                if attempts >= Self.maxAttempts { ledger.abandoned.insert(store.rawValue) }
            case .absent:
                ledger.done.insert(store.rawValue)
            case .present:
                do {
                    guard try await write(store, snapshot) else { continue }
                } catch StoreError.importClosed, StoreError.resetting {
                    return
                } catch {
                    // The native store can't be written yet; retried on the next pass without counting
                    continue
                }
                guard !cancelled else { return }
                ledger.done.insert(store.rawValue)
            }
            await save(ledger)
        }
    }

    /// False when the ledger can't be read yet (before the first unlock)
    private func loadLedger() async -> Bool {
        guard ledger == nil else { return true }
        do {
            switch try await ledgerFile.read() {
            case .missing: ledger = LegacyImportLedger()
            case .stored(let stored, _): ledger = stored
            }
        } catch StoreError.unreadable {
            // A damaged ledger starts over: every import merges, so a repeat can't lose the rider's data
            ledger = LegacyImportLedger()
        } catch {
            return false
        }
        return true
    }

    private func save(_ ledger: LegacyImportLedger) async {
        // `cancel()` writes the final ledger
        guard !cancelled else { return }
        self.ledger = ledger
        // Best effort: a store imported again next launch merges with what's there
        try? await ledgerFile.write(ledger, nativeEdited: false)
        updateGates()
    }

    private func probeIdentity() async {
        guard !identityReadable else { return }
        do {
            _ = try await targets.identities.peek()
            identityReadable = true
        } catch .locked {
            identityReadable = false
        } catch {
            // Not a lock: DeviceSync's own read reports it and retries
            identityReadable = true
        }
    }

    private func updateGates() {
        func resolved(_ store: LegacyStore) -> Bool { cancelled || (ledger?.isResolved(store) ?? false) }
        if resolved(.favorites) { gates.favorites.resolve() }
        if resolved(.settings) { gates.tips.resolve() }
        if resolved(.recurringRides) && (cancelled || identityReadable) { gates.deviceSync.resolve() }
        if resolved(.user) && resolved(.appFlags) && resolved(.posthog) && targets.settings.status == .ready {
            let disabled =
                targets.settings.flags.disableTelemetry == true || targets.bookkeeping.legacyPostHogOptedOut == true
            gates.telemetry.resolve(
                TelemetryDecision(enabled: !disabled, distinctId: targets.bookkeeping.legacyPostHogDistinctId))
        }
    }

    /// Writes one present store. False when it has to wait (the device's alarm is locked).
    private func write(_ store: LegacyStore, _ snapshot: LegacySnapshot) async throws -> Bool {
        let settings = targets.settings
        switch store {
        case .routePlan:
            guard let plan = snapshot.routePlan.value else { return false }
            try await settings.importLegacy(
                routePlan: RoutePlan(originId: plan.originId.map(String.init), destinationId: plan.destinationId.map(String.init)))
        case .recentSearches:
            guard let entries = snapshot.recentSearches.value else { return false }
            try await targets.recentSearches.importLegacy(
                entries.map { RecentSearchEntry(id: String($0.stationId), updatedAt: $0.updatedAt) })
        case .favorites:
            guard let routes = snapshot.favorites.value else { return false }
            try await targets.favorites.importLegacy(
                routes.map {
                    FavoriteRoute(
                        id: $0.id, originId: String($0.originId), destinationId: String($0.destinationId), label: $0.label)
                })
        case .settings:
            guard let legacy = snapshot.settings.value else { return false }
            try await settings.importLegacy(settings: AppSettings(legacy))
        case .ride:
            guard let legacy = snapshot.ride.value else { return false }
            let alarms = targets.alarms
            let device = await Task.detached { Result(catching: { try alarms.update { $0.state } }) }.value
            let state: ArrivalAlarmState?
            switch device {
            case .success(let stored): state = stored
            case .failure(ArrivalAlarmStore.StoreError.unreadable): state = nil
            // Unavailable or still protected: never take it for "no alarm"
            case .failure: return false
            }
            try await targets.liveRide.importLegacy(legacy.liveRide(device: state))
        case .user:
            guard let user = snapshot.user.value else { return false }
            try await settings.importLegacy(flags: AppFlags(disableTelemetry: user.disableTelemetry))
        case .vouchers:
            guard let vouchers = snapshot.vouchers.value else { return false }
            try await targets.vouchers.importLegacy(vouchers)
        case .recurringRides:
            guard let rides = snapshot.recurringRides.value else { return false }
            try await targets.recurringRides.importLegacy(rides.rides)
        case .appFlags:
            guard let flags = snapshot.appFlags.value else { return false }
            // After `user`, so `root.user.disableTelemetry` wins over `telemetry_disabled`, as in RN
            try await settings.importLegacy(
                flags: AppFlags(
                    appInstallDate: flags.appInstallDate, lastInAppReview: flags.lastInAppReview,
                    disableTelemetry: flags.telemetryDisabled))
            targets.bookkeeping.importLegacy(
                deviceLastSync: flags.deviceLastSync, posthogUserProperties: flags.posthogUserProperties,
                posthogUserPropertiesSent: flags.posthogUserPropertiesSent,
                seenLiveAnnouncement: flags.seenLiveAnnouncement)
        case .language:
            guard let language = snapshot.language.value else { return false }
            try await settings.importLegacy(appLanguage: language)
        case .posthog:
            guard let identity = snapshot.posthog.value else { return false }
            targets.bookkeeping.importLegacyPostHog(distinctId: identity.distinctId, optedOut: identity.optedOut)
        }
        return true
    }
}

extension AppSettings {
    init(_ legacy: LegacySettings) {
        self.init()
        seenUrgentMessagesIds = legacy.seenUrgentMessagesIds
        profileCode = legacy.profileCode
        tips = legacy.tips
        showRouteCardHeader = legacy.showRouteCardHeader
        showHourIndex = legacy.showHourIndex
        colorScheme = ColorSchemePreference(rawValue: legacy.colorScheme.rawValue) ?? .automatic
        accentTheme = legacy.accentTheme
        showThemeBackground = legacy.showThemeBackground
        useAlternateTimeFont = legacy.useAlternateTimeFont
        hideSlowTrains = legacy.hideSlowTrains
        maxChanges = legacy.maxChanges
        trainSearchCount = legacy.trainSearchCount
        seenTrainInfoPrompt = legacy.seenTrainInfoPrompt
        arrivalAlarmSound = legacy.arrivalAlarmSound.rawValue
    }
}

extension LegacyRide {
    /// The live ride, its alarm merged with the device's by `rideId` / `alarmId`: fire dates (and the sound, as
    /// `ArrivalAlarms.refresh` takes it) come from `arrival-alarm.json`, which also keeps the system alarm ids; the lead
    /// time, the chosen and rung stops and `pendingArrivalAlarmRemoval` come from `root.ride`. A device alarm for
    /// another ride or alarm is ignored; the launch's `refresh()` reconciles them.
    public func liveRide(device: ArrivalAlarmState?) -> LiveRide {
        var ride = LiveRide(rideCount: rideCount)
        ride.arrivalAlarmRide = state
        guard var alarm = state.arrivalAlarm, let device, device.rideId == alarm.rideId,
            device.alarmId.uuidString.caseInsensitiveCompare(alarm.alarmId) == .orderedSame
        else { return ride }
        alarm.stops = alarm.stops.map { stop in
            let own = device.stops.first { $0.train == stop.train }
            return ArrivalAlarm.Stop(train: stop.train, fireDate: own?.fireDate ?? stop.fireDate)
        }
        alarm.sound = device.sound ?? alarm.sound
        ride.arrivalAlarm = alarm
        return ride
    }
}
