import Foundation
import Testing

@testable import BetterRailKit

/// Android `QueryClientTest.kt`, with the joins, cancellation and reset races of the actor.
struct QueryClientTests {
    struct Key: QueryKey {
        typealias Value = String
        static let queryName = "test"
        var id = "a"
    }

    struct Down: Error {}

    @Test func concurrentCallersAndObserversShareOneFetch() async throws {
        let client = QueryClient(clock: QueryTestClock())
        let calls = Counter()
        let gate = QueryGate<String>()
        let fetcher: @Sendable () async throws -> String = {
            calls.increment()
            return try await gate.wait()
        }
        let first = Task { try await client.fetch(Key(), fetch: fetcher) }
        let second = Task { try await client.fetch(Key(), fetch: fetcher) }
        try await until { await client.waiterCount(for: Key()) == 2 }
        let observer = Recorder(await client.observe(Key(), options: QueryOptions(), fetch: fetcher))

        gate.open(.success("routes"))

        #expect(try await first.value == "routes")
        #expect(try await second.value == "routes")
        try await until { observer.last?.data == "routes" }
        #expect(calls.value == 1)
        observer.cancel()
    }

    @Test func aCallerOrObserverThatLeavesDoesNotCancelTheSharedFetch() async throws {
        let client = QueryClient(clock: QueryTestClock())
        let gate = QueryGate<String>()
        let fetcher: @Sendable () async throws -> String = { try await gate.wait() }
        let leaving = Task { try await client.fetch(Key(), fetch: fetcher) }
        let staying = Task { try await client.fetch(Key(), fetch: fetcher) }
        let observer = Recorder(await client.observe(Key(), options: QueryOptions(), fetch: fetcher))
        try await until { await client.waiterCount(for: Key()) == 2 }

        leaving.cancel()
        observer.cancel()
        // The cancelled caller returns at once, while the request is still out
        await #expect(throws: CancellationError.self) { try await leaving.value }
        try await until { observer.isFinished }
        gate.open(.success("routes"))

        #expect(try await staying.value == "routes")
        #expect(await client.data(for: Key()) == "routes")
    }

    @Test func anAnswerThatPredatesAnInvalidationDoesNotCountAsFresh() async throws {
        let client = QueryClient(clock: QueryTestClock())
        let gate = QueryGate<String>()
        let calls = Counter()
        let fetcher: @Sendable () async throws -> String = {
            calls.increment()
            return try await gate.wait()
        }
        let observer = Recorder(await client.observe(Key(), options: QueryOptions(), fetch: fetcher))
        try await until { gate.count == 1 }

        await client.invalidate(Key.self) { _ in true }
        gate.open(.success("old"))
        // Observers get the old answer and one more fetch
        try await until { gate.count == 1 }
        #expect(observer.last?.data == "old")
        #expect(observer.last?.isFetching == true)
        gate.open(.success("new"))
        try await until { observer.last?.data == "new" && observer.last?.isFetching == false }
        #expect(calls.value == 2)
        observer.cancel()

        // Unobserved: the old answer is kept, but even a caller that accepts any age fetches again
        let pending = Task { try await client.fetch(Key(id: "b"), fetch: fetcher) }
        try await until { gate.count == 1 }
        await client.invalidate(Key.self) { $0.id == "b" }
        gate.open(.success("old"))
        #expect(try await pending.value == "old")
        let refetch = Task {
            try await client.fetch(Key(id: "b"), options: QueryOptions(staleTime: .infinity), fetch: fetcher)
        }
        try await until { gate.count == 1 }
        gate.open(.success("new"))
        #expect(try await refetch.value == "new")
    }

    @Test func aResetDuringAFetchKeepsNothingThatLandsLater() async throws {
        let client = QueryClient(clock: QueryTestClock())
        let gate = QueryGate<String>()
        let fetcher: @Sendable () async throws -> String = { try await gate.wait() }
        let caller = Task { try await client.fetch(Key(), fetch: fetcher) }
        let observer = Recorder(await client.observe(Key(), options: QueryOptions(), fetch: fetcher))
        try await until { await client.waiterCount(for: Key()) == 1 }
        let epoch = await client.epoch

        await client.clear()

        await #expect(throws: CancellationError.self) { try await caller.value }
        try await until { observer.isFinished }
        gate.open(.success("before reset"))
        await settle()
        #expect(await client.data(for: Key()) == nil)

        // Work that started before the reset can't patch what's cached after it
        #expect(try await client.fetch(Key()) { "after reset" } == "after reset")
        await client.updateData(Key.self, epoch: epoch) { _ in
            true
        } transform: { _ in
            "patched"
        }
        #expect(await client.data(for: Key()) == "after reset")
        await client.updateData(Key.self, epoch: await client.epoch) { _ in
            true
        } transform: { _ in
            "patched"
        }
        #expect(await client.data(for: Key()) == "patched")
    }

    @Test func staleDataStaysVisibleWhileARefreshFails() async throws {
        let client = QueryClient(clock: QueryTestClock())
        _ = try await client.fetch(Key()) { "cached" }
        let gate = QueryGate<String>()
        let observer = Recorder(
            await client.observe(Key(), options: QueryOptions(retry: .never)) { try await gate.wait() }
        )
        try await until { gate.count == 1 && observer.last != nil }
        // Served at once while the refetch runs
        #expect(observer.last?.data == "cached")
        #expect(observer.last?.isFetching == true)

        gate.open(.failure(Down()))
        try await until { observer.last?.isFetching == false }
        #expect(observer.last?.data == "cached")
        #expect(observer.last?.error is Down)

        _ = try await client.fetch(Key()) { "fresh" }
        try await until { observer.last?.data == "fresh" }
        #expect(observer.last?.error == nil)
        observer.cancel()
    }

    @Test func entriesAreDroppedTheLongestCacheTimeAfterTheLastObserverLeaves() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let observer = Recorder(await client.observe(Key(), options: QueryOptions(cacheTime: 120)) { "routes" })
        try await until { observer.last?.data == "routes" }
        let start = clock.now
        observer.cancel()
        try await until { clock.deadlines == [start.addingTimeInterval(120)] }

        clock.advance(by: 119)
        await settle()
        #expect(await client.data(for: Key()) == "routes")
        clock.advance(by: 1)
        try await until { await client.data(for: Key()) == nil }

        // A longer cacheTime asked for earlier outlasts a shorter one
        let long = Recorder(await client.observe(Key(id: "b"), options: QueryOptions(cacheTime: 7200)) { "routes" })
        try await until { long.last?.data == "routes" }
        let short = Recorder(await client.observe(Key(id: "b"), options: QueryOptions(cacheTime: 300)) { "routes" })
        try await until { short.last?.isFetching == false }
        let left = clock.now
        long.cancel()
        short.cancel()
        try await until { clock.deadlines == [left.addingTimeInterval(7200)] }
        clock.advance(by: 301)
        await settle()
        #expect(await client.data(for: Key(id: "b")) == "routes")
    }

    @Test func anEntryWithAFetchInFlightOutlivesItsCacheTime() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let gate = QueryGate<String>()
        let calls = Counter()
        let caller = Task {
            try await client.fetch(Key(), options: QueryOptions(cacheTime: 1)) { try await gate.wait() }
        }
        try await until { gate.count == 1 }
        caller.cancel()
        _ = await caller.result
        clock.advance(by: 10)

        // Joins the running request instead of starting a duplicate on a fresh entry
        let joined = Task {
            try await client.fetch(Key(), options: QueryOptions(cacheTime: 1)) {
                calls.increment()
                return "duplicate"
            }
        }
        try await until { await client.waiterCount(for: Key()) == 1 }
        gate.open(.success("slow"))
        #expect(try await joined.value == "slow")
        #expect(calls.value == 0)
    }

    @Test func pollsEveryIntervalOnlyWhileObserved() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let options = QueryOptions(refetchInterval: 60)
        let observer = Recorder(await client.observe(Key(), options: options) { "v\(calls.increment())" })
        try await until { calls.value == 1 && clock.deadlines == [clock.now.addingTimeInterval(60)] }

        clock.advance(by: 60)
        try await until { calls.value == 2 && clock.deadlines == [clock.now.addingTimeInterval(60)] }
        clock.advance(by: 60)
        try await until { observer.last?.data == "v3" && clock.deadlines == [clock.now.addingTimeInterval(60)] }

        observer.cancel()
        // Only the collection is left
        try await until { clock.deadlines == [clock.now.addingTimeInterval(5 * 60)] }
        clock.advance(by: 60)
        await settle()
        #expect(calls.value == 3)
    }

    @Test func observersShareOnePollerTimedFromTheLastRefresh() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let options = QueryOptions(refetchInterval: 60)
        let fetcher: @Sendable () async throws -> String = { "v\(calls.increment())" }
        let start = clock.now
        let first = Recorder(await client.observe(Key(), options: options, fetch: fetcher))
        try await until { calls.value == 1 && clock.deadlines == [start.addingTimeInterval(60)] }

        clock.advance(by: 30)
        // Its data is stale for the second observer, and that refresh pushes the poll back
        let second = Recorder(await client.observe(Key(), options: options, fetch: fetcher))
        try await until { second.last?.data == "v2" }
        clock.advance(by: 30)
        try await until { clock.deadlines == [start.addingTimeInterval(90)] }
        #expect(calls.value == 2)
        clock.advance(by: 30)
        try await until { calls.value == 3 && clock.deadlines == [start.addingTimeInterval(150)] }

        first.cancel()
        // Still polling for the remaining observer
        try await until { await client.data(for: Key()) == "v3" && second.last?.data == "v3" }
        clock.advance(by: 60)
        try await until { calls.value == 4 }
        second.cancel()
    }

    @Test func aReturningObserverPollsOnTheDatasSchedule() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let options = QueryOptions(staleTime: 60, refetchInterval: 60)
        let first = Recorder(await client.observe(Key(), options: options) { "v\(calls.increment())" })
        try await until { calls.value == 1 && first.last?.data == "v1" }
        first.cancel()

        clock.advance(by: 59)
        // Still fresh, so no fetch; the poll is due a second later, not a minute later
        let second = Recorder(await client.observe(Key(), options: options) { "v\(calls.increment())" })
        try await until { clock.deadlines.contains(clock.now.addingTimeInterval(1)) }
        #expect(calls.value == 1)
        clock.advance(by: 1)
        try await until { second.last?.data == "v2" }
        second.cancel()
    }

    @Test func pollsPauseWhileInactiveAndStaleDataRefetchesOnActive() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let freshCalls = Counter()
        let polled = Recorder(
            await client.observe(Key(), options: QueryOptions(refetchInterval: 60)) { "v\(calls.increment())" })
        let fresh = Recorder(
            await client.observe(Key(id: "b"), options: QueryOptions(staleTime: .infinity)) {
                "v\(freshCalls.increment())"
            }
        )
        try await until { calls.value == 1 && freshCalls.value == 1 && clock.deadlines.count == 1 }

        await client.appDidResignActive()
        clock.advance(by: 60)
        // The poll is skipped and the next one is a full interval away
        try await until { clock.deadlines == [clock.now.addingTimeInterval(60)] }
        #expect(calls.value == 1)

        await client.appDidBecomeActive()
        try await until { calls.value == 2 }
        await settle()
        #expect(freshCalls.value == 1)
        polled.cancel()
        fresh.cancel()
    }

    @Test func retriesOnceAfterASecondWhenNoResponseCameBack() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let options = QueryOptions(retry: .onceOnNetworkError)
        let dropped = APIError.transport(URLError(.networkConnectionLost))

        let calls = Counter()
        let recovering = Task {
            try await client.fetch(Key(), options: options) {
                if calls.increment() == 1 { throw dropped }
                return "routes"
            }
        }
        try await until { calls.value == 1 && clock.deadlines == [clock.now.addingTimeInterval(1)] }
        clock.advance(by: 1)
        #expect(try await recovering.value == "routes")
        #expect(calls.value == 2)

        // A second drop fails, and so does a timeout, which already waited
        let drops = Counter()
        let failing = Task {
            try await client.fetch(Key(id: "b"), options: options) {
                drops.increment()
                throw dropped
            }
        }
        try await until { drops.value == 1 && clock.deadlines.contains(clock.now.addingTimeInterval(1)) }
        clock.advance(by: 1)
        await #expect(throws: APIError.self) { try await failing.value }
        #expect(drops.value == 2)

        let timeouts = Counter()
        await #expect(throws: APIError.self) {
            try await client.fetch(Key(id: "c"), options: options) {
                timeouts.increment()
                throw APIError.transport(URLError(.timedOut))
            }
        }
        #expect(timeouts.value == 1)
    }

    @Test func retriesWaitForTheAppAndStopWhenNoOneIsLeft() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let start = clock.now
        let observer = Recorder(
            await client.observe(Key(), options: QueryOptions()) {
                calls.increment()
                throw Down()
            }
        )
        try await until { calls.value == 1 && clock.deadlines == [start.addingTimeInterval(1)] }

        await client.appDidResignActive()
        clock.advance(by: 1)
        await settle()
        #expect(calls.value == 1)
        await client.appDidBecomeActive()
        try await until { calls.value == 2 && clock.deadlines == [start.addingTimeInterval(3)] }

        observer.cancel()
        try await until { clock.deadlines.count == 2 }
        clock.advance(by: 2)
        await settle()
        #expect(calls.value == 2)
    }

    @Test func aJoiningCallerDoesNotSwapTheRunningFetch() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let options = QueryOptions(retry: .onceOnNetworkError)
        let attempts = Counter()
        let original = Task {
            try await client.fetch(Key(), options: options) {
                if attempts.increment() == 1 { throw APIError.transport(URLError(.networkConnectionLost)) }
                return "original"
            }
        }
        try await until { attempts.value == 1 && clock.deadlines.count == 1 }
        let joined = Task { try await client.fetch(Key(), options: options) { "joiner" } }
        try await until { await client.waiterCount(for: Key()) == 2 }

        clock.advance(by: 1)
        #expect(try await original.value == "original")
        #expect(try await joined.value == "original")
    }

    @Test func anObservationEndsWhenItsIteratorIsDropped() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let observation = await client.observe(Key(), options: QueryOptions(refetchInterval: 60)) { "routes" }
        for await state in observation where state.data != nil { break }

        // Polling stops and the entry's collection is scheduled, though the observation is still held
        try await until { clock.deadlines == [clock.now.addingTimeInterval(5 * 60)] }
        _ = observation
    }

    @Test func aZeroIntervalDoesNotPoll() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let observer = Recorder(
            await client.observe(Key(), options: QueryOptions(refetchInterval: 0)) { "v\(calls.increment())" }
        )
        try await until { observer.last?.data == "v1" }
        await client.appDidResignActive()
        await settle()
        #expect(calls.value == 1)
        #expect(clock.deadlines.isEmpty)
        await client.clear()
        try await until { observer.isFinished }
    }

    @Test func pollsAreTimedFromTheLastFetchEvenAFailedOne() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let start = clock.now
        let observer = Recorder(
            await client.observe(Key(), options: QueryOptions(refetchInterval: 60, retry: .count(1))) {
                if calls.increment() == 1 { return "routes" }
                throw Down()
            }
        )
        try await until { calls.value == 1 && clock.deadlines == [start.addingTimeInterval(60)] }
        clock.advance(by: 60)
        try await until { calls.value == 2 && clock.deadlines == [start.addingTimeInterval(61)] }

        clock.advance(by: 1)
        // The refresh failed for good at 61 s: the next poll is a full interval after that
        try await until { calls.value == 3 && clock.deadlines == [start.addingTimeInterval(121)] }
        #expect(observer.last?.data == "routes")
        #expect(observer.last?.error is Down)
        observer.cancel()
    }

    @Test func dataDatedBeforeItsFetchIsAsOldAsItSays() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let options = QueryOptions(staleTime: 60, refetchInterval: 60)
        // Built from data fetched 50 s ago
        let fetch: @Sendable (Int) async throws -> Dated<String> = { _ in
            Dated(value: "v\(calls.increment())", updatedAt: clock.now.addingTimeInterval(-50))
        }
        let opened = clock.now
        let observer = Recorder(await client.observe(Key(), options: options, fetchDated: fetch))
        try await until { observer.last?.data == "v1" }
        #expect(observer.last?.dataUpdatedAt == opened.addingTimeInterval(-50))

        // Stale, and polled, a minute after its data's time rather than after its fetch
        try await until { clock.deadlines.contains(opened.addingTimeInterval(10)) }
        clock.advance(by: 9)
        #expect(try await client.fetch(Key(), options: options, fetchDated: fetch) == "v1")
        clock.advance(by: 1)
        try await until { observer.last?.data == "v2" }
        #expect(calls.value == 2)
        observer.cancel()
    }

    @Test func dataOlderThanAPollIsNotPolledRightAfterItLanded() async throws {
        let clock = QueryTestClock()
        let client = QueryClient(clock: clock)
        let calls = Counter()
        let opened = clock.now
        let observer = Recorder(
            await client.observe(Key(), options: QueryOptions(refetchInterval: 60)) { _ in
                Dated(value: "v\(calls.increment())", updatedAt: opened.addingTimeInterval(-500))
            })
        try await until { observer.last?.data == "v1" }
        try await until { clock.deadlines.contains(opened.addingTimeInterval(QueryClient.minRepoll)) }
        await settle()
        #expect(calls.value == 1)
        clock.advance(by: QueryClient.minRepoll)
        try await until { observer.last?.data == "v2" }
        observer.cancel()
    }

    @Test func anAbandonedEntryGoesOnceNoOneNeedsIt() async throws {
        let client = QueryClient(clock: QueryTestClock())
        let options = QueryOptions(cacheTime: 2 * 60 * 60)
        struct Idle: QueryKey {
            typealias Value = String
            static let queryName = "idle"
            var id: String
        }

        _ = try await client.fetch(Idle(id: "idle"), options: options) { "routes" }
        #expect(await client.abandon(Idle(id: "idle")))
        #expect(await client.data(for: Idle(id: "idle")) == nil)

        // An observed entry is left alone
        let observer = Recorder(await client.observe(Idle(id: "shown"), options: options) { "routes" })
        try await until { observer.last?.data == "routes" }
        #expect(await client.abandon(Idle(id: "shown")) == false)
        #expect(await client.data(for: Idle(id: "shown")) == "routes")
        observer.cancel()

        // A fetch still running lands, and its entry goes with it
        let gate = QueryGate<String>()
        let leaving = Task { try await client.fetch(Idle(id: "slow"), options: options) { try await gate.wait() } }
        try await until { gate.count == 1 }
        #expect(await client.abandon(Idle(id: "slow")) == false)
        gate.open(.success("late"))
        #expect(try await leaving.value == "late")
        #expect(await client.data(for: Idle(id: "slow")) == nil)

        // As does one that fails
        let failing = QueryGate<String>()
        let failed = Task { try await client.fetch(Idle(id: "failing"), options: options) { try await failing.wait() } }
        try await until { failing.count == 1 }
        #expect(await client.abandon(Idle(id: "failing")) == false)
        failing.open(.failure(URLError(.timedOut)))
        await #expect(throws: URLError.self) { try await failed.value }
        #expect(await client.hasEntry(for: Idle(id: "failing")) == false)
    }
}
