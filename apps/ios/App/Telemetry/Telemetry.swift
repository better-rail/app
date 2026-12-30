import BetterRailKit
import Foundation
import LegacyImport
import UIKit

/// PostHog's surface, as the app uses it (`services/analytics`)
@MainActor
protocol AnalyticsClient: AnyObject {
    /// Starts the SDK as the RN app's person (`distinctId`), or a new one. Opted out, it only loads flags. False when it
    /// can't run (no key).
    func start(distinctId: String?, optedOut: Bool) -> Bool
    func capture(_ event: String, properties: [String: any Sendable])
    func trackPurchase(_ product: TipProduct)
    /// A `$set` of person properties
    func setPersonProperties(_ properties: [String: String])
    func setOptedOut(_ optedOut: Bool)
    func reset()
    /// Every time the flags load or change
    var onFeatureFlags: (@MainActor (FeatureFlagSnapshot) -> Void)? { get set }
}

/// Sentry's surface
@MainActor
protocol CrashReporter: AnyObject {
    func start()
    /// - Parameter report: a level and fingerprint for the event; nil keeps Sentry's defaults
    func capture(_ error: any Error, tags: [String: String], extras: [String: String], report: QueryErrorReport?)
    func setTag(_ value: String, key: String)
    func setReplayPaused(_ paused: Bool)
    func close()
}

final class NoopAnalytics: AnalyticsClient {
    var onFeatureFlags: (@MainActor (FeatureFlagSnapshot) -> Void)?
    func start(distinctId: String?, optedOut: Bool) -> Bool { false }
    func capture(_ event: String, properties: [String: any Sendable]) {}
    func trackPurchase(_ product: TipProduct) {}
    func setPersonProperties(_ properties: [String: String]) {}
    func setOptedOut(_ optedOut: Bool) {}
    func reset() {}
}

final class NoopCrashReporter: CrashReporter {
    func start() {}
    func capture(_ error: any Error, tags: [String: String], extras: [String: String], report: QueryErrorReport?) {}
    func setTag(_ value: String, key: String) {}
    func setReplayPaused(_ paused: Bool) {}
    func close() {}
}

/// Analytics and crash reports behind the telemetry gate: nothing reaches either SDK until the RN opt-out and PostHog
/// identity are read. Events before that are dropped, as Android keeps both SDKs off. While telemetry is off PostHog
/// only loads flags, as posthog-react-native does opted out (`TelemetryMode`). Debug builds send nothing (RN's
/// `__DEV__` opt-out) unless launched with `-TelemetryInDebug YES`.
@MainActor
final class Telemetry {
    private let analytics: any AnalyticsClient
    private let crashes: any CrashReporter
    private let bookkeeping: AppBookkeeping
    private let properties: PersonProperties
    private(set) var isEnabled = false
    private var analyticsStarted = false
    /// Person properties set before the gate opened, when the cache may not be readable yet
    private var pendingProperties: [String: String] = [:]
    private var gateOpened = false
    /// The Privacy switch's latest choice before the gate opened; it wins over the imported one
    private var pendingEnabled: Bool?
    private var tags: [String: String] = [:]
    /// How many screens up now asked for no session replay
    private var replayPauses = 0
    /// RN's `AppState`, for telling a request cut off by a suspension from a real network error
    private var isAppActive = UIApplication.shared.applicationState == .active
    private var lastAppStateChange: Date?
    private var observers: [any NSObjectProtocol] = []

    /// The flags as last loaded (or the debug overrides)
    var onFeatureFlags: (@MainActor (FeatureFlagSnapshot) -> Void)?

    init(analytics: any AnalyticsClient, crashes: any CrashReporter, bookkeeping: AppBookkeeping) {
        self.analytics = analytics
        self.crashes = crashes
        self.bookkeeping = bookkeeping
        properties = PersonProperties(bookkeeping: bookkeeping)
        analytics.onFeatureFlags = { [weak self] in self?.onFeatureFlags?($0) }
        observeAppState()
    }

    static var isAllowedInThisBuild: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "TelemetryInDebug")
        #else
        true
        #endif
    }

    /// Waits for the gate, then starts both SDKs if telemetry is on.
    func start(after gate: TelemetryGate) async {
        guard let decision = try? await gate.resolved() else { return }
        gateOpened = true
        if !pendingProperties.isEmpty {
            properties.merge(pendingProperties)
            pendingProperties = [:]
        }
        #if DEBUG
        if let overrides = UserDefaults.standard.string(forKey: "FeatureFlags") {
            onFeatureFlags?(Self.parseOverrides(overrides))
        }
        #endif
        apply(enabled: pendingEnabled ?? decision.enabled, distinctId: decision.distinctId)
        pendingEnabled = nil
    }

    /// The Privacy switch. Before the gate opens it's only kept, so neither SDK starts early. Opting back in resends
    /// every person property (RN `setAnalyticsCollectionEnabled`).
    func setEnabled(_ enabled: Bool) {
        guard gateOpened else {
            pendingEnabled = enabled
            return
        }
        let wasEnabled = isEnabled
        apply(enabled: enabled, distinctId: bookkeeping.legacyPostHogDistinctId)
        if isEnabled, !wasEnabled, gateOpened, analyticsStarted {
            properties.resetSent()
            identify()
        }
    }

    private func apply(enabled: Bool, distinctId: String?) {
        let mode = TelemetryMode(enabled: enabled, allowedInBuild: Self.isAllowedInThisBuild)
        isEnabled = mode.capture
        if mode.capture {
            crashes.start()
            for (key, value) in tags { crashes.setTag(value, key: key) }
            if replayPauses > 0 { crashes.setReplayPaused(true) }
        } else {
            crashes.close()
        }
        if analyticsStarted {
            analytics.setOptedOut(!mode.capture)
        } else if mode.featureFlags {
            analyticsStarted = analytics.start(distinctId: distinctId, optedOut: !mode.capture)
        }
    }

    func track(_ event: String, _ properties: [String: any Sendable] = [:]) {
        guard isEnabled else { return }
        analytics.capture(event, properties: properties)
    }

    func trackPurchase(_ product: TipProduct) {
        guard isEnabled else { return }
        analytics.trackPurchase(product)
    }

    /// Cached, and sent with the next launch's identify (`setAnalyticsUserProperty`)
    func setUserProperty(_ name: String, _ value: String) {
        setUserProperties([name: value])
    }

    /// `setAnalyticsUserProperties`
    func setUserProperties(_ updates: [String: String]) {
        if gateOpened {
            properties.merge(updates)
        } else {
            pendingProperties.merge(updates) { _, new in new }
        }
    }

    /// Cached, and what changed is sent now (`syncAnalyticsUserProperties`)
    func syncUserProperties(_ updates: [String: String]) {
        setUserProperties(updates)
        identify()
    }

    /// Sends the person properties PostHog wasn't sent yet (`identifyPosthogUser`)
    func identify() {
        guard isEnabled, analyticsStarted, gateOpened else { return }
        let unsent = properties.takeUnsent()
        if !unsent.isEmpty { analytics.setPersonProperties(unsent) }
    }

    /// A Sentry tag on every later event (`Sentry.setTag`)
    func setTag(_ value: String, key: String) {
        tags[key] = value
        if isEnabled { crashes.setTag(value, key: key) }
    }

    /// Session replay draws the whole window again on the main thread every second, which over a live map takes several
    /// frames each time. A screen with one turns it off while it is up.
    func pauseReplay() {
        replayPauses += 1
        if isEnabled, replayPauses == 1 { crashes.setReplayPaused(true) }
    }

    func resumeReplay() {
        replayPauses = max(0, replayPauses - 1)
        if isEnabled, replayPauses == 0 { crashes.setReplayPaused(false) }
    }

    func capture(_ error: any Error, tags: [String: String] = [:]) {
        guard isEnabled else { return }
        crashes.capture(error, tags: tags, extras: [:], report: nil)
    }

    /// A query that failed for good, unless it's an expected "no routes" or a request a suspension cut off (RN's
    /// `QueryCache` `onError`). The key's name only: its values hold station ids.
    func captureQueryError(_ error: any Error, queryName: String) {
        guard isEnabled,
            let report = QueryErrorReport.make(for: error, isActive: isAppActive, lastStateChange: lastAppStateChange)
        else { return }
        crashes.capture(error, tags: ["source": "react-query"], extras: ["queryKey": queryName], report: report)
    }

    private func observeAppState() {
        let center = NotificationCenter.default
        let changes: [(Notification.Name, Bool)] = [
            (UIApplication.didBecomeActiveNotification, true),
            (UIApplication.willResignActiveNotification, false),
            (UIApplication.didEnterBackgroundNotification, false),
        ]
        observers = changes.map { name, active in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isAppActive = active
                    self?.lastAppStateChange = .now
                }
            }
        }
    }

    #if DEBUG
    /// `-FeatureFlags "key=value;…"`: true/false set a flag, anything else turns it on with that payload (Android's
    /// debug overrides)
    static func parseOverrides(_ text: String) -> FeatureFlagSnapshot {
        var values: [String: FeatureFlagValue] = [:]
        var payloads: [String: String] = [:]
        for entry in text.split(whereSeparator: { $0 == ";" || $0 == "," }) {
            let parts = entry.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[1] {
            case "true": values[parts[0]] = .bool(true)
            case "false": values[parts[0]] = .bool(false)
            default:
                values[parts[0]] = .bool(true)
                payloads[parts[0]] = parts[1]
            }
        }
        return FeatureFlagSnapshot(loaded: true, values: values, payloads: payloads)
    }
    #endif
}
