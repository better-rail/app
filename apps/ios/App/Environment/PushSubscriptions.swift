import BetterRailKit
import Foundation
import Network
import Observation
import UIKit
import UserNotifications

/// The station alerts and Delay Notifications subscriptions (`station-alerts.ts`, `delay-guards.ts`), kept in step
/// with the settings by `PushSubscriptionSync`, and the notification permission they share (`use-push-permission.ts`).
/// The token is the app's own APNs token, the one device sync sends (`PushTokens`).
@MainActor
@Observable
final class PushSubscriptions {
    @ObservationIgnored let stationAlerts: PushSubscriptionSync
    @ObservationIgnored let delayGuards: PushSubscriptionSync
    /// The notification permission, re-read whenever the app comes to the foreground; nil until first read
    private(set) var permission: PushPermission?

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let telemetry: Telemetry
    @ObservationIgnored private var started = false
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var pathMonitor: NWPathMonitor?

    init(settings: SettingsStore, api: APIClient, pushTokens: PushTokens, telemetry: Telemetry) {
        self.settings = settings
        self.telemetry = telemetry
        let device = PushSubscriptionSync.Device(
            permission: { await Self.readPermission() },
            token: { try await pushTokens.value() },
            locale: { settings.language },
            report: { error, name, step in telemetry.capture(error, tags: ["feature": name, "step": step]) })
        let stationAlertsAPI = PushSubscriptionAPI(client: api, endpoint: .stationAlerts)
        stationAlerts = PushSubscriptionSync(
            spec: .init(
                name: "station_alerts", hasItems: { !settings.settings.stationAlerts.isEmpty },
                registeredToken: { settings.settings.stationAlertsToken },
                setRegisteredToken: { token in try? settings.update { $0.stationAlertsToken = token } },
                subscribe: { device in
                    try await stationAlertsAPI.subscribeStationAlerts(
                        device: device, stations: settings.settings.stationAlerts)
                },
                unsubscribe: { try await stationAlertsAPI.unsubscribe(token: $0) }),
            device: device)
        let delayGuardsAPI = PushSubscriptionAPI(client: api, endpoint: .delayGuards)
        delayGuards = PushSubscriptionSync(
            spec: .init(
                name: "delay_guards", hasItems: { !settings.settings.delayGuards.isEmpty },
                registeredToken: { settings.settings.delayGuardsToken },
                setRegisteredToken: { token in try? settings.update { $0.delayGuardsToken = token } },
                subscribe: { device in
                    try await delayGuardsAPI.subscribeDelayGuards(device: device, guards: settings.settings.delayGuards)
                },
                unsubscribe: { try await delayGuardsAPI.unsubscribe(token: $0) }),
            device: device)
    }

    private var syncs: [PushSubscriptionSync] { [stationAlerts, delayGuards] }

    /// Once the settings are read: syncs now and on every change of the lists, the token, the network or the app
    /// state (`watchStationAlerts`, `watchDelayGuards`)
    func start() {
        guard !started else { return }
        started = true
        Task { await refreshPermission() }
        for sync in syncs { sync.start() }
        Task { await watchStationAlerts() }
        Task { await watchDelayGuards() }

        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.didBecomeActive() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.syncs.forEach { $0.appDidResignActive() } }
            },
        ]
        // Back online: a sync that failed for want of a network goes through now
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.syncs.forEach { $0.networkRestored() } }
        }
        monitor.start(queue: DispatchQueue(label: "il.co.better-rail.push-subscriptions"))
        pathMonitor = monitor
    }

    /// A new APNs token: every subscription goes again under it
    func tokenChanged() {
        guard started else { return }
        for sync in syncs { sync.tokenChanged() }
    }

    /// Lists kept while notifications were off reach the server now, without waiting for a change
    /// (`syncPushSubscriptions`)
    func syncAll() {
        for sync in syncs { Task { await sync.sync() } }
    }

    private func watchStationAlerts() async {
        var last = settings.settings.stationAlerts
        for await alerts in Observations({ self.settings.settings.stationAlerts }) where alerts != last {
            last = alerts
            stationAlerts.itemsChanged()
        }
    }

    private func watchDelayGuards() async {
        var last = settings.settings.delayGuards
        for await guards in Observations({ self.settings.settings.delayGuards }) where guards != last {
            last = guards
            delayGuards.itemsChanged()
        }
    }

    private func didBecomeActive() {
        Task {
            await refreshPermission()
            for sync in syncs { await sync.appDidBecomeActive() }
        }
    }

    // MARK: Permission

    func refreshPermission() async {
        permission = await Self.readPermission()
    }

    /// Whether notifications are allowed, after asking when they never were. A refusal points at iOS Settings
    /// through the returned flag, as RN's `ensure` alert does. `source` names the asker in analytics.
    func ensurePermission(source: String) async -> Bool {
        var current = await Self.readPermission()
        if current == .undetermined {
            let granted =
                (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            current = granted ? .granted : await Self.readPermission()
            if current == .granted {
                telemetry.track("notification_permission_granted", ["source": source])
                syncAll()
            }
        }
        permission = current
        return current == .granted
    }

    nonisolated static func readPermission() async -> PushPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .granted
        case .notDetermined: .undetermined
        default: .denied
        }
    }

    static func openSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }
}
