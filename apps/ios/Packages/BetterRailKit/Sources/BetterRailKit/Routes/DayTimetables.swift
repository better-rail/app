import Foundation
import Synchronization

/// One answer of the timetable API, mapped once for every screen that reads it: the list's search, route details'
/// refresh and the change-station picker each derive their own result from it (Android `DayTimetable`).
public struct DayTimetable: Sendable {
    /// The asked stations' routes, with their duration flags
    public let routes: [RouteItem]
    /// The open stations' trains the server added for the asked stations' empty hours; only the route list shows them
    public let alternative: [RouteItem]
    /// The latest departure among the rail API's own travels in the answer, also those the app doesn't list: what the
    /// server compares an asked time with (apps/api `asksAfterTheLastTrain`). The changes the server adds afterwards are
    /// left out. Nil when a travel's time can't be read, and the answer is then never taken for another time's.
    public let lastDeparture: Date?
    /// The latest of those departures on the asked date itself
    public let lastDepartureOnDay: Date?
    private let merged: [RouteItem]

    public init(routes: [RouteItem], alternative: [RouteItem], lastDeparture: Date?, lastDepartureOnDay: Date?) {
        self.routes = routes
        self.alternative = alternative
        self.lastDeparture = lastDeparture
        self.lastDepartureOnDay = lastDepartureOnDay
        merged = RouteList.mergeAlternative(routes, alternative)
    }

    public func routes(withAlternative: Bool) -> [RouteItem] { withAlternative ? merged : routes }

    /// The answer is the day's own timetable, the same for every hour from 04:00 that has a train after it: it has a
    /// train on the asked date at or after the asked time. The server asks the rail API for every such hour at noon;
    /// asked after the day's last train it asks again at the asked hour, and that answer (with the next day's trains)
    /// is only that hour's.
    public func isTheDaysAnswer(asked: Date) -> Bool { lastDepartureOnDay.map { $0 >= asked } ?? false }

    /// Asked at `time`, the server would send this same answer: it has a train at or after it.
    public func covers(_ time: Date) -> Bool { lastDeparture.map { $0 >= time } ?? false }

    /// An answer without a travel isn't kept: the timetable may have one the next time it is asked (as the server's own
    /// cache)
    public var isEmpty: Bool { routes.isEmpty && alternative.isEmpty && lastDeparture == nil }
}

/// A timetable request as the API takes it: a `yyyy-MM-dd` date and an `HH:mm` hour, optionally through a change
/// station.
public struct DayRequest: Sendable, Hashable {
    public var originId: String
    public var destinationId: String
    public var date: String
    public var hour: String
    public var viaStationId: String?

    public init(originId: String, destinationId: String, date: String, hour: String, viaStationId: String? = nil) {
        self.originId = originId
        self.destinationId = destinationId
        self.date = date
        self.hour = hour
        self.viaStationId = viaStationId.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// apps/api `cacheFriendlyHour`
    static let hourSentAsAskedUntil = 4

    var time: Date? { IsraelTime.date(fromAPI: "\(date)T\(hour)") }

    /// Whether its answer can be another hour's. Before 04:00 the server sends the hour as asked (and the rail API
    /// lists the evening before), and a search through a change station joins two searches the app can't see, from
    /// 18:00 with the next day's too: each of those is only its own request's.
    var sharesTheDay: Bool {
        guard viaStationId == nil, let asked = Int(hour.prefix(2)) else { return false }
        return asked >= Self.hourSentAsAskedUntil
    }
}

/// The timetables fetched in the last minute, under the search results built from them (Android `DayTimetables`). The
/// API answers an ordinary daytime search with the whole day whatever hour is asked, so another time on a day just
/// searched, and each trip opened from its list, reads the day already here instead of downloading it again.
///
/// A fetched day is reused for `freshness` and only where the server would answer the new request with the same
/// timetable (`DayTimetable.isTheDaysAnswer`, `covers`). Every other request (before 04:00, after the day's last
/// train, through a change station) is kept under its own hour and shared only with the same request. Requests in
/// flight are shared the same way. Fetches are the cache's own, so a caller that stops waiting doesn't cancel one that
/// others joined.
public actor DayTimetables {
    public typealias Fetch = @Sendable (DayRequest) async throws -> DayTimetable

    /// How long a fetched timetable stands in for a new download: what the server allows for trains about to leave
    /// (apps/api `SOON_MAX_AGE_MS`)
    public static let freshness: TimeInterval = 60
    /// A list with its later days, a search after midnight's two days, the change-station picker's first stations
    static let capacity = 12

    /// The timetables one search or refresh read. Those it fetched itself count as fetched together, at the first
    /// one's landing, so they also grow old together and the next refresh fetches them all at once.
    public final class Reads: Sendable {
        private let times = Mutex<(landing: Date?, oldest: Date?)>((nil, nil))

        public init() {}

        func landed(_ now: Date) -> Date {
            times.withLock {
                let landing = $0.landing ?? now
                $0.landing = landing
                return landing
            }
        }

        func read(_ fetchedAt: Date) {
            times.withLock { $0.oldest = min($0.oldest ?? fetchedAt, fetchedAt) }
        }

        /// When the oldest timetable read was fetched: how old the result built from them really is. Nil with none
        /// read.
        public var fetchedAt: Date? { times.withLock { $0.oldest } }
    }

    /// `hour` nil: the day's own timetable, shared by every hour it covers
    private struct Slot: Hashable {
        var originId: String
        var destinationId: String
        var date: String
        var viaStationId: String?
        var hour: String?
    }

    private struct Entry: Sendable {
        let day: DayTimetable
        let fetchedAt: Date
        /// The hour it was asked at
        let hour: String
        let isTheDaysAnswer: Bool
    }

    private struct InFlight {
        let id: UUID
        /// The hour it asks for
        let hour: String
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Entry, any Error>] = [:]
    }

    private let clock: any QueryClock
    private let fetch: Fetch
    private var entries: [Slot: Entry] = [:]
    /// The kept slots, least recently stored first
    private var stored: [Slot] = []
    private var inFlight: [Slot: InFlight] = [:]
    /// The query cache's epoch of the newest caller; nothing fetched in an earlier one is kept or handed on
    private var epoch = 0

    public init(clock: any QueryClock = SystemQueryClock(), fetch: @escaping Fetch) {
        self.clock = clock
        self.fetch = fetch
    }

    /// - Parameter epoch: the query cache's `epoch` when the caller's fetch started. A reset ("delete all data") drops
    ///   every timetable here with the queries built from them, and a caller from before it gets nothing.
    public func get(_ request: DayRequest, reads: Reads = Reads(), epoch: Int = 0) async throws -> DayTimetable {
        if epoch > self.epoch { reset(to: epoch) }
        guard epoch == self.epoch else { throw CancellationError() }
        let exact = Slot(
            originId: request.originId, destinationId: request.destinationId, date: request.date,
            viaStationId: request.viaStationId, hour: request.hour)
        var entry: Entry?
        if request.sharesTheDay, let asked = request.time {
            var day = exact
            day.hour = nil
            // This hour's own answer first, here or on its way: one asked after the last train is kept as its hour's
            if let fresh = readable(exact) {
                entry = fresh
            } else if inFlight[exact] != nil {
                entry = try await wait(for: exact)
            }
            // Twice: a fetch joined in flight can turn out to be another hour's own answer, and the day is then asked for
            for _ in 0..<2 where entry == nil { entry = try await theDays(day, request: request, asked: asked, reads: reads) }
        }
        let found: Entry
        if let entry { found = entry } else { found = try await read(exact, request: request, reads: reads) }
        reads.read(found.fetchedAt)
        return found.day
    }

    /// The request's own answer isn't read again: the timetable may answer differently now (an empty change-station
    /// result).
    public func drop(_ request: DayRequest) {
        let slot = Slot(
            originId: request.originId, destinationId: request.destinationId, date: request.date,
            viaStationId: request.viaStationId, hour: request.hour)
        entries[slot] = nil
        stored.removeAll { $0 == slot }
    }

    /// How many timetables are kept (tests)
    var count: Int { entries.count }

    // MARK: Slots

    /// The day's own timetable if it answers `request` too; nil when only the request's own hour can.
    private func theDays(_ slot: Slot, request: DayRequest, asked: Date, reads: Reads) async throws -> Entry? {
        // A fresh day that doesn't reach the asked time: the search is after its last train
        if let fresh = readable(slot) { return fresh.day.covers(asked) ? fresh : nil }
        let joined = inFlight[slot]?.hour
        if joined == nil { start(slot, request: request, reads: reads) }
        let entry: Entry
        do {
            entry = try await wait(for: slot)
        } catch {
            guard let joined, joined != request.hour, !(error is CancellationError) else { throw error }
            // Another hour's download failing says nothing of this one, which then asks for itself
            try Task.checkCancellation()
            return nil
        }
        // The answer to this very request is its answer, whatever it turned out to cover
        if joined == nil || entry.hour == request.hour || (entry.isTheDaysAnswer && entry.day.covers(asked)) {
            return entry
        }
        return nil
    }

    /// The slot's fresh entry, the fetch in flight for it, or a new fetch of `request`.
    private func read(_ slot: Slot, request: DayRequest, reads: Reads) async throws -> Entry {
        if let fresh = readable(slot) { return fresh }
        if inFlight[slot] == nil { start(slot, request: request, reads: reads) }
        return try await wait(for: slot)
    }

    /// The slot's entry while it is fresh and no newer answer holds some of its trains. An hour's own answer (before
    /// 04:00, after the last train) lists trains the day's answer lists too, so with two of them here only the newer
    /// is read: an older one would put back what the newer one changed (a platform, a delay). Two days' own answers
    /// share no train, and a change station's journeys are only its own.
    private func readable(_ slot: Slot) -> Entry? {
        purge()
        guard let entry = entries[slot] else { return nil }
        if slot.viaStationId != nil { return entry }
        let outdated = entries.contains { other, its in
            its.fetchedAt > entry.fetchedAt && other.viaStationId == nil && other.originId == slot.originId
                && other.destinationId == slot.destinationId && (slot.hour != nil || other.hour != nil)
        }
        return outdated ? nil : entry
    }

    private func start(_ slot: Slot, request: DayRequest, reads: Reads) {
        let id = UUID()
        let fetch = fetch
        let task = Task {
            let result: Result<DayTimetable, any Error>
            do { result = .success(try await fetch(request)) } catch { result = .failure(error) }
            self.land(slot, id: id, request: request, result: result, reads: reads)
        }
        inFlight[slot] = InFlight(id: id, hour: request.hour, task: task)
    }

    private func land(_ slot: Slot, id: UUID, request: DayRequest, result: Result<DayTimetable, any Error>, reads: Reads) {
        // A reset already released its waiters
        guard let flight = inFlight[slot], flight.id == id else { return }
        inFlight[slot] = nil
        switch result {
        case .success(let day):
            let entry = Entry(
                day: day, fetchedAt: reads.landed(clock.now), hour: request.hour,
                isTheDaysAnswer: request.time.map { day.isTheDaysAnswer(asked: $0) } ?? false)
            var kept = slot
            // An answer that isn't the day's own (asked after the last train) is only its hour's
            if kept.hour == nil, !entry.isTheDaysAnswer { kept.hour = request.hour }
            if !day.isEmpty { store(entry, in: kept) }
            for waiter in flight.waiters.values { waiter.resume(returning: entry) }
        case .failure(let error):
            for waiter in flight.waiters.values { waiter.resume(throwing: error) }
        }
    }

    private func store(_ entry: Entry, in slot: Slot) {
        entries[slot] = entry
        stored.removeAll { $0 == slot }
        stored.append(slot)
        while stored.count > Self.capacity { entries[stored.removeFirst()] = nil }
    }

    /// A timetable past `freshness` is never read again
    private func purge() {
        let now = clock.now
        stored.removeAll { slot in
            guard let entry = entries[slot], now.timeIntervalSince(entry.fetchedAt) < Self.freshness else {
                entries[slot] = nil
                return true
            }
            return false
        }
    }

    private func reset(to epoch: Int) {
        self.epoch = epoch
        entries = [:]
        stored = []
        let flights = inFlight.values
        inFlight = [:]
        for flight in flights {
            flight.task.cancel()
            for waiter in flight.waiters.values { waiter.resume(throwing: CancellationError()) }
        }
    }

    /// The slot's fetch in flight. A cancelled caller stops waiting at once; the fetch carries on for anyone else.
    private func wait(for slot: Slot) async throws -> Entry {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled || inFlight[slot] == nil {
                    continuation.resume(throwing: CancellationError())
                } else {
                    inFlight[slot]?.waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id, for: slot) }
        }
    }

    private func cancelWaiter(_ id: UUID, for slot: Slot) {
        inFlight[slot]?.waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
}
