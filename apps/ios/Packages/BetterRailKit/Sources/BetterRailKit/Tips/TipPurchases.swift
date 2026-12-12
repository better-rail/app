import Foundation

/// The tip jar's consumables (`TIP_PRODUCT_IDS` in `tip-purchases.ts`).
public enum TipProducts {
    public static let ids = ["better_rail_tip_1", "better_rail_tip_2", "better_rail_tip_3", "better_rail_tip_4"]
}

/// A StoreKit transaction, as the tip jar sees it.
public struct TipPurchase: Sendable, Hashable {
    public enum State: Sendable, Hashable { case purchased, pending }

    public var transactionId: String
    public var productId: String
    public var state: State

    public init(transactionId: String, productId: String, state: State = .purchased) {
        self.transactionId = transactionId
        self.productId = productId
        self.state = state
    }

    /// A paid tip: purchased, with an id, for one of the tip products (`isPaidTip`)
    public var isPaidTip: Bool {
        state == .purchased && !transactionId.isEmpty && TipProducts.ids.contains(productId)
    }
}

public struct TipProduct: Sendable, Hashable {
    public var id: String
    public var title: String
    public var price: Double
    public var currency: String

    public init(id: String, title: String, price: Double, currency: String) {
        self.id = id
        self.title = title
        self.price = price
        self.currency = currency
    }
}

/// The tips persisted in settings: the running total and every counted transaction (`recordTip` in `settings.ts`).
public struct TipLedger: Sendable, Codable, Hashable {
    public var totalTip: Double
    public var recordedTipTransactionIds: [String]

    public init(totalTip: Double = 0, recordedTipTransactionIds: [String] = []) {
        self.totalTip = totalTip
        self.recordedTipTransactionIds = recordedTipTransactionIds
    }

    private enum CodingKeys: String, CodingKey { case totalTip, recordedTipTransactionIds }

    /// RN's defaults for each field: settings from before `recordedTipTransactionIds` existed hold only `totalTip`
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        totalTip = try container.decodeIfPresent(Double.self, forKey: .totalTip) ?? 0
        recordedTipTransactionIds =
            try container.decodeIfPresent([String].self, forKey: .recordedTipTransactionIds) ?? []
    }

    public func hasRecordedTip(_ transactionId: String) -> Bool {
        recordedTipTransactionIds.contains(transactionId)
    }

    /// Adds a tip once: a transaction already counted changes nothing.
    public mutating func recordTip(_ transactionId: String, amount: Double) {
        guard !hasRecordedTip(transactionId) else { return }
        totalTip += amount
        recordedTipTransactionIds.append(transactionId)
    }
}

/// StoreKit, behind a protocol so the kit stays Foundation-only; the app adapts StoreKit 2.
public protocol TipStore: Sendable {
    func product(id: String) async throws -> TipProduct?
    /// Finishes a consumable's transaction
    func finish(_ purchase: TipPurchase) async throws
    /// Transactions StoreKit delivered but the app never finished (`getPendingTransactionsIOS`)
    func unfinishedPurchases() async throws -> [TipPurchase]
}

/// Where the ledger lives (the settings store). Import RN's `recordedTipTransactionIds` and `totalTip` before handling
/// any transaction.
@MainActor
public protocol TipLedgerStore: AnyObject {
    func hasRecordedTip(_ transactionId: String) -> Bool
    func recordTip(_ transactionId: String, amount: Double)
    /// Saves the current total and transaction ids together. The processor never runs two at once, so the last write
    /// holds every recorded tip.
    func persist() async throws
}

public enum TipPurchaseError: Error, Sendable, Hashable {
    /// No usable price for the product: the transaction stays unfinished, so a later connection retries it
    case missingPrice(productId: String)
}

/// Counts and finishes tips (`createTipPurchaseProcessor`), shared by live purchase events and recovery. Each
/// transaction is counted once, saved before it's finished, and finished once, however the events race.
@MainActor
public final class TipPurchaseProcessor {
    private let store: any TipStore
    private let ledger: any TipLedgerStore
    private let track: @MainActor (TipProduct) throws -> Void
    private let onTrackingError: @MainActor (any Error) -> Void
    private var inFlight: [String: Task<Bool, any Error>] = [:]
    private var finished: Set<String> = []
    /// The latest ledger write; each waits for the one before, so an older snapshot can't land last
    private var lastCommit: Task<Void, any Error>?

    public init(
        store: any TipStore, ledger: any TipLedgerStore, track: @escaping @MainActor (TipProduct) throws -> Void,
        onTrackingError: @escaping @MainActor (any Error) -> Void
    ) {
        self.store = store
        self.ledger = ledger
        self.track = track
        self.onTrackingError = onTrackingError
    }

    /// Whether this call counted a new tip. A replay of a recorded tip finishes it but returns false, so it can't
    /// confirm a newer purchase in the UI.
    @discardableResult
    public func process(_ purchase: TipPurchase) async throws -> Bool {
        let id = purchase.transactionId
        guard purchase.isPaidTip, !finished.contains(id) else { return false }
        if let existing = inFlight[id] { return try await existing.value }

        let task = Task {
            defer { self.inFlight[id] = nil }
            return try await self.run(purchase)
        }
        inFlight[id] = task
        return try await task.value
    }

    private func run(_ purchase: TipPurchase) async throws -> Bool {
        var product: TipProduct?
        if !ledger.hasRecordedTip(purchase.transactionId) {
            guard let fetched = try await store.product(id: purchase.productId), fetched.price.isFinite,
                fetched.price > 0
            else { throw TipPurchaseError.missingPrice(productId: purchase.productId) }
            product = fetched
            ledger.recordTip(purchase.transactionId, amount: fetched.price)
        }

        // Retried even when an earlier attempt updated memory but failed to save
        try await commitLedger()
        if let product {
            do { try track(product) } catch { onTrackingError(error) }
        }
        try await store.finish(purchase)
        finished.insert(purchase.transactionId)
        return product != nil
    }

    /// Writes the ledger after every earlier write has settled, so a transaction is finished only once a write that
    /// includes it is durable.
    private func commitLedger() async throws {
        let previous = lastCommit
        let commit = Task {
            _ = await previous?.result
            try await self.ledger.persist()
        }
        lastCommit = commit
        try await commit.value
    }
}

/// Paid transactions waiting to be counted and finished (`createTipPurchaseQueue`). A confirmed payment stays a
/// success even when its accounting needs a retry; while any is pending, no new tip may start.
@MainActor
public final class TipPurchaseQueue {
    private let process: @MainActor (TipPurchase) async throws -> Bool
    private let hasRecordedTip: @MainActor (String) -> Bool
    private let onPaid: @MainActor (TipPurchase) -> Void
    private let onPendingChange: @MainActor (Bool) -> Void
    private let onProcessingError: @MainActor (any Error) -> Void
    private var pending: [(id: String, purchase: TipPurchase)] = []
    private var inFlight: [String: Task<Void, Never>] = [:]
    private var received: Set<String> = []
    private var finished: Set<String> = []

    /// - Parameters:
    ///   - onPaid: a newly paid tip, once per transaction (the thank-you)
    ///   - onProcessingError: the transaction stays queued; never report it as a failed payment
    public init(
        process: @escaping @MainActor (TipPurchase) async throws -> Bool,
        hasRecordedTip: @escaping @MainActor (String) -> Bool, onPaid: @escaping @MainActor (TipPurchase) -> Void,
        onPendingChange: @escaping @MainActor (Bool) -> Void,
        onProcessingError: @escaping @MainActor (any Error) -> Void
    ) {
        self.process = process
        self.hasRecordedTip = hasRecordedTip
        self.onPaid = onPaid
        self.onPendingChange = onPendingChange
        self.onProcessingError = onProcessingError
    }

    public var hasPending: Bool { !pending.isEmpty }

    public func handlePurchase(_ purchase: TipPurchase) async {
        let id = purchase.transactionId
        guard purchase.isPaidTip, !finished.contains(id) else { return }
        if let existing = inFlight[id] { return await existing.value }

        if !pending.contains(where: { $0.id == id }) { pending.append((id, purchase)) }
        onPendingChange(true)
        if received.insert(id).inserted, !hasRecordedTip(id) { onPaid(purchase) }

        let task = Task {
            do {
                _ = try await self.process(purchase)
                self.pending.removeAll { $0.id == id }
                self.finished.insert(id)
            } catch {
                self.onProcessingError(error)
            }
            self.onPendingChange(!self.pending.isEmpty)
            self.inFlight[id] = nil
        }
        inFlight[id] = task
        await task.value
    }

    /// Retries every pending transaction.
    public func retry() async {
        await withTaskGroup(of: Void.self) { group in
            for (_, purchase) in pending { group.addTask { await self.handlePurchase(purchase) } }
        }
    }

    /// Unfinished-transaction recovery on connecting (and on returning to the foreground until it succeeds): retry the
    /// queue, then take every transaction StoreKit left unfinished. Tipping waits until this succeeds once.
    public func recover(from store: any TipStore) async throws {
        await retry()
        let purchases = try await store.unfinishedPurchases()
        await withTaskGroup(of: Void.self) { group in
            for purchase in purchases { group.addTask { await self.handlePurchase(purchase) } }
        }
    }
}
