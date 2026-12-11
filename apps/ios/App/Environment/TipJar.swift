import BetterRailKit
import LegacyImport
import Observation
import StoreKit

/// The tip jar's StoreKit side (`TipIAPProvider`): counts and finishes every tip transaction, from live updates and from
/// launch recovery. Starts only once the RN tip ledger is imported. The screen comes in phase 4.
@MainActor
@Observable
final class TipJar {
    private(set) var isProcessing = false
    /// Unfinished transactions were taken once; tipping waits for it
    private(set) var hasRecovered = false
    /// The latest newly paid tip, for the thank-you
    private(set) var lastPaid: TipPurchase?

    @ObservationIgnored private let store: any TipStore
    @ObservationIgnored private let telemetry: Telemetry
    @ObservationIgnored private var queue: TipPurchaseQueue!
    @ObservationIgnored private var updates: Task<Void, Never>?

    init(store: any TipStore, ledger: SettingsStore, telemetry: Telemetry) {
        self.store = store
        self.telemetry = telemetry
        let processor = TipPurchaseProcessor(
            store: store, ledger: ledger, track: { [telemetry] in telemetry.trackPurchase($0) },
            onTrackingError: { [telemetry] in telemetry.capture($0) })
        queue = TipPurchaseQueue(
            process: { try await processor.process($0) },
            hasRecordedTip: { ledger.hasRecordedTip($0) },
            onPaid: { [weak self] in self?.lastPaid = $0 },
            onPendingChange: { [weak self] in self?.isProcessing = $0 },
            onProcessingError: { [telemetry] in telemetry.capture($0) })
    }

    /// Waits for the tips gate, then listens for transactions and recovers the unfinished ones.
    func start(after gate: ImportGate) async {
        guard (try? await gate.wait()) != nil, updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else { continue }
                await self?.queue.handlePurchase(TipPurchase(transaction))
            }
        }
        await recover()
    }

    /// Again on foreground until it succeeds once
    func recover() async {
        guard updates != nil, !hasRecovered else { return }
        do {
            try await queue.recover(from: store)
            hasRecovered = true
        } catch {
            telemetry.capture(error)
        }
    }
}
