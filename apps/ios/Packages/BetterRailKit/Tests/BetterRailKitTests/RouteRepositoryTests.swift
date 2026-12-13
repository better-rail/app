import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// The timetable queries' policies: the shared search entry, route details' patching of the list, change stations.
struct RouteRepositoryTests {
    struct Request: Hashable {
        var originId: String
        var destinationId: String
        var viaStation: String?
    }

    /// Answers each request from a table, counting the requests.
    final class Timetable: Sendable {
        let routes: Mutex<[Request: [RouteItem]]>
        let requests = Mutex<[Request]>([])

        init(_ routes: [Request: [RouteItem]] = [:]) {
            self.routes = Mutex(routes)
        }

        func count(_ request: Request) -> Int { requests.withLock { $0.filter { $0 == request }.count } }

        var getRoutes: RouteRepository.GetRoutes {
            { originId, destinationId, _, _, viaStation, _ in
                let request = Request(originId: originId, destinationId: destinationId, viaStation: viaStation)
                self.requests.withLock { $0.append(request) }
                return self.routes.withLock { $0[request] ?? [] }
            }
        }
    }

    let morning = Request(originId: "3700", destinationId: "2300")

    func route(delay: Int = 0) throws -> RouteItem {
        try RouteSpec(departureTime: "2026-12-13T08:15", arrivalTime: "2026-12-13T09:11", trains: [24], delays: [delay])
            .route()
    }

    @Test func thePlannersPrefetchAndTheListShareOneSearchKeptTwoHours() async throws {
        let clock = QueryTestClock()
        let gate = QueryGate<[RouteItem]>()
        let requests = Counter()
        let repository = RouteRepository(client: QueryClient(clock: clock)) { _, _, _, _, _, _ in
            requests.increment()
            return try await gate.wait()
        }
        let time = try fixtureTime("2026-12-13T08:00")
        let prefetch = Recorder(await repository.prefetchSearch(originId: "3700", destinationId: "2300", time: time))
        try await until { gate.count == 1 }

        // The list opens while the prefetch is still out, and joins it
        let list = Recorder(await repository.search(originId: "3700", destinationId: "2300", time: time, newest: true))
        gate.open(.success([try route()]))
        try await until { list.last?.data?.routes.count == 1 && prefetch.last?.data != nil }
        #expect(requests.value == 1)

        prefetch.cancel()
        list.cancel()
        try await until { clock.deadlines == [clock.now.addingTimeInterval(2 * 60 * 60)] }
        clock.advance(by: 5 * 60 + 1)
        await settle()
        #expect(await repository.cachedSearch(originId: "3700", destinationId: "2300", time: time) != nil)
        clock.advance(by: 2 * 60 * 60)
        try await until { await repository.cachedSearch(originId: "3700", destinationId: "2300", time: time) == nil }
    }

    @Test func aListObservedAgainRefetchesOnlyDataOlderThanAPoll() async throws {
        let clock = QueryTestClock()
        let timetable = Timetable([morning: [try route()]])
        let repository = RouteRepository(client: QueryClient(clock: clock), getRoutes: timetable.getRoutes)
        let time = try fixtureTime("2026-12-13T08:00")
        func observe() async throws -> Recorder<RouteSearchResult> {
            let list = Recorder(await repository.search(originId: "3700", destinationId: "2300", time: time, newest: true))
            try await until { list.last?.data != nil && list.last?.isFetching == false }
            return list
        }

        try await observe().cancel()
        #expect(timetable.count(morning) == 1)
        // Back from route details within the minute: the cached day is drawn without a request
        clock.advance(by: 30)
        try await observe().cancel()
        await settle()
        #expect(timetable.count(morning) == 1)
        clock.advance(by: 30)
        try await observe().cancel()
        #expect(timetable.count(morning) == 2)
    }

    @Test func aDetailsRefreshPatchesTheListsSearchesOfItsPairOnly() async throws {
        let other = Request(originId: "4600", destinationId: "2300")
        let timetable = Timetable([morning: [try route()], other: [try route()]])
        let repository = RouteRepository(client: QueryClient(clock: QueryTestClock()), getRoutes: timetable.getRoutes)
        let time = try fixtureTime("2026-12-13T08:00")
        let list = Recorder(await repository.search(originId: "3700", destinationId: "2300", time: time, newest: false))
        let otherList = Recorder(
            await repository.search(originId: "4600", destinationId: "2300", time: time, newest: false))
        try await until { list.last?.data != nil && otherList.last?.data != nil }
        let loadedAt = try #require(list.last?.dataUpdatedAt)

        let delayed = try route(delay: 5)
        timetable.routes.withLock { $0[morning] = [delayed] }
        let details = Recorder(await repository.details(of: try route(), originId: "3700", destinationId: "2300"))
        try await until { details.last?.data?.route.delay == 5 }
        try await until { list.last?.data?.routes.first?.delay == 5 }
        // Patched in place: the search keeps its age, so it isn't refetched for it
        #expect(list.last?.dataUpdatedAt == loadedAt)
        #expect(otherList.last?.data?.routes.first?.delay == 0)

        // A change-station search isn't what the list shows
        var viaRoute = try route()
        viaRoute.viaStationId = "4600"
        let viaDelayed = try route(delay: 9)
        timetable.routes.withLock {
            $0[Request(originId: "3700", destinationId: "2300", viaStation: "4600")] = [viaDelayed]
        }
        let viaDetails = Recorder(await repository.details(of: viaRoute, originId: "3700", destinationId: "2300"))
        try await until { viaDetails.last?.data?.route.delay == 9 }
        #expect(viaDetails.last?.data?.route.viaStationId == "4600")
        #expect(list.last?.data?.routes.first?.delay == 5)
        for recorder in [details, viaDetails] { recorder.cancel() }
        list.cancel()
        otherList.cancel()
    }

    @Test func aDetailsRefreshAnsweredAfterAResetPatchesNothing() async throws {
        let detailsGate = QueryGate<[RouteItem]>()
        let listed = try route()
        let client = QueryClient(clock: QueryTestClock())
        // Details ask for the route's own departure hour, the list for the searched one
        let repository = RouteRepository(client: client) { _, _, _, hour, _, _ in
            hour == "08:15" ? try await detailsGate.wait() : [listed]
        }
        let details = Recorder(await repository.details(of: listed, originId: "3700", destinationId: "2300"))
        try await until { detailsGate.count == 1 }

        await client.clear()
        let time = try fixtureTime("2026-12-13T08:00")
        let list = Recorder(await repository.search(originId: "3700", destinationId: "2300", time: time, newest: false))
        try await until { list.last?.data != nil && details.isFinished }
        detailsGate.open(.success([try route(delay: 5)]))
        await settle()
        #expect(list.last?.data?.routes.first?.delay == 0)
        list.cancel()
    }

    @Test func onlyTheListsSearchAsksForTheOpenStationsTrains() async throws {
        final class Asks: Sendable { let list = Mutex<[String]>([]) }
        let asks = Asks()
        let listed = try route()
        let repository = RouteRepository(client: QueryClient(clock: QueryTestClock())) {
            _, _, _, hour, viaStation, withAlternative in
            asks.list.withLock { $0.append("\(viaStation ?? "-") \(hour) \(withAlternative)") }
            return [listed]
        }
        let time = try fixtureTime("2026-12-13T08:00")
        let list = Recorder(await repository.search(originId: "3700", destinationId: "2300", time: time, newest: false))
        try await until { list.last?.data != nil }
        list.cancel()
        // Details ask for the route's own departure hour
        let details = Recorder(await repository.details(of: listed, originId: "3700", destinationId: "2300"))
        try await until { asks.list.withLock { $0.count } == 2 }
        details.cancel()
        _ = try await repository.changeStationRoute(
            for: listed, originId: "3700", destinationId: "2300", viaStationId: "4600")
        #expect(asks.list.withLock { $0 } == ["- 08:00 true", "- 08:15 false", "4600 08:15 false"])
    }

    @Test func aChangeStationReplacementIsKeptAMinuteUnlessEmpty() async throws {
        let clock = QueryTestClock()
        let empty = Request(originId: "3700", destinationId: "2300", viaStation: "4600")
        let found = Request(originId: "3700", destinationId: "2300", viaStation: "5000")
        let timetable = Timetable([found: [try route()]])
        let repository = RouteRepository(client: QueryClient(clock: clock), getRoutes: timetable.getRoutes)
        let current = try route()
        func replace(via station: String) async throws -> RouteItem? {
            try await repository.changeStationRoute(
                for: current, originId: "3700", destinationId: "2300", viaStationId: station
            )
        }

        #expect(try await replace(via: "4600") == nil)
        #expect(try await replace(via: "4600") == nil)
        #expect(timetable.count(empty) == 2)

        #expect(try await replace(via: "5000")?.trainNumbers == [24])
        clock.advance(by: 59)
        #expect(try await replace(via: "5000") != nil)
        #expect(timetable.count(found) == 1)
        clock.advance(by: 1)
        #expect(try await replace(via: "5000") != nil)
        #expect(timetable.count(found) == 2)
    }

    @Test func changeStationFetchesKeepNothingAfterAResetOrAnEmptyAnswer() async throws {
        let gate = QueryGate<[RouteItem]>()
        let client = QueryClient(clock: QueryTestClock())
        let repository = RouteRepository(client: client) { _, _, _, _, _, _ in try await gate.wait() }
        let current = try route()
        func key(_ station: String) -> ChangeStationKey {
            ChangeStationKey(
                originId: "3700", destinationId: "2300", departureTime: current.departureTime, viaStationId: station
            )
        }

        // A reset right after the prefetch returns drops every fetch it started
        await repository.prefetchChangeStations(
            for: current, originId: "3700", destinationId: "2300", stationIds: ["4600", "5000"]
        )
        await client.clear()
        try await until { gate.count == 2 }
        gate.open(.success([current]))
        gate.open(.success([current]))
        await settle()
        #expect(await client.data(for: key("4600")) == nil)
        #expect(await client.data(for: key("5000")) == nil)

        // The caller left, but the shared fetch still doesn't keep its empty answer
        let leaving = Task {
            try await repository.changeStationRoute(
                for: current, originId: "3700", destinationId: "2300", viaStationId: "4600"
            )
        }
        try await until { gate.count == 1 }
        leaving.cancel()
        _ = await leaving.result
        gate.open(.success([]))
        await settle()
        let again = Task {
            try await repository.changeStationRoute(
                for: current, originId: "3700", destinationId: "2300", viaStationId: "4600"
            )
        }
        try await until { gate.count == 1 }
        gate.open(.success([current]))
        #expect(try await again.value != nil)
    }
}
