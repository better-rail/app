/// The tip jar's request state (`IOSTipIAPProvider` in `tip-iap-provider.tsx`): one tip at a time, none until
/// unfinished transactions are recovered, and a thank-you only for the tip the rider asked for.
public struct TipJarState: Sendable, Hashable {
    public enum Failure: Sendable, Hashable {
        case cancelled
        /// Ask to Buy or another pending payment
        case deferred
        /// Purchases aren't available (e.g. restricted by Screen Time)
        case unavailable
        case other
    }

    public private(set) var connected = false
    /// Unfinished-transaction recovery succeeded since the store connected
    public var hasRecovered = false
    public private(set) var requestedProductId: String?
    public private(set) var isPurchasing = false
    public private(set) var isDeferred = false
    /// A paid tip is still being counted or finished (`TipPurchaseQueue`'s pending state)
    public var isProcessing = false
    public private(set) var showThanks = false
    private var reportedUnavailable = false

    public init() {}

    public var canTip: Bool { connected && hasRecovered && !isPurchasing && !isDeferred && !isProcessing }
    /// Purchases are restricted on the device
    public var isUnavailable: Bool { reportedUnavailable && !connected }

    /// A new connection must recover again before tipping.
    public mutating func setConnected(_ connected: Bool) {
        self.connected = connected
        hasRecovered = false
    }

    /// `requestTip`'s guard: true when the purchase may be requested, which marks it in progress.
    public mutating func beginTip(productId: String, queueHasPending: Bool) -> Bool {
        guard connected, hasRecovered, requestedProductId == nil, !queueHasPending, TipProducts.ids.contains(productId)
        else { return false }
        requestedProductId = productId
        isPurchasing = true
        return true
    }

    /// A transaction update, before the queue handles it: a pending one for the requested tip is deferred.
    public mutating func purchaseUpdated(_ purchase: TipPurchase) {
        guard purchase.state == .pending, requestedProductId == purchase.productId else { return }
        isDeferred = true
        isPurchasing = false
    }

    /// The queue's `onPaid`: thanks only for the requested tip, not a recovered or older one.
    public mutating func paid(_ purchase: TipPurchase) {
        guard requestedProductId == purchase.productId else { return }
        requestedProductId = nil
        isDeferred = false
        isPurchasing = false
        showThanks = true
    }

    public mutating func dismissThanks() { showThanks = false }

    /// A purchase error event (`onPurchaseError`). Returns whether to show "purchase failed": only for an active
    /// request; errors without one (finishing a paid transaction can emit them) are diagnostics.
    public mutating func purchaseFailed(_ failure: Failure) -> Bool {
        if failure == .unavailable { reportedUnavailable = true }
        guard requestedProductId != nil else { return false }
        if failure == .deferred {
            isDeferred = true
            isPurchasing = false
            return false
        }
        clearRequest()
        return failure != .cancelled
    }

    /// The purchase request itself failed (`requestTip`'s catch); some failures never reach `purchaseFailed`. Returns
    /// whether to show "purchase failed".
    public mutating func requestFailed(productId: String, _ failure: Failure) -> Bool {
        let isRequested = requestedProductId == productId
        // Ask to Buy rejects rather than delivering a pending purchase; keep the request until its final event
        if isRequested && failure == .deferred {
            isDeferred = true
            isPurchasing = false
            return false
        }
        if isRequested { clearRequest() }
        return isRequested && failure != .cancelled
    }

    private mutating func clearRequest() {
        requestedProductId = nil
        isDeferred = false
        isPurchasing = false
    }
}
