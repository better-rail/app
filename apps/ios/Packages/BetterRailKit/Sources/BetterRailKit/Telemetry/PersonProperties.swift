import Foundation

/// The PostHog person properties cached across launches, and the values PostHog was already sent
/// (`posthog-user-properties.ts`). The SDK's `$set` dedupe is in memory only, so each launch sends just what changed
/// since the last `$set`. Kept in `AppBookkeeping` under RN's keys, so RN's cache carries over.
public final class PersonProperties: @unchecked Sendable {
    private let bookkeeping: AppBookkeeping
    private let lock = NSLock()

    public init(bookkeeping: AppBookkeeping) {
        self.bookkeeping = bookkeeping
    }

    /// The cached properties (`getCachedPosthogProperties`)
    public var all: [String: String] { lock.withLock { bookkeeping.posthogUserProperties ?? [:] } }

    /// Caches the values and returns the ones that changed (`setCachedPosthogProperties`)
    @discardableResult
    public func merge(_ updates: [String: String]) -> [String: String] {
        lock.withLock {
            var cache = bookkeeping.posthogUserProperties ?? [:]
            let changed = updates.filter { cache[$0.key] != $0.value }
            guard !changed.isEmpty else { return [:] }
            cache.merge(changed) { _, new in new }
            bookkeeping.setPosthogUserProperties(cache, sent: bookkeeping.posthogUserPropertiesSent)
            return changed
        }
    }

    /// The cached properties PostHog wasn't sent yet, recorded as sent (`takeUnsentPosthogProperties`)
    public func takeUnsent() -> [String: String] {
        lock.withLock {
            let cache = bookkeeping.posthogUserProperties ?? [:]
            var sent = bookkeeping.posthogUserPropertiesSent ?? [:]
            let unsent = cache.filter { sent[$0.key] != $0.value }
            guard !unsent.isEmpty else { return [:] }
            sent.merge(unsent) { _, new in new }
            bookkeeping.setPosthogUserProperties(cache, sent: sent)
            return unsent
        }
    }

    /// The next take resends everything, after opting back in (`resetSentPosthogProperties`)
    public func resetSent() {
        lock.withLock { bookkeeping.setPosthogUserProperties(bookkeeping.posthogUserProperties, sent: [:]) }
    }
}
