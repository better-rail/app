import BetterRailKit
import Foundation
import LegacyImport
import Observation
import StoreKit

/// A tip product as the jar lists it
struct TipOffer: Identifiable, Hashable, Sendable {
    var id: String
    var price: Decimal
    /// StoreKit's localized price ("₪9.90")
    var displayPrice: String
    var currencyCode: String
}

/// How a purchase request ended (`requestPurchase` and its error events)
enum TipPurchaseRequestResult: Sendable {
    case purchased(TipPurchase)
    /// Ask to Buy or another approval: the transaction arrives later through `Transaction.updates`
    case pending
    case failed(TipJarState.Failure, message: String?)
}

/// The purchase side of StoreKit, next to the kit's `TipStore`: the catalog and the purchase sheet.
protocol TipShop: TipStore {
    /// False when purchases are restricted on the device (Screen Time)
    var canMakePayments: Bool { get }
    func offers(ids: [String]) async throws -> [TipOffer]
    func purchase(id: String) async -> TipPurchaseRequestResult
}

/// The tip jar's StoreKit side (`TipIAPProvider`): counts and finishes every tip transaction, from live updates and from
/// launch recovery, and runs the screen's purchase requests through `TipJarState`. Starts only once the RN tip ledger
/// is imported.
@MainActor
@Observable
final class TipJar {
    private(set) var isProcessing = false
    /// Unfinished transactions were taken once; tipping waits for it
    private(set) var hasRecovered = false
    /// The latest newly paid tip, for the thank-you
    private(set) var lastPaid: TipPurchase?
    /// One tip at a time, the thank-you and the unavailable state
    private(set) var state = TipJarState()
    /// Every tip product, cheapest first; empty until the whole catalog loaded
    private(set) var offers: [TipOffer] = []
    /// A failed purchase to tell the rider about (RN's "Purchase failed" toast); the screen clears it once shown
    var failureMessage: FailureMessage?

    struct FailureMessage: Identifiable, Equatable {
        let id = UUID()
        var message: String?
    }

    @ObservationIgnored private let store: any TipShop
    @ObservationIgnored private let telemetry: Telemetry
    @ObservationIgnored private var queue: TipPurchaseQueue!
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var loadingOffers = false
    @ObservationIgnored private var isRecovering = false
    @ObservationIgnored private var retries: Task<Void, Never>?

    init(store: any TipShop, ledger: SettingsStore, telemetry: Telemetry) {
        self.store = store
        self.telemetry = telemetry
        let processor = TipPurchaseProcessor(
            store: store, ledger: ledger, track: { [telemetry] in telemetry.trackPurchase($0) },
            onTrackingError: { [telemetry] in telemetry.capture($0) })
        queue = TipPurchaseQueue(
            process: { try await processor.process($0) },
            hasRecordedTip: { ledger.hasRecordedTip($0) },
            onPaid: { [weak self] in
                self?.lastPaid = $0
                self?.state.paid($0)
            },
            onPendingChange: { [weak self] in
                self?.isProcessing = $0
                self?.state.isProcessing = $0
            },
            onProcessingError: { [telemetry] in telemetry.capture($0) })
    }

    /// Waits for the tips gate, then listens for transactions and recovers the unfinished ones.
    func start(after gate: ImportGate) async {
        guard (try? await gate.wait()) != nil, updates == nil else { return }
        state.setConnected(store.canMakePayments)
        if !store.canMakePayments { _ = state.purchaseFailed(.unavailable) }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result else { continue }
                let purchase = TipPurchase(transaction)
                self?.state.purchaseUpdated(purchase)
                await self?.queue.handlePurchase(purchase)
            }
        }
        retries = Task { [weak self] in await self?.retryWhilePending() }
        await recover()
    }

    /// Again on every foreground (RN's `AppState` listener): retries the transactions still waiting to be counted and
    /// takes any StoreKit left unfinished, even after the first recovery succeeded
    func recover() async {
        guard updates != nil, !isRecovering else { return }
        isRecovering = true
        defer { isRecovering = false }
        do {
            try await queue.recover(from: store)
            hasRecovered = true
            state.hasRecovered = true
        } catch {
            telemetry.capture(error)
        }
    }

    /// RN's 5 s timer: recovery until it succeeds once, then the pending transactions, so a failed write doesn't block
    /// tipping until the next foreground
    private func retryWhilePending() async {
        while (try? await Task.sleep(for: .seconds(5))) != nil {
            if !hasRecovered {
                await recover()
            } else if queue.hasPending, !isRecovering {
                await queue.retry()
            }
        }
    }

    /// Loads the catalog unless it's complete; the screen retries while it isn't (RN's 5 s retry)
    func loadOffers() async {
        guard offers.isEmpty, !loadingOffers else { return }
        loadingOffers = true
        defer { loadingOffers = false }
        do {
            let loaded = try await store.offers(ids: TipProducts.ids)
            // RN shows the rows only with every product
            guard TipProducts.ids.allSatisfy({ id in loaded.contains { $0.id == id } }) else { return }
            offers = loaded.filter { TipProducts.ids.contains($0.id) }.sorted { $0.price < $1.price }
        } catch {
            telemetry.capture(error)
        }
    }

    /// `requestTip`: one purchase at a time, and none until recovery succeeded
    func requestTip(_ productId: String) async {
        guard state.beginTip(productId: productId, queueHasPending: queue.hasPending) else { return }
        switch await store.purchase(id: productId) {
        case .purchased(let purchase):
            await queue.handlePurchase(purchase)
            // A replay the ledger already counted doesn't reach onPaid; the request still ends
            state.paid(purchase)
        case .pending:
            _ = state.requestFailed(productId: productId, .deferred)
        case .failed(let failure, let message):
            if failure == .unavailable { _ = state.purchaseFailed(.unavailable) }
            if state.requestFailed(productId: productId, failure) { failureMessage = FailureMessage(message: message) }
        }
    }

    func dismissThanks() {
        state.dismissThanks()
    }

    #if DEBUG
    /// `-TipJarFixture`: the catalog without StoreKit, for checking the screen on a simulator. The screen doesn't
    /// purchase in this mode.
    func showFixture() {
        state.setConnected(true)
        state.hasRecovered = true
        offers = [("1", 9.9, "₪9.90"), ("2", 19.9, "₪19.90"), ("3", 34.9, "₪34.90"), ("4", 69.9, "₪69.90")].map {
            TipOffer(id: "better_rail_tip_\($0.0)", price: Decimal($0.1), displayPrice: $0.2, currencyCode: "ILS")
        }
    }
    #endif
}
