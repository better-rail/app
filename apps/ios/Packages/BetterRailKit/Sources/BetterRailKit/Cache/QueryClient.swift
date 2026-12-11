import Foundation

/// The app's in-memory query cache, in the spirit of react-query v3 as the RN app uses it (`_layout.tsx`), modeled on
/// Android's `QueryClient.kt`. Observers get the cached data at once and a refetch when it's stale; fetches of a key are
/// shared and owned by the client, so an observer or caller that leaves doesn't cancel a fetch others wait on; one poller
/// per key runs while an observer asked for one and the app is active; an entry is dropped `cacheTime` after its last
/// observer leaves. Nothing is written to disk.
public actor QueryClient {
    /// Data is stored boxed in its key's `Value` type, so an optional value that is nil still counts as data.
    struct Box<Value: Sendable>: Sendable {
        let value: Value
    }

    struct Snapshot: Sendable {
        var data: (any Sendable)?
        var dataUpdatedAt: Date?
        var error: (any Error)?
        var isFetching = false

        func typed<Value>(_: Value.Type) -> QueryState<Value> {
            QueryState(
                data: (data as? Box<Value>)?.value, dataUpdatedAt: dataUpdatedAt, error: error, isFetching: isFetching
            )
        }
    }

    private struct Observer {
        let options: QueryOptions
        let send: @Sendable (Snapshot) -> Void
        let finish: @Sendable () -> Void
    }

    private struct InFlight {
        let id: UUID
        /// The entry's generation when the fetch started
        let generation: Int
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<any Sendable, any Error>] = [:]
    }

    private final class Entry {
        let key: AnyHashable
        let name: String
        var cacheTime: TimeInterval
        /// The latest options asked for, for refetches no one asked for in particular (invalidation)
        var options: QueryOptions
        var fetcher: @Sendable () async throws -> any Sendable
        var state = Snapshot()
        var inFlight: InFlight?
        var observers: [UUID: Observer] = [:]
        var gc: Task<Void, Never>?
        var poll: (interval: TimeInterval, task: Task<Void, Never>)?
        /// Bumped by invalidation; a fetch that started before the bump doesn't make the data fresh
        var generation = 0
        var freshGeneration = -1
        /// Removed from the cache: nothing that lands later is kept
        var isDiscarded = false

        init(
            key: AnyHashable, name: String, options: QueryOptions,
            fetcher: @escaping @Sendable () async throws -> any Sendable
        ) {
            self.key = key
            self.name = name
            self.cacheTime = options.cacheTime
            self.options = options
            self.fetcher = fetcher
        }
    }

    private let clock: any QueryClock
    private let onError: (@Sendable (_ queryName: String, _ error: any Error) -> Void)?
    private var entries: [AnyHashable: Entry] = [:]
    private var isActive = true
    /// Bumped by `clear()`; work that started before a reset passes the epoch it saw, so it can't write after it
    public private(set) var epoch = 0

    /// - Parameter onError: a fetch that failed for good, by its key's `queryName` (RN `QueryCache` `onError`)
    public init(
        clock: any QueryClock = SystemQueryClock(),
        onError: (@Sendable (_ queryName: String, _ error: any Error) -> Void)? = nil
    ) {
        self.clock = clock
        self.onError = onError
    }

    // MARK: Queries

    /// The key's state now and on every change, fetching first when the data is stale (`useQuery`). Stop iterating to
    /// stop observing. The stream finishes when the entry is removed (`clear()`).
    /// - Parameter initialData: seeds a new entry, as fetched now (react-query `initialData`)
    public func observe<Key: QueryKey>(
        _ key: Key, options: QueryOptions, initialData: Key.Value? = nil,
        fetch: @escaping @Sendable () async throws -> Key.Value
    ) -> AsyncStream<QueryState<Key.Value>> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: QueryState<Key.Value>.self, bufferingPolicy: .bufferingNewest(1)
        )
        let entry = entry(for: key, options: options, initialData: initialData, fetch: fetch)
        let id = UUID()
        entry.observers[id] = Observer(
            options: options, send: { continuation.yield($0.typed(Key.Value.self)) }, finish: { continuation.finish() }
        )
        entry.gc?.cancel()
        entry.gc = nil
        updatePolling(entry)
        // Started before the first emission, so a cold key reads as loading rather than empty
        if isStale(entry, staleTime: options.staleTime) { start(entry, retry: options.retry) }
        continuation.yield(entry.state.typed(Key.Value.self))
        let entryID = ObjectIdentifier(entry)
        continuation.onTermination = { _ in
            Task { await self.release(key, entryID: entryID, observer: id) }
        }
        return stream
    }

    /// The data, fetching (or joining the fetch in flight) unless it's fresher than `staleTime` (`fetchQuery`). A
    /// cancelled caller stops waiting at once; the fetch carries on for anyone else.
    public func fetch<Key: QueryKey>(
        _ key: Key, options: QueryOptions = .oneShot, fetch: @escaping @Sendable () async throws -> Key.Value
    ) async throws -> Key.Value {
        let entry = entry(for: key, options: options, initialData: nil, fetch: fetch)
        if !isStale(entry, staleTime: options.staleTime), let data = entry.state.data as? Box<Key.Value> {
            return data.value
        }
        start(entry, retry: options.retry)
        guard let data = try await wait(for: entry) as? Box<Key.Value> else { throw CancellationError() }
        return data.value
    }

    public func data<Key: QueryKey>(for key: Key) -> Key.Value? {
        (entries[key]?.state.data as? Box<Key.Value>)?.value
    }

    /// Callers waiting on the key's fetch (tests)
    func waiterCount<Key: QueryKey>(for key: Key) -> Int {
        entries[key]?.inFlight?.waiters.count ?? 0
    }

    /// Rewrites the data of every matching entry in place, keeping its age (e.g. merging fresher live data).
    /// - Parameters:
    ///   - epoch: the `epoch` the caller's work started in; after a reset since then, nothing is written
    ///   - transform: nil leaves the entry alone
    public func updateData<Key: QueryKey>(
        _: Key.Type, epoch: Int? = nil, where matches: @Sendable (Key) -> Bool,
        transform: @Sendable (Key.Value) -> Key.Value?
    ) {
        if let epoch, epoch != self.epoch { return }
        for entry in entries.values {
            guard let key = entry.key.base as? Key, matches(key), let data = entry.state.data as? Box<Key.Value>,
                let updated = transform(data.value)
            else { continue }
            entry.state.data = Box(value: updated)
            broadcast(entry)
        }
    }

    /// Marks matching entries stale and refetches the observed ones; a fetch already running is followed by a new one.
    public func invalidate<Key: QueryKey>(_: Key.Type, where matches: @Sendable (Key) -> Bool) {
        for entry in entries.values {
            guard let key = entry.key.base as? Key, matches(key) else { continue }
            entry.generation += 1
            if !entry.observers.isEmpty { start(entry, retry: entry.options.retry) }
        }
    }

    /// Removes the key when its data matches, e.g. an empty answer that shouldn't stick (`removeQueries`).
    public func remove<Key: QueryKey>(_ key: Key, where matches: @Sendable (Key.Value) -> Bool) {
        guard let entry = entries[key], let data = entry.state.data as? Box<Key.Value>, matches(data.value) else {
            return
        }
        entries[key] = nil
        discard(entry)
    }

    /// "Delete all data": drops every entry, cancels their fetches and finishes their observers' streams. A fetch that
    /// lands later is ignored.
    public func clear() {
        epoch += 1
        let removed = entries.values
        entries = [:]
        for entry in removed { discard(entry) }
    }

    // MARK: App state

    /// The app came to the foreground (RN `focusManager` on `AppState` "active"): observed data that is stale refetches.
    public func appDidBecomeActive() {
        isActive = true
        for entry in entries.values {
            let observer = entry.observers.values.first {
                $0.options.refetchOnFocus && isStale(entry, staleTime: $0.options.staleTime)
            }
            if let observer { start(entry, retry: observer.options.retry) }
        }
    }

    /// The app left the foreground: polls are skipped until it's active again.
    public func appDidResignActive() {
        isActive = false
    }

    // MARK: Entries

    private func entry<Key: QueryKey>(
        for key: Key, options: QueryOptions, initialData: Key.Value?,
        fetch: @escaping @Sendable () async throws -> Key.Value
    ) -> Entry {
        let fetcher: @Sendable () async throws -> any Sendable = { Box(value: try await fetch()) }
        if let entry = entries[key] {
            entry.fetcher = fetcher
            entry.options = options
            // The longest cacheTime asked for wins, as in react-query
            entry.cacheTime = max(entry.cacheTime, options.cacheTime)
            return entry
        }
        let entry = Entry(key: key, name: Key.queryName, options: options, fetcher: fetcher)
        if let initialData {
            entry.state = Snapshot(data: Box(value: initialData), dataUpdatedAt: clock.now)
            entry.freshGeneration = entry.generation
        }
        entries[key] = entry
        return entry
    }

    private func isStale(_ entry: Entry, staleTime: TimeInterval) -> Bool {
        guard entry.state.data != nil, entry.freshGeneration == entry.generation,
            let updated = entry.state.dataUpdatedAt
        else { return true }
        return clock.now.timeIntervalSince(updated) >= staleTime
    }

    private func broadcast(_ entry: Entry) {
        for observer in entry.observers.values { observer.send(entry.state) }
    }

    private func release<Key: QueryKey>(_ key: Key, entryID: ObjectIdentifier, observer: UUID) {
        guard let entry = entries[key], ObjectIdentifier(entry) == entryID,
            entry.observers.removeValue(forKey: observer) != nil
        else { return }
        updatePolling(entry)
        if entry.observers.isEmpty { scheduleGC(entry) }
    }

    private func discard(_ entry: Entry) {
        entry.isDiscarded = true
        entry.gc?.cancel()
        entry.gc = nil
        entry.poll?.task.cancel()
        entry.poll = nil
        if let inFlight = entry.inFlight {
            entry.inFlight = nil
            inFlight.task.cancel()
            for waiter in inFlight.waiters.values { waiter.resume(throwing: CancellationError()) }
        }
        let observers = entry.observers.values
        entry.observers = [:]
        for observer in observers { observer.finish() }
    }

    private func scheduleGC(_ entry: Entry) {
        entry.gc?.cancel()
        let cacheTime = entry.cacheTime
        entry.gc = Task {
            do { try await self.clock.sleep(for: cacheTime) } catch { return }
            // Cancelled while waking: an observer came and went, and a later collection is scheduled
            guard !Task.isCancelled, entry.observers.isEmpty, !entry.isDiscarded,
                self.entries[entry.key] === entry
            else { return }
            // A fetch still running keeps the entry; it's collected after that fetch lands
            if entry.inFlight != nil { return }
            self.entries[entry.key] = nil
            entry.isDiscarded = true
        }
    }

    // MARK: Fetching

    /// Starts a fetch, unless one is already running.
    private func start(_ entry: Entry, retry: RetryPolicy) {
        guard entry.inFlight == nil, !entry.isDiscarded else { return }
        let id = UUID()
        let task = Task { await self.run(entry, fetchID: id, retry: retry) }
        entry.inFlight = InFlight(id: id, generation: entry.generation, task: task)
        entry.state.isFetching = true
        broadcast(entry)
    }

    private func run(_ entry: Entry, fetchID: UUID, retry: RetryPolicy) async {
        var failureCount = 0
        var result: Result<any Sendable, any Error>
        while true {
            do {
                result = .success(try await entry.fetcher())
                break
            } catch {
                result = .failure(error)
                if Task.isCancelled || entry.isDiscarded || !retry.shouldRetry(failureCount, error) { break }
                let delay = RetryPolicy.delay(failureCount: failureCount)
                failureCount += 1
                do { try await clock.sleep(for: delay) } catch { break }
            }
        }
        complete(entry, fetchID: fetchID, result: result)
    }

    private func complete(_ entry: Entry, fetchID: UUID, result: Result<any Sendable, any Error>) {
        // A discarded entry already released its waiters
        guard let inFlight = entry.inFlight, inFlight.id == fetchID else { return }
        entry.inFlight = nil
        switch result {
        case .success(let value):
            entry.freshGeneration = inFlight.generation
            entry.state = Snapshot(data: value, dataUpdatedAt: clock.now)
            for waiter in inFlight.waiters.values { waiter.resume(returning: value) }
        case .failure(let error):
            // Errors are shown alongside cached data, never instead of it
            entry.state.error = error
            entry.state.isFetching = false
            for waiter in inFlight.waiters.values { waiter.resume(throwing: error) }
            onError?(entry.name, error)
        }
        broadcast(entry)
        if entry.observers.isEmpty {
            scheduleGC(entry)
        } else if inFlight.generation != entry.generation {
            // Invalidated while this fetch ran: its answer may predate the change, so observers get one more
            start(entry, retry: entry.options.retry)
        }
    }

    private func wait(for entry: Entry) async throws -> any Sendable {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled || entry.isDiscarded {
                    continuation.resume(throwing: CancellationError())
                } else if entry.inFlight != nil {
                    entry.inFlight?.waiters[id] = continuation
                } else if entry.state.error == nil, let data = entry.state.data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: entry.state.error ?? CancellationError())
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: UUID) {
        for entry in entries.values {
            if let waiter = entry.inFlight?.waiters.removeValue(forKey: id) {
                waiter.resume(throwing: CancellationError())
                return
            }
        }
    }

    // MARK: Polling

    /// One poller per entry, at the shortest interval its observers asked for.
    private func updatePolling(_ entry: Entry) {
        let pollers = entry.observers.values.filter { $0.options.refetchInterval != nil }
        guard let fastest = pollers.min(by: { $0.options.refetchInterval! < $1.options.refetchInterval! }),
            let interval = fastest.options.refetchInterval
        else {
            entry.poll?.task.cancel()
            entry.poll = nil
            return
        }
        if entry.poll?.interval == interval { return }
        entry.poll?.task.cancel()
        let retry = fastest.options.retry
        entry.poll = (interval, Task { await self.poll(entry, every: interval, retry: retry) })
    }

    // Polls `interval` after the last refresh or attempt, so a refetch someone else triggered pushes the next poll back
    private func poll(_ entry: Entry, every interval: TimeInterval, retry: RetryPolicy) async {
        var lastAttempt = clock.now
        while !Task.isCancelled {
            let since = max(lastAttempt, entry.state.dataUpdatedAt ?? lastAttempt)
            let wait = interval - clock.now.timeIntervalSince(since)
            if wait > 0 {
                do { try await clock.sleep(for: wait) } catch { return }
                continue
            }
            lastAttempt = clock.now
            // RN skips an interval's refetch while the app isn't active
            guard isActive else { continue }
            start(entry, retry: retry)
            await entry.inFlight?.task.value
        }
    }
}
