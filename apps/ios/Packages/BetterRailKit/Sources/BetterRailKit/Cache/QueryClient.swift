import Foundation

/// The app's in-memory query cache, in the spirit of react-query v3 as the RN app uses it (`_layout.tsx`), modeled on
/// Android's `QueryClient.kt`. Observers get the cached data at once and a refetch when it's stale; fetches of a key are
/// shared and owned by the client, so an observer or caller that leaves doesn't cancel a fetch others wait on; one
/// poller per key runs while an observer asked for one and the app is active; an entry is dropped `cacheTime` after its
/// last observer leaves. Nothing is written to disk.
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

    /// What a fetch brought: the boxed value, and when its data is from if that is before the fetch ended (`Dated`)
    struct Fetched: Sendable {
        let value: any Sendable
        var updatedAt: Date?
    }

    /// Gets the cache's `epoch` when the fetch started
    typealias Fetcher = @Sendable (_ epoch: Int) async throws -> Fetched
    /// Whether a fetched value is kept; one that isn't still reaches the callers waiting for it
    typealias Keep = @Sendable (any Sendable) -> Bool

    private struct Observer {
        let options: QueryOptions
        let send: @Sendable (Snapshot) -> Void
        let finish: @Sendable () -> Void
    }

    /// What a fetch runs, fixed when it starts so a caller joining later can't swap it
    private struct Operation {
        let fetcher: Fetcher
        let keep: Keep?
        let retry: RetryPolicy
        let epoch: Int
    }

    private struct InFlight {
        let id: UUID
        /// The entry's generation when the fetch started
        let generation: Int
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<any Sendable, any Error>] = [:]
    }

    /// A poll is never sooner than this after data landed, however old the data says it is
    static let minRepoll: TimeInterval = 1

    private final class Entry {
        let key: AnyHashable
        let name: String
        var cacheTime: TimeInterval
        var fetcher: Fetcher
        var keep: Keep?
        var state = Snapshot()
        /// The last fetch's end, failed or not: polls are timed from it
        var lastFetchedAt: Date?
        /// When the data last landed; the data itself can be older (`Dated`)
        var landedAt: Date?
        /// Nothing will ask for it again: it goes when its fetch lands, unless someone has asked by then (`abandon`)
        var isAbandoned = false
        var inFlight: InFlight?
        var observers: [UUID: Observer] = [:]
        var gc: Task<Void, Never>?
        var poll: (interval: TimeInterval, task: Task<Void, Never>)?
        /// Bumped by invalidation; a fetch that started before the bump doesn't make the data fresh
        var generation = 0
        var freshGeneration = -1
        /// Removed from the cache: nothing that lands later is kept
        var isDiscarded = false

        init(key: AnyHashable, name: String, cacheTime: TimeInterval, fetcher: @escaping Fetcher, keep: Keep?) {
            self.key = key
            self.name = name
            self.cacheTime = cacheTime
            self.fetcher = fetcher
            self.keep = keep
        }

        var hasWaiters: Bool { !(inFlight?.waiters.isEmpty ?? true) }

        /// The retry policy for refetches no caller asked for (polls, focus, invalidation)
        var observerRetry: RetryPolicy { observers.values.first?.options.observerRetry ?? .count(3) }
    }

    let clock: any QueryClock
    private let onError: (@Sendable (_ queryName: String, _ error: any Error) -> Void)?
    private var entries: [AnyHashable: Entry] = [:]
    private var isActive = true
    /// Retries paused until the app is active again
    private var activeWaiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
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

    /// The key's state now and on every change, fetching first when the data is stale (`useQuery`). Observing ends when
    /// the iterating task is cancelled, its iterator is dropped (e.g. `break`), or on `cancel()`; the sequence finishes
    /// when the entry is removed (`clear()`).
    /// - Parameter initialData: seeds a new entry, as fetched now (react-query `initialData`)
    public func observe<Key: QueryKey>(
        _ key: Key, options: QueryOptions, initialData: Key.Value? = nil,
        fetch: @escaping @Sendable () async throws -> Key.Value
    ) -> QueryObservation<Key.Value> {
        observe(key, options: options, initialData: initialData, fetcher: Self.fetcher { _ in try await fetch() })
    }

    /// `observe`, with a fetch that gets the cache's `epoch` when it started, for writes elsewhere in the cache
    /// (`updateData(epoch:)`) that must not land after a reset.
    public func observe<Key: QueryKey>(
        _ key: Key, options: QueryOptions, initialData: Key.Value? = nil,
        fetchInEpoch fetch: @escaping @Sendable (_ epoch: Int) async throws -> Key.Value
    ) -> QueryObservation<Key.Value> {
        observe(key, options: options, initialData: initialData, fetcher: Self.fetcher(fetch))
    }

    /// `observe`, with a fetch that says how old the data it returns is (`Dated`). It gets the cache's `epoch` too.
    public func observe<Key: QueryKey>(
        _ key: Key, options: QueryOptions, initialData: Key.Value? = nil,
        fetchDated fetch: @escaping @Sendable (_ epoch: Int) async throws -> Dated<Key.Value>
    ) -> QueryObservation<Key.Value> {
        observe(key, options: options, initialData: initialData, fetcher: Self.fetcher(dated: fetch))
    }

    private func observe<Key: QueryKey>(
        _ key: Key, options: QueryOptions, initialData: Key.Value?, fetcher: @escaping Fetcher
    ) -> QueryObservation<Key.Value> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: QueryState<Key.Value>.self, bufferingPolicy: .bufferingNewest(1)
        )
        let entry = entry(for: key, options: options, initialData: initialData, keep: nil, fetcher: fetcher)
        let id = UUID()
        entry.observers[id] = Observer(
            options: options, send: { continuation.yield($0.typed(Key.Value.self)) }, finish: { continuation.finish() }
        )
        entry.gc?.cancel()
        entry.gc = nil
        updatePolling(entry)
        // Started before the first emission, so a cold key reads as loading rather than empty
        if isStale(entry, staleTime: options.staleTime) { start(entry, retry: options.observerRetry) }
        continuation.yield(entry.state.typed(Key.Value.self))
        let entryID = ObjectIdentifier(entry)
        continuation.onTermination = { _ in
            Task { await self.release(key, entryID: entryID, observer: id) }
        }
        return QueryObservation(stream: stream) { continuation.finish() }
    }

    /// The data, fetching (or joining the fetch in flight) unless it's fresher than `staleTime` (`fetchQuery`). A
    /// cancelled caller stops waiting at once; the fetch carries on for anyone else.
    /// - Parameter cacheIf: false leaves a fetched value out of the cache (and drops the entry)
    public func fetch<Key: QueryKey>(
        _ key: Key, options: QueryOptions = QueryOptions(), cacheIf: (@Sendable (Key.Value) -> Bool)? = nil,
        fetch: @escaping @Sendable () async throws -> Key.Value
    ) async throws -> Key.Value {
        try await self.fetch(key, options: options, cacheIf: cacheIf, fetcher: Self.fetcher { _ in try await fetch() })
    }

    /// `fetch`, with a fetch that says how old the data it returns is (`Dated`). It gets the cache's `epoch` too.
    public func fetch<Key: QueryKey>(
        _ key: Key, options: QueryOptions = QueryOptions(), cacheIf: (@Sendable (Key.Value) -> Bool)? = nil,
        fetchDated fetch: @escaping @Sendable (_ epoch: Int) async throws -> Dated<Key.Value>
    ) async throws -> Key.Value {
        try await self.fetch(key, options: options, cacheIf: cacheIf, fetcher: Self.fetcher(dated: fetch))
    }

    private func fetch<Key: QueryKey>(
        _ key: Key, options: QueryOptions, cacheIf: (@Sendable (Key.Value) -> Bool)?, fetcher: @escaping Fetcher
    ) async throws -> Key.Value {
        let entry = entry(for: key, options: options, initialData: nil, keep: keep(cacheIf), fetcher: fetcher)
        if !isStale(entry, staleTime: options.staleTime), let data = entry.state.data as? Box<Key.Value> {
            return data.value
        }
        start(entry, retry: options.fetchRetry)
        guard let data = try await wait(for: entry) as? Box<Key.Value> else { throw CancellationError() }
        return data.value
    }

    /// Starts the fetches of the stale keys without waiting for them (`prefetchQuery`); failures are silent. Every
    /// fetch is registered when this returns, so a reset after it drops them all.
    public func prefetch<Key: QueryKey>(
        _ requests: [(key: Key, fetch: @Sendable () async throws -> Key.Value)], options: QueryOptions = QueryOptions(),
        cacheIf: (@Sendable (Key.Value) -> Bool)? = nil
    ) {
        prefetch(
            requests.map { request in (request.key, Self.fetcher { _ in try await request.fetch() }) }, options: options,
            cacheIf: cacheIf)
    }

    /// `prefetch`, with fetches that say how old the data they return is (`Dated`). They get the cache's `epoch` too.
    public func prefetch<Key: QueryKey>(
        dated requests: [(key: Key, fetch: @Sendable (_ epoch: Int) async throws -> Dated<Key.Value>)],
        options: QueryOptions = QueryOptions(), cacheIf: (@Sendable (Key.Value) -> Bool)? = nil
    ) {
        prefetch(requests.map { ($0.key, Self.fetcher(dated: $0.fetch)) }, options: options, cacheIf: cacheIf)
    }

    private func prefetch<Key: QueryKey>(
        _ requests: [(key: Key, fetcher: Fetcher)], options: QueryOptions, cacheIf: (@Sendable (Key.Value) -> Bool)?
    ) {
        for request in requests {
            let entry = entry(
                for: request.key, options: options, initialData: nil, keep: keep(cacheIf), fetcher: request.fetcher)
            if isStale(entry, staleTime: options.staleTime) { start(entry, retry: options.fetchRetry) }
            if entry.observers.isEmpty, entry.inFlight == nil, entry.gc == nil { scheduleGC(entry) }
        }
    }

    public func data<Key: QueryKey>(for key: Key) -> Key.Value? {
        (entries[key]?.state.data as? Box<Key.Value>)?.value
    }

    /// Whether the key has an entry, with or without data (tests)
    func hasEntry<Key: QueryKey>(for key: Key) -> Bool { entries[key] != nil }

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
            if !entry.observers.isEmpty { start(entry, retry: entry.observerRetry) }
        }
    }

    /// Drops an entry nothing will ask for again, whatever its `cacheTime`: at once when no one observes it, or when the
    /// fetch running for it lands. An observed entry is left as it is.
    /// - Returns: true when the entry is gone
    @discardableResult
    public func abandon<Key: QueryKey>(_ key: Key) -> Bool {
        guard let entry = entries[key] else { return true }
        guard entry.observers.isEmpty else { return false }
        if entry.inFlight != nil {
            entry.isAbandoned = true
            return false
        }
        entries[key] = nil
        discard(entry)
        return true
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

    /// The app came to the foreground (RN `focusManager` on `AppState` "active"): paused retries resume, and observed
    /// data that is stale refetches.
    public func appDidBecomeActive() {
        isActive = true
        let paused = activeWaiters.values
        activeWaiters = [:]
        for waiter in paused { waiter.resume() }
        for entry in entries.values {
            let observer = entry.observers.values.first {
                $0.options.refetchOnFocus && isStale(entry, staleTime: $0.options.staleTime)
            }
            if let observer { start(entry, retry: observer.options.observerRetry) }
        }
    }

    /// The app left the foreground: polls are skipped and retries wait until it's active again.
    public func appDidResignActive() {
        isActive = false
    }

    // MARK: Entries

    private func keep<Value: Sendable>(_ cacheIf: (@Sendable (Value) -> Bool)?) -> Keep? {
        guard let cacheIf else { return nil }
        return { ($0 as? Box<Value>).map { cacheIf($0.value) } ?? true }
    }

    private static func fetcher<Value: Sendable>(
        _ fetch: @escaping @Sendable (_ epoch: Int) async throws -> Value
    ) -> Fetcher {
        { Fetched(value: Box(value: try await fetch($0))) }
    }

    private static func fetcher<Value: Sendable>(
        dated fetch: @escaping @Sendable (_ epoch: Int) async throws -> Dated<Value>
    ) -> Fetcher {
        {
            let dated = try await fetch($0)
            return Fetched(value: Box(value: dated.value), updatedAt: dated.updatedAt)
        }
    }

    private func entry<Key: QueryKey>(
        for key: Key, options: QueryOptions, initialData: Key.Value?, keep: Keep?, fetcher: @escaping Fetcher
    ) -> Entry {
        if let entry = entries[key] {
            entry.fetcher = fetcher
            entry.keep = keep
            // Asked for after all
            entry.isAbandoned = false
            // The longest cacheTime asked for wins, as in react-query
            entry.cacheTime = max(entry.cacheTime, options.cacheTime)
            return entry
        }
        let entry = Entry(key: key, name: Key.queryName, cacheTime: options.cacheTime, fetcher: fetcher, keep: keep)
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
        entry.gc = nil
        let cacheTime = entry.cacheTime
        // Kept for good
        guard cacheTime.isFinite else { return }
        entry.gc = Task {
            do { try await self.clock.sleep(for: cacheTime) } catch { return }
            // Cancelled while waking: an observer came and went, and a later collection is scheduled
            guard !Task.isCancelled, entry.observers.isEmpty, !entry.isDiscarded,
                self.entries[entry.key] === entry
            else { return }
            entry.gc = nil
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
        let operation = Operation(fetcher: entry.fetcher, keep: entry.keep, retry: retry, epoch: epoch)
        let task = Task { await self.run(entry, fetchID: id, operation: operation) }
        entry.inFlight = InFlight(id: id, generation: entry.generation, task: task)
        entry.state.isFetching = true
        // A cold key shows loading, not the last attempt's error
        if entry.state.data == nil { entry.state.error = nil }
        broadcast(entry)
    }

    private func run(_ entry: Entry, fetchID: UUID, operation: Operation) async {
        var failureCount = 0
        var result: Result<Fetched, any Error>
        while true {
            do {
                result = .success(try await operation.fetcher(operation.epoch))
                break
            } catch {
                result = .failure(error)
                if Task.isCancelled || entry.isDiscarded || !operation.retry.shouldRetry(failureCount, error) { break }
                let delay = RetryPolicy.delay(failureCount: failureCount)
                failureCount += 1
                do {
                    try await clock.sleep(for: delay)
                    try await untilActive()
                } catch { break }
                // No one is left to retry for
                if entry.observers.isEmpty && !entry.hasWaiters { break }
            }
        }
        complete(entry, fetchID: fetchID, result: result, keep: operation.keep)
    }

    private func complete(_ entry: Entry, fetchID: UUID, result: Result<Fetched, any Error>, keep: Keep?) {
        // A discarded entry already released its waiters
        guard let inFlight = entry.inFlight, inFlight.id == fetchID else { return }
        entry.inFlight = nil
        let now = clock.now
        entry.lastFetchedAt = now
        switch result {
        case .success(let fetched):
            let value = fetched.value
            for waiter in inFlight.waiters.values { waiter.resume(returning: value) }
            let unwanted = entry.isAbandoned && entry.observers.isEmpty
            if unwanted || !(keep?(value) ?? true) {
                if entries[entry.key] === entry { entries[entry.key] = nil }
                discard(entry)
                return
            }
            entry.freshGeneration = inFlight.generation
            entry.landedAt = now
            let updatedAt = min(fetched.updatedAt ?? now, now)
            entry.state = Snapshot(data: value, dataUpdatedAt: updatedAt)
            // Data older than its landing is due a poll sooner than a poller asleep since before it counts on
            if now.timeIntervalSince(updatedAt) >= Self.minRepoll, let poll = entry.poll {
                poll.task.cancel()
                entry.poll = nil
                updatePolling(entry)
            }
        case .failure(let error):
            // Errors are shown alongside cached data, never instead of it
            entry.state.error = error
            entry.state.isFetching = false
            for waiter in inFlight.waiters.values { waiter.resume(throwing: error) }
            onError?(entry.name, error)
            if entry.isAbandoned, entry.observers.isEmpty {
                if entries[entry.key] === entry { entries[entry.key] = nil }
                discard(entry)
                return
            }
        }
        broadcast(entry)
        if entry.observers.isEmpty {
            // A pending collection keeps its deadline
            if entry.gc == nil { scheduleGC(entry) }
        } else if inFlight.generation != entry.generation {
            // Invalidated while this fetch ran: its answer may predate the change, so observers get one more
            start(entry, retry: entry.observerRetry)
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

    /// Returns once the app is active (react-query pauses retries while unfocused).
    private func untilActive() async throws {
        if isActive { return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if isActive {
                    continuation.resume()
                } else {
                    activeWaiters[id] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancelActiveWaiter(id) }
        }
    }

    private func cancelActiveWaiter(_ id: UUID) {
        activeWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }

    // MARK: Polling

    /// One poller per entry, at the shortest interval its observers asked for. react-query treats 0 as off.
    private func updatePolling(_ entry: Entry) {
        let pollers = entry.observers.values.compactMap { observer -> (TimeInterval, RetryPolicy)? in
            guard let interval = observer.options.refetchInterval, interval > 0, interval.isFinite else { return nil }
            return (interval, observer.options.observerRetry)
        }
        guard let (interval, retry) = pollers.min(by: { $0.0 < $1.0 }) else {
            entry.poll?.task.cancel()
            entry.poll = nil
            return
        }
        if entry.poll?.interval == interval { return }
        entry.poll?.task.cancel()
        entry.poll = (interval, Task { await self.poll(entry, every: interval, retry: retry) })
    }

    // Polls `interval` after the last fetch ended or poll was due, so a refetch someone else triggered (or a failed one)
    // pushes the next poll back. A returning observer keeps the data's schedule rather than waiting a full interval.
    // Data older than its landing (`Dated`) is polled when it is an interval old, but never right after it landed.
    private func poll(_ entry: Entry, every interval: TimeInterval, retry: RetryPolicy) async {
        var lastAttempt = entry.lastFetchedAt ?? clock.now
        while !Task.isCancelled {
            var since = max(lastAttempt, entry.lastFetchedAt ?? lastAttempt)
            if let landed = entry.landedAt, landed >= since, let updated = entry.state.dataUpdatedAt, updated < landed {
                since = max(updated, landed.addingTimeInterval(Self.minRepoll - interval))
            }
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

/// An observation of one query key (`QueryClient.observe`). Observing ends when the iterating task is cancelled, when
/// its iterator is dropped (e.g. `break`), or on `cancel()`.
public struct QueryObservation<Value: Sendable>: AsyncSequence, Sendable {
    public typealias Element = QueryState<Value>
    public typealias Failure = Never

    private let stream: AsyncStream<QueryState<Value>>
    private let end: @Sendable () -> Void

    init(stream: AsyncStream<QueryState<Value>>, end: @escaping @Sendable () -> Void) {
        self.stream = stream
        self.end = end
    }

    public func cancel() { end() }

    public func makeAsyncIterator() -> Iterator {
        Iterator(base: stream.makeAsyncIterator(), token: Token(end: end))
    }

    public struct Iterator: AsyncIteratorProtocol {
        var base: AsyncStream<QueryState<Value>>.Iterator
        let token: Token

        public mutating func next() async -> QueryState<Value>? {
            await base.next()
        }

        public mutating func next(isolation actor: isolated (any Actor)?) async -> QueryState<Value>? {
            await base.next(isolation: actor)
        }
    }

    /// Ends the observation when the last copy of its iterator goes away
    final class Token: Sendable {
        let end: @Sendable () -> Void

        init(end: @escaping @Sendable () -> Void) {
            self.end = end
        }

        deinit { end() }
    }
}
