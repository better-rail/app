import BetterRailKit
import Foundation

/// How the data a gate guards was resolved
public enum ImportResolution: Sendable, Hashable {
    /// Imported, known to be absent, or erased by "Delete all data": the native store is the rider's
    case complete
    /// The RN data stayed unreadable and was given up: the native store holds only what the rider added here, so
    /// don't publish its emptiness as theirs
    case givenUp
}

/// Opens once, when the data it guards is resolved and its native store is loaded. Never closes.
@MainActor
public final class ImportGate {
    public private(set) var resolution: ImportResolution?
    private var waiters: [UUID: CheckedContinuation<ImportResolution, any Error>] = [:]

    nonisolated init() {}

    public var isResolved: Bool { resolution != nil }

    /// Returns once the gate is open; throws `CancellationError` when the waiting task is cancelled.
    public func wait() async throws -> ImportResolution {
        if let resolution { return resolution }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let resolution {
                    continuation.resume(returning: resolution)
                } else if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiter(id) }
        }
    }

    func resolve(_ resolution: ImportResolution) {
        guard self.resolution == nil else { return }
        self.resolution = resolution
        let waiting = waiters.values
        waiters = [:]
        for waiter in waiting { waiter.resume(returning: resolution) }
    }

    private func cancelWaiter(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
}

/// What telemetry may do at launch, once the opt-out and the PostHog identity are read. Afterwards the Privacy switch
/// drives it.
public struct TelemetryDecision: Sendable, Hashable {
    /// Sentry captures, PostHog events and person properties may run. PostHog's flags load either way (`TelemetryMode`).
    public var enabled: Bool
    /// The RN app's PostHog id, to seed posthog-ios with so the person carries over (and the flag request uses it)
    public var distinctId: String?

    public init(enabled: Bool, distinctId: String?) {
        self.enabled = enabled
        self.distinctId = distinctId
    }
}

/// What runs for a telemetry choice. Opting out stops every capture but not PostHog's flag request, as
/// posthog-react-native's `optOut()` drops events and `$set`s yet still loads flags with the same distinct id, so the
/// `force-app-update` and `jerusalem-vouchers` switches reach every rider.
public struct TelemetryMode: Sendable, Hashable {
    /// PostHog events, person properties and Sentry
    public var capture: Bool
    /// PostHog's `/flags` request (without the SDK while `capture` is off, `PostHogFlagsRequest`), nothing else
    public var featureFlags: Bool

    /// - Parameter allowedInBuild: false in a Debug build launched without `-TelemetryInDebug YES`: nothing runs
    public init(enabled: Bool, allowedInBuild: Bool) {
        capture = enabled && allowedInBuild
        featureFlags = allowedInBuild
    }
}

/// No PostHog event, flag request or Sentry capture until the opt-out (`root.user.disableTelemetry`,
/// `telemetry_disabled`) and the PostHog identity are read, so the first flag request already uses the imported
/// distinct id. While they're unreadable telemetry stays off, and if they are given up it resolves as off: only the
/// Privacy switch turns it on. Off still loads flags (`TelemetryMode`).
@MainActor
public final class TelemetryGate {
    public let gate = ImportGate()
    /// Nil until resolved: everything stays off
    public private(set) var decision: TelemetryDecision?

    nonisolated init() {}

    public var isEnabled: Bool { decision?.enabled ?? false }

    /// Waits for the decision; throws `CancellationError` when the waiting task is cancelled.
    public func resolved() async throws -> TelemetryDecision {
        _ = try await gate.wait()
        return decision ?? TelemetryDecision(enabled: false, distinctId: nil)
    }

    func resolve(_ decision: TelemetryDecision, _ resolution: ImportResolution) {
        guard self.decision == nil else { return }
        self.decision = decision
        gate.resolve(resolution)
    }
}

/// What must wait for the legacy import before it acts. Each opens only once its native store is loaded, and "Delete
/// all data" opens them only after the erase.
@MainActor
public final class LegacyImportGates {
    /// Opens when the device sync may send something; `DeviceSync` asks `LegacyImportCoordinator.deviceSyncAuthority`
    /// on every pass. `.givenUp`: PUT only, never DELETE.
    public let deviceSync = ImportGate()
    /// Any StoreKit transaction: `recordedTipTransactionIds` and `totalTip` are imported. `.givenUp`: RN's settings
    /// were given up and tips start from an empty baseline (StoreKit re-delivers only unfinished transactions, and RN
    /// saved each before finishing it, so a double count is unlikely).
    public let tips = ImportGate()
    /// The first watch or quick-action publish: favorites are imported. `.givenUp`: publish only a non-empty list.
    public let favorites = ImportGate()
    /// Anything that reads the live ride: opening the active ride, adopting a push-started ride, the arrival alarm's
    /// first refresh. `.givenUp`: the RN ride was unreadable, so the native store holds only rides started here.
    public let ride = ImportGate()
    public let telemetry = TelemetryGate()

    nonisolated init() {}
}
