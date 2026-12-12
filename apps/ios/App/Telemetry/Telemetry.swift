import BetterRailKit
import Foundation
import LegacyImport

/// PostHog's surface, as the app uses it (`services/analytics`)
@MainActor
protocol AnalyticsClient: AnyObject {
    /// Starts the SDK as the RN app's person (`distinctId`), or a new one
    func start(distinctId: String?)
    func capture(_ event: String, properties: [String: any Sendable])
    func trackPurchase(_ product: TipProduct)
    /// A person property (`setAnalyticsUserProperty`)
    func setUserProperty(_ name: String, _ value: String)
    func setOptedOut(_ optedOut: Bool)
    func reset()
}

/// Sentry's surface
@MainActor
protocol CrashReporter: AnyObject {
    func start()
    func capture(_ error: any Error, tags: [String: String])
    func close()
}

// TODO(phase 4): posthog-ios (EU host) and sentry-cocoa (new `ios` project) behind these.
final class NoopAnalytics: AnalyticsClient {
    func start(distinctId: String?) {}
    func capture(_ event: String, properties: [String: any Sendable]) {}
    func trackPurchase(_ product: TipProduct) {}
    func setUserProperty(_ name: String, _ value: String) {}
    func setOptedOut(_ optedOut: Bool) {}
    func reset() {}
}

final class NoopCrashReporter: CrashReporter {
    func start() {}
    func capture(_ error: any Error, tags: [String: String]) {}
    func close() {}
}

/// Analytics and crash reports behind the telemetry gate: nothing reaches either SDK until the RN opt-out and PostHog
/// identity are read, and nothing at all while telemetry is off. Events before that are dropped, as Android keeps both
/// SDKs off.
@MainActor
final class Telemetry {
    private let analytics: any AnalyticsClient
    private let crashes: any CrashReporter
    private(set) var isEnabled = false

    init(analytics: any AnalyticsClient, crashes: any CrashReporter) {
        self.analytics = analytics
        self.crashes = crashes
    }

    /// Waits for the gate, then starts both SDKs if telemetry is on.
    func start(after gate: TelemetryGate) async {
        guard let decision = try? await gate.resolved() else { return }
        setEnabled(decision.enabled, distinctId: decision.distinctId)
    }

    /// The Privacy switch, once the gate opened
    func setEnabled(_ enabled: Bool, distinctId: String? = nil) {
        isEnabled = enabled
        analytics.setOptedOut(!enabled)
        if enabled {
            analytics.start(distinctId: distinctId)
            crashes.start()
        } else {
            crashes.close()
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

    func setUserProperty(_ name: String, _ value: String) {
        guard isEnabled else { return }
        analytics.setUserProperty(name, value)
    }

    func capture(_ error: any Error, tags: [String: String] = [:]) {
        guard isEnabled else { return }
        crashes.capture(error, tags: tags)
    }
}
