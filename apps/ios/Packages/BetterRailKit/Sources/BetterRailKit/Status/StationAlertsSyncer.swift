import Foundation
import Observation

/// Keeps the server's station alerts subscription in step with the rider's list for the life of the app
/// (`watchStationAlerts` in `utils/station-alerts.ts`, the engine of `push-subscription-sync.ts`).
///
/// Whenever the list changes, the app launches (a new token, or a language change, since the last run), the push
/// token is refreshed or the notification permission changes, the full list is sent again. A sync that fails
/// (offline, server down) is retried with a backoff while the app is active, and when it next comes to the
/// foreground. Passes run one at a time; a sync asked for meanwhile runs right after.
@MainActor
@Observable
public final class StationAlertsSyncer {
    static let debounce: Duration = .seconds(1)
    static let firstRetry: Duration = .seconds(30)
    static let longestRetry: Duration = .seconds(15 * 60)

    /// How the last pass went, for the settings screen (`stationAlerts.syncFailed`, `stationAlerts.syncOffline`); nil
    /// before the first one
    public private(set) var status: PushSyncStatus?

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let sync: StationAlertsSync
    @ObservationIgnored private let notificationsAllowed: @MainActor () async -> Bool
    @ObservationIgnored private let pushToken: @MainActor @Sendable () async throws -> String
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    @ObservationIgnored private var running: Task<Bool, Never>?
    @ObservationIgnored private var pending = false
    @ObservationIgnored private var needsRetry = false
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var retryDelay = StationAlertsSyncer.firstRetry
    @ObservationIgnored private var debounced: Task<Void, Never>?
    /// What the last pass saw, so a change in the device settings is noticed on return
    @ObservationIgnored private var lastAllowed: Bool?
    @ObservationIgnored private var isActive = true

    /// - Parameters:
    ///   - notificationsAllowed: whether the system would show a push now (the notification settings' authorization)
    ///   - pushToken: the app's APNs token as hex, registering for one when there's none yet; throws when APNs
    ///     refuses or doesn't answer
    public init(
        settings: SettingsStore, backend: any StationAlertsBackend,
        notificationsAllowed: @escaping @MainActor () async -> Bool,
        pushToken: @escaping @MainActor @Sendable () async throws -> String,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.settings = settings
        sync = StationAlertsSync(backend: backend)
        self.notificationsAllowed = notificationsAllowed
        self.pushToken = pushToken
        self.sleep = sleep
    }

    /// There is something to tell the server: stations to be pushed about, or a subscription it still holds
    public var isWanted: Bool {
        !settings.settings.stationAlerts.isEmpty || settings.settings.stationAlertsToken != nil
    }

    /// Syncs now. A pass already running is followed by another, so the newest list always reaches the server. The
    /// task's value is whether the server now matches the list.
    @discardableResult
    public func syncNow() -> Task<Bool, Never> {
        if let running {
            pending = true
            return running
        }
        retry?.cancel()
        retry = nil
        debounced?.cancel()
        debounced = nil
        let task = Task { await self.run() }
        running = task
        return task
    }

    /// Syncs when there is something to tell the server: at launch once the settings (and RN's, on the first launch)
    /// are in, and when the push token changes
    public func syncIfWanted() {
        if isWanted { syncNow() }
    }

    /// The rider changed the list: syncs once the taps settle
    public func alertsChanged() {
        debounced?.cancel()
        debounced = Task { [sleep] in
            guard (try? await sleep(Self.debounce)) != nil, !Task.isCancelled else { return }
            self.debounced = nil
            self.syncNow()
        }
    }

    /// The app came to the foreground: a failed sync is retried, and a permission changed in the device settings
    /// meanwhile is told to the server
    public func appDidBecomeActive() async {
        isActive = true
        guard isWanted else { return }
        let permissionChanged = await notificationsAllowed() != lastAllowed
        if needsRetry || permissionChanged { syncNow() }
    }

    /// Back online: a sync that failed for want of a network goes through now
    public func networkBecameReachable() {
        if needsRetry { syncNow() }
    }

    /// No retries in the background; the return to the foreground retries
    public func appDidResignActive() {
        isActive = false
        retry?.cancel()
        retry = nil
    }

    /// Drops the server's subscription whatever the list holds, for "Delete all data" before it erases the list and
    /// the token the subscription is held under. False when the server couldn't be told.
    @discardableResult
    public func removeFromServer() async -> Bool {
        await waitUntilIdle()
        guard await loadSettings() else { return false }
        guard let held = settings.settings.stationAlertsToken else { return true }
        let result = await sync.sync(
            alerts: [], registeredToken: held, notificationsAllowed: true, language: settings.language,
            pushToken: pushToken)
        if result.registeredToken != held { try? settings.setStationAlertsToken(result.registeredToken) }
        return result.status.isSettled
    }

    /// Waits out the pass in flight and the one queued behind it
    func waitUntilIdle() async {
        while let running { _ = await running.value }
    }

    private func run() async -> Bool {
        let settled = await pass()
        needsRetry = !settled
        if settled {
            retryDelay = Self.firstRetry
        } else if !pending {
            scheduleRetry()
        }
        running = nil
        if pending {
            pending = false
            syncNow()
        }
        return settled
    }

    private func pass() async -> Bool {
        // Before the first unlock the settings read as empty, which would pass for an emptied list
        guard await loadSettings() else { return false }
        let alerts = settings.settings.stationAlerts
        let held = settings.settings.stationAlertsToken
        var allowed = true
        if !alerts.isEmpty {
            allowed = await notificationsAllowed()
            lastAllowed = allowed
        }
        let result = await sync.sync(
            alerts: alerts, registeredToken: held, notificationsAllowed: allowed, language: settings.language,
            pushToken: pushToken)
        if result.registeredToken != held { try? settings.setStationAlertsToken(result.registeredToken) }
        status = result.status
        return result.status.isSettled
    }

    private func loadSettings() async -> Bool {
        if settings.status != .ready { await settings.load() }
        return settings.status == .ready
    }

    private func scheduleRetry() {
        guard retry == nil, isActive else { return }
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, Self.longestRetry)
        retry = Task { [sleep] in
            guard (try? await sleep(delay)) != nil, !Task.isCancelled else { return }
            self.retry = nil
            self.syncNow()
        }
    }
}
