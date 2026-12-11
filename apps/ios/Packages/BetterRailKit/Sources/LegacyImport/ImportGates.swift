import BetterRailKit
import Foundation

/// Opens once, when the data it guards is the rider's (imported, known to be absent, or given up on). Never closes.
@MainActor
public final class ImportGate {
    public private(set) var isResolved = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    nonisolated init() {}

    /// Returns once the gate is open.
    public func wait() async {
        guard !isResolved else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    /// For `DeviceSync(isResolved:)`
    public nonisolated var check: @Sendable () async -> Bool {
        { await self.isResolved }
    }

    func resolve() {
        guard !isResolved else { return }
        isResolved = true
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume() }
    }
}

/// What telemetry may do at launch, once the opt-out and the PostHog identity are read. Afterwards the Privacy switch
/// drives it.
public struct TelemetryDecision: Sendable, Hashable {
    /// Sentry captures, PostHog events and flag requests may run
    public var enabled: Bool
    /// The RN app's PostHog id, to seed posthog-ios with so the person carries over
    public var distinctId: String?

    public init(enabled: Bool, distinctId: String?) {
        self.enabled = enabled
        self.distinctId = distinctId
    }
}

/// No PostHog event, flag request or Sentry capture until the opt-out (`root.user.disableTelemetry`,
/// `telemetry_disabled`) and the PostHog identity are read; while either is unreadable, telemetry stays off.
@MainActor
public final class TelemetryGate {
    public let gate = ImportGate()
    /// Nil until resolved: everything stays off
    public private(set) var decision: TelemetryDecision?

    nonisolated init() {}

    public var isEnabled: Bool { decision?.enabled ?? false }

    /// Waits for the decision.
    public func resolved() async -> TelemetryDecision {
        await gate.wait()
        return decision ?? TelemetryDecision(enabled: false, distinctId: nil)
    }

    func resolve(_ decision: TelemetryDecision) {
        guard self.decision == nil else { return }
        self.decision = decision
        gate.resolve()
    }
}

/// What must wait for the legacy import before it acts.
@MainActor
public final class LegacyImportGates {
    /// `PUT /device` and `DELETE /device`: the recurring rides are imported and the Keychain identity is readable.
    /// RN deletes the device when the ride list is empty, so an unread list must never look empty.
    public let deviceSync = ImportGate()
    /// Any StoreKit transaction: `recordedTipTransactionIds` and `totalTip` are imported
    public let tips = ImportGate()
    /// The first watch or quick-action publish: favorites are imported
    public let favorites = ImportGate()
    public let telemetry = TelemetryGate()

    nonisolated init() {}
}
