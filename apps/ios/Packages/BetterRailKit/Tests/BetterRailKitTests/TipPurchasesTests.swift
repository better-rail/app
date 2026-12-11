import Foundation
import Testing

@testable import BetterRailKit

private struct Failure: Error, Equatable {
    var name: String
}

/// StoreKit and the settings store, recording the order of their side effects
@MainActor
private final class TipHarness: TipStore, TipLedgerStore {
    var ledger = TipLedger()
    var events: [String] = []
    var calls: [String: Int] = [:]
    /// One-shot failures by operation: "product", "persist", "finish", "track"
    var failNext: [String: Failure] = [:]
    var missingNextProduct = false
    var holdNextFinish = false
    private var finishGate: CheckedContinuation<Void, Never>?
    var trackingErrors = 0
    var unfinished: [TipPurchase] = []

    init(recorded: [String] = []) {
        ledger.recordedTipTransactionIds = recorded
    }

    private func call(_ name: String) throws {
        calls[name, default: 0] += 1
        if let failure = failNext.removeValue(forKey: name) { throw failure }
    }

    func product(id: String) async throws -> TipProduct? {
        try call("product")
        if missingNextProduct {
            missingNextProduct = false
            return nil
        }
        return TipProduct(id: id, title: "Tip", price: 10, currency: "ILS")
    }

    func finish(_ purchase: TipPurchase) async throws {
        try call("finish")
        if holdNextFinish {
            holdNextFinish = false
            await withCheckedContinuation { finishGate = $0 }
        }
        events.append("finish")
    }

    func releaseFinish() {
        finishGate?.resume()
        finishGate = nil
    }

    func unfinishedPurchases() async throws -> [TipPurchase] { unfinished }

    func hasRecordedTip(_ transactionId: String) -> Bool { ledger.hasRecordedTip(transactionId) }

    func recordTip(_ transactionId: String, amount: Double) {
        calls["record", default: 0] += 1
        ledger.recordTip(transactionId, amount: amount)
        events.append("record")
    }

    /// What persist wrote last: the ledger as it was when the write began
    var disk = TipLedger()
    var holdNextPersist = false
    private var persistGate: CheckedContinuation<Void, Never>?

    func releasePersist() {
        persistGate?.resume()
        persistGate = nil
    }

    func persist() async throws {
        try call("persist")
        let snapshot = ledger
        if holdNextPersist {
            holdNextPersist = false
            await withCheckedContinuation { persistGate = $0 }
        }
        disk = snapshot
        events.append("persist")
    }

    lazy var processor = TipPurchaseProcessor(
        store: self, ledger: self,
        track: { [unowned self] _ in
            try call("track")
            events.append("track")
        },
        onTrackingError: { [unowned self] _ in trackingErrors += 1 }
    )

    var paid = 0
    var pendingChanges: [Bool] = []
    var processingErrors: [Failure] = []

    lazy var queue = TipPurchaseQueue(
        process: { [unowned self] in try await processor.process($0) },
        hasRecordedTip: { [unowned self] in hasRecordedTip($0) },
        onPaid: { [unowned self] _ in paid += 1 },
        onPendingChange: { [unowned self] in pendingChanges.append($0) },
        onProcessingError: { [unowned self] in processingErrors.append($0 as! Failure) }
    )
}

private let purchase = TipPurchase(transactionId: "transaction-1", productId: "better_rail_tip_1")

/// `tip-purchases.test.js`
@MainActor
struct TipPurchaseProcessorTests {
    @Test func liveEventsRacingRecoveryRecordTrackAndFinishATipOnlyOnce() async throws {
        let s = TipHarness()
        async let first = s.processor.process(purchase)
        async let second = s.processor.process(purchase)
        _ = try await (first, second)
        #expect(try await s.processor.process(purchase) == false)

        #expect(s.ledger.totalTip == 10)
        #expect(s.calls["product"] == 1)
        #expect(s.events == ["record", "persist", "track", "finish"])
    }

    @Test func concurrentTipsCantOverwriteEachOthersSavedLedger() async throws {
        let s = TipHarness()
        s.holdNextPersist = true
        let second = TipPurchase(transactionId: "transaction-2", productId: purchase.productId)
        async let first: Bool = s.processor.process(purchase)
        async let other: Bool = s.processor.process(second)
        // Both recorded while the first write, holding only the first tip, is still in flight
        while s.calls["record"] != 2 { await Task.yield() }
        s.releasePersist()
        _ = try await (first, other)

        #expect(s.disk.totalTip == 20)
        #expect(Set(s.disk.recordedTipTransactionIds) == ["transaction-1", "transaction-2"])
        #expect(s.calls["finish"] == 2)
    }

    @Test func ledgersSavedBeforeTransactionIdsExistedDecodeWithRNDefaults() throws {
        let old = try JSONDecoder().decode(TipLedger.self, from: Data(#"{"totalTip":15}"#.utf8))
        #expect(old == TipLedger(totalTip: 15, recordedTipTransactionIds: []))
        #expect(try JSONDecoder().decode(TipLedger.self, from: Data("{}".utf8)) == TipLedger())
    }

    @Test func theSameConsumableCanBeTippedAgainWithANewTransactionId() async throws {
        let s = TipHarness()
        try await s.processor.process(purchase)
        try await s.processor.process(TipPurchase(transactionId: "transaction-2", productId: purchase.productId))
        #expect(s.ledger.totalTip == 20)
        #expect(s.calls["track"] == 2)
        #expect(s.calls["finish"] == 2)
    }

    @Test func pendingAndUnrelatedPurchasesAreNeverCountedOrFinished() async throws {
        let s = TipHarness()
        for update in [
            TipPurchase(transactionId: "transaction-1", productId: purchase.productId, state: .pending),
            TipPurchase(transactionId: "transaction-1", productId: "a-subscription"),
            TipPurchase(transactionId: "", productId: purchase.productId),
        ] {
            #expect(try await s.processor.process(update) == false)
        }
        #expect(s.calls["record"] == nil)
        #expect(s.calls["finish"] == nil)
    }

    @Test func aMissingProductPriceLeavesThePurchaseRecoverable() async throws {
        let s = TipHarness()
        s.missingNextProduct = true
        await #expect(throws: TipPurchaseError.missingPrice(productId: purchase.productId)) {
            try await s.processor.process(purchase)
        }
        #expect(s.calls["finish"] == nil)
        #expect(s.ledger.totalTip == 0)

        try await s.processor.process(purchase)
        #expect(s.ledger.totalTip == 10)
        #expect(s.calls["finish"] == 1)
    }

    @Test func failedPersistencePreventsFinishingAndARetryDoesNotDoubleTheTotal() async throws {
        let s = TipHarness()
        s.failNext["persist"] = Failure(name: "disk unavailable")
        await #expect(throws: Failure(name: "disk unavailable")) { try await s.processor.process(purchase) }
        #expect(s.calls["finish"] == nil)
        #expect(s.calls["track"] == nil)

        try await s.processor.process(purchase)
        #expect(s.ledger.totalTip == 10)
        #expect(s.calls["persist"] == 2)
        #expect(s.calls["finish"] == 1)
    }

    @Test func failedFinishingCanBeRetriedWithoutCountingOrTrackingThePurchaseAgain() async throws {
        let s = TipHarness()
        s.failNext["finish"] = Failure(name: "StoreKit disconnected")
        await #expect(throws: Failure.self) { try await s.processor.process(purchase) }
        try await s.processor.process(purchase)

        #expect(s.ledger.totalTip == 10)
        #expect(s.calls["track"] == 1)
        #expect(s.calls["finish"] == 2)
    }

    @Test func relaunchRecoversAnAlreadyRecordedTipWithoutNeedingAProductLookup() async throws {
        let s = TipHarness(recorded: [purchase.transactionId])
        #expect(try await s.processor.process(purchase) == false)
        #expect(s.calls["product"] == nil)
        #expect(s.calls["record"] == nil)
        #expect(s.calls["track"] == nil)
        #expect(s.calls["finish"] == 1)
    }

    @Test func analyticsFailureDoesNotPreventFinishingAPaidTip() async throws {
        let s = TipHarness()
        s.failNext["track"] = Failure(name: "analytics unavailable")
        try await s.processor.process(purchase)
        #expect(s.ledger.totalTip == 10)
        #expect(s.trackingErrors == 1)
        #expect(s.calls["finish"] == 1)
    }
}

@MainActor
struct TipPurchaseQueueTests {
    @Test func confirmsPaymentImmediatelyBeforeProcessingFinishesAndBlocksAnotherTip() async {
        let s = TipHarness()
        s.holdNextFinish = true
        let processing = Task { await s.queue.handlePurchase(purchase) }
        // Let the product lookup and persistence complete, leaving only StoreKit finishing pending
        while s.calls["finish"] == nil { await Task.yield() }

        #expect(s.paid == 1)
        #expect(s.queue.hasPending)
        #expect(s.pendingChanges.last == true)
        s.releaseFinish()
        await processing.value

        #expect(!s.queue.hasPending)
        #expect(s.pendingChanges.last == false)
    }

    @Test(arguments: ["product", "persist", "finish"])
    func aPostPaymentFailurePreservesSuccessAndStaysBlockedUntilRetrySucceeds(operation: String) async {
        let s = TipHarness()
        let failure = Failure(name: "\(operation) unavailable")
        s.failNext[operation] = failure

        await s.queue.handlePurchase(purchase)
        #expect(s.paid == 1)
        #expect(s.processingErrors == [failure])
        #expect(s.queue.hasPending)
        #expect(s.pendingChanges.last == true)

        await s.queue.retry()
        #expect(!s.queue.hasPending)
        #expect(s.pendingChanges.last == false)
        #expect(s.paid == 1)
        #expect(s.ledger.totalTip == 10)
    }

    @Test func duplicateCallbacksAndRecoveryRetriesDoNotShowAnotherThankYou() async {
        let s = TipHarness()
        async let a: Void = s.queue.handlePurchase(purchase)
        async let b: Void = s.queue.handlePurchase(purchase)
        async let c: Void = s.queue.retry()
        _ = await (a, b, c)
        await s.queue.handlePurchase(purchase)
        #expect(s.paid == 1)
        #expect(s.calls["finish"] == 1)
        #expect(!s.queue.hasPending)
    }

    @Test func recoveredRecordedTransactionsStayBlockedUntilFinishedWithoutConfirmingANewerTip() async {
        let s = TipHarness(recorded: [purchase.transactionId])
        s.failNext["finish"] = Failure(name: "StoreKit disconnected")
        await s.queue.handlePurchase(purchase)
        #expect(s.queue.hasPending)
        #expect(s.paid == 0)
        await s.queue.retry()
        #expect(!s.queue.hasPending)
        #expect(s.paid == 0)
    }

    @Test func finishingOneTransactionCannotUnlockTippingWhileAnotherNeedsRecovery() async {
        let s = TipHarness()
        s.failNext["finish"] = Failure(name: "StoreKit disconnected")
        await s.queue.handlePurchase(purchase)
        await s.queue.handlePurchase(TipPurchase(transactionId: "transaction-2", productId: purchase.productId))
        #expect(s.queue.hasPending)
        #expect(s.pendingChanges.last == true)
        await s.queue.retry()
        #expect(!s.queue.hasPending)
    }

    @Test func pendingAndUnrelatedPurchasesDoNotThankOrEnterPaidRecovery() async {
        let s = TipHarness()
        await s.queue.handlePurchase(TipPurchase(transactionId: "t", productId: purchase.productId, state: .pending))
        await s.queue.handlePurchase(TipPurchase(transactionId: "t", productId: "a-subscription"))
        #expect(!s.queue.hasPending)
        #expect(s.paid == 0)
        #expect(s.processingErrors.isEmpty)
    }

    @Test func recoveryFinishesTransactionsStoreKitLeftUnfinished() async throws {
        let s = TipHarness(recorded: [purchase.transactionId])
        s.unfinished = [purchase]
        try await s.queue.recover(from: s)
        #expect(s.calls["finish"] == 1)
        #expect(s.paid == 0)
        #expect(!s.queue.hasPending)
    }
}

/// `IOSTipIAPProvider`'s request rules
struct TipJarStateTests {
    @Test func tippingWaitsForRecoveryAndForPaidTipsToBeProcessed() {
        var state = TipJarState()
        state.setConnected(true)
        #expect(!state.canTip)
        var started = state.beginTip(productId: "better_rail_tip_1", queueHasPending: false)
        #expect(!started)

        state.hasRecovered = true
        #expect(state.canTip)
        started = state.beginTip(productId: "better_rail_tip_1", queueHasPending: true)
        #expect(!started)
        started = state.beginTip(productId: "a-subscription", queueHasPending: false)
        #expect(!started)
        started = state.beginTip(productId: "better_rail_tip_1", queueHasPending: false)
        #expect(started)
        // One tip at a time
        started = state.beginTip(productId: "better_rail_tip_2", queueHasPending: false)
        #expect(!started)

        // Reconnecting recovers again
        state.setConnected(true)
        #expect(!state.hasRecovered)
    }

    @Test func thanksOnlyForTheRequestedTipAndAskToBuyWaitsForItsFinalEvent() {
        var state = TipJarState()
        state.setConnected(true)
        state.hasRecovered = true
        _ = state.beginTip(productId: "better_rail_tip_2", queueHasPending: false)

        // A recovered older tip doesn't confirm the new request
        state.paid(TipPurchase(transactionId: "old", productId: "better_rail_tip_1"))
        #expect(!state.showThanks)

        var showsFailure = state.requestFailed(productId: "better_rail_tip_2", .deferred)
        #expect(!showsFailure)
        #expect(state.isDeferred && !state.canTip)
        state.paid(TipPurchase(transactionId: "new", productId: "better_rail_tip_2"))
        #expect(state.showThanks && !state.isDeferred && state.canTip)

        // Errors without an active request are diagnostics only
        showsFailure = state.purchaseFailed(.other)
        #expect(!showsFailure)
        _ = state.beginTip(productId: "better_rail_tip_1", queueHasPending: false)
        showsFailure = state.purchaseFailed(.cancelled)
        #expect(!showsFailure)
        #expect(state.canTip)
    }
}
