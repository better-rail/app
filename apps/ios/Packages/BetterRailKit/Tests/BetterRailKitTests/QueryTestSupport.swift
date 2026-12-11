import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// A manual clock: sleepers wake only when a test advances time past their deadline.
final class QueryTestClock: QueryClock {
    private struct Sleeper {
        let deadline: Date
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now: Date
        var sleepers: [UUID: Sleeper] = [:]
    }

    private let state: Mutex<State>

    init(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        state = Mutex(State(now: now))
    }

    var now: Date { state.withLock { $0.now } }
    /// When each sleeper wakes, soonest first
    var deadlines: [Date] { state.withLock { $0.sleepers.values.map(\.deadline).sorted() } }

    func sleep(for duration: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                state.withLock {
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        $0.sleepers[id] = Sleeper(
                            deadline: $0.now.addingTimeInterval(duration), continuation: continuation)
                    }
                }
            }
        } onCancel: {
            state.withLock { $0.sleepers.removeValue(forKey: id) }?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves time forward and wakes every sleeper whose deadline has passed.
    func advance(by interval: TimeInterval) {
        let due = state.withLock { state in
            state.now = state.now.addingTimeInterval(interval)
            let due = state.sleepers.filter { $0.value.deadline <= state.now }
            for id in due.keys { state.sleepers[id] = nil }
            return due.values
        }
        for sleeper in due { sleeper.continuation.resume() }
    }
}

/// Holds fetches until the test releases them.
final class QueryGate<Value: Sendable>: Sendable {
    private let waiting = Mutex<[CheckedContinuation<Value, any Error>]>([])

    var count: Int { waiting.withLock { $0.count } }

    func wait() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in waiting.withLock { $0.append(continuation) } }
    }

    func open(_ result: Result<Value, any Error>) {
        let first = waiting.withLock { $0.isEmpty ? nil : $0.removeFirst() }
        first?.resume(with: result)
    }
}

final class Counter: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }

    @discardableResult
    func increment() -> Int {
        count.withLock {
            $0 += 1
            return $0
        }
    }
}

/// Collects an observation's states in the background until cancelled.
final class Recorder<Value: Sendable>: Sendable {
    private final class Storage: Sendable {
        let states = Mutex<(all: [QueryState<Value>], isFinished: Bool)>(([], false))
    }

    private let storage = Storage()
    private let task: Task<Void, Never>

    init(_ stream: AsyncStream<QueryState<Value>>) {
        task = Task { [storage] in
            for await state in stream { storage.states.withLock { $0.all.append(state) } }
            storage.states.withLock { $0.isFinished = true }
        }
    }

    var all: [QueryState<Value>] { storage.states.withLock { $0.all } }
    var last: QueryState<Value>? { all.last }
    var isFinished: Bool { storage.states.withLock { $0.isFinished } }

    func cancel() { task.cancel() }
}

struct TimedOut: Error {}

/// Waits (in real time) until the condition holds: background tasks settle on their own schedule.
func until(
    _ description: Comment = "condition", timeout: Duration = .seconds(5), _ condition: () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while !(await condition()) {
        guard ContinuousClock.now < deadline else {
            Issue.record("timed out waiting for \(description)")
            throw TimedOut()
        }
        try await Task.sleep(for: .milliseconds(1))
    }
}

/// Lets queued background work run, for checking that something did *not* happen.
func settle() async {
    for _ in 0..<50 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(20))
}
