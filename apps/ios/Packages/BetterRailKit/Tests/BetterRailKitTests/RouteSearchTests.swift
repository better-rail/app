import Foundation
import Synchronization
import Testing

@testable import BetterRailKit

/// `search-routes.test.ts`, from the shared `route-search.json`.
struct RouteSearchTests {
    struct SearchFixture: Decodable {
        let timetables: [String: [String: [RouteSpec]]]
        let cases: [Case]
    }

    struct Case: Decodable, Sendable, CustomTestStringConvertible {
        struct Expected: Decodable, Sendable {
            struct Warning: Decodable, Sendable {
                let requestedTime: String
                let routesDate: String
                let warningType: String
            }

            let trainNumbers: [Int]?
            let resolvedTime: String?
            let resultType: String?
            let warning: Warning?
            let error: String?
        }

        let name: String
        let timetable: String
        let requestedTime: String
        let failingDates: [String]?
        let expected: Expected

        var testDescription: String { name }
    }

    struct Down: Error {}

    static func fixture() throws -> SearchFixture { try Fixture.shared("route-search", as: SearchFixture.self) }

    @Test(arguments: try fixture().cases)
    func search(_ testCase: Case) async throws {
        let specs = try #require(try Self.fixture().timetables[testCase.timetable])
        let timetable = try specs.mapValues { try $0.map { try $0.route() } }
        let failing = Set(testCase.failingDates ?? [])
        let requested = try fixtureTime(testCase.requestedTime)
        let getRoutes: RouteSearch.GetRoutes = { date, _ in
            if failing.contains(date) { throw Down() }
            return timetable[date] ?? []
        }

        switch testCase.expected.error {
        case "not-found":
            await #expect(throws: RoutesNotFoundError.self) { try await RouteSearch.search(requestedTime: requested, getRoutes: getRoutes) }
            return
        case "request-failed":
            await #expect(throws: Down.self) { try await RouteSearch.search(requestedTime: requested, getRoutes: getRoutes) }
            return
        default:
            break
        }

        let expected = testCase.expected
        let result = try await RouteSearch.search(requestedTime: requested, getRoutes: getRoutes)
        #expect(result.routes.map { $0.trains[0].trainNumber } == expected.trainNumbers)
        #expect(result.requestedTime == requested)
        #expect(result.resolvedTime == (try fixtureTime(try #require(expected.resolvedTime))))
        #expect(result.resultType.rawValue == expected.resultType)
        let warning = try expected.warning.map {
            RouteListWarning(
                requestedTime: try fixtureTime($0.requestedTime), routesDate: try fixtureTime($0.routesDate),
                warningType: try #require(RouteResultType(rawValue: $0.warningType))
            )
        }
        #expect(RouteList.warning(for: [result]) == warning)
    }

    @Test func asksForTheDayAndHourInIsrael() throws {
        // 22:30 UTC is already the next day in Israel
        let time = try Date("2026-12-09T22:30:00Z", strategy: .iso8601)
        let (date, hour) = RouteSearch.apiDateAndHour(time)
        #expect(date == "2026-12-10")
        #expect(hour == "00:30")
    }

    @Test func cancellingWhileThePreviousEveningLoadsFailsTheSearch() async throws {
        let (todayLoaded, loaded) = AsyncStream<Void>.makeStream()
        let today = try RouteSpec(
            departureTime: "2026-12-10T00:28", arrivalTime: "2026-12-10T01:27", trains: [2], delays: nil
        ).route()
        let search = Task {
            try await RouteSearch.search(requestedTime: try fixtureTime("2026-12-10T00:30")) { date, _ in
                if date == "2026-12-09" {
                    // Swallowed by the previous-evening fetch, which then returns []
                    try await Task.sleep(for: .seconds(60))
                    return []
                }
                loaded.yield()
                return [today]
            }
        }
        for await _ in todayLoaded { break }
        search.cancel()
        await #expect(throws: CancellationError.self) { try await search.value }
    }

    @Test func asksForThePreviousEveningAtNoon() async throws {
        final class Requests: Sendable { let list = Mutex<[String]>([]) }
        let requests = Requests()
        _ = try? await RouteSearch.search(requestedTime: try fixtureTime("2026-12-10T00:30")) { date, hour in
            requests.list.withLock { $0.append("\(date) \(hour)") }
            return []
        }
        let expected: Set = ["2026-12-09 12:00", "2026-12-10 00:30", "2026-12-11 00:30", "2026-12-12 00:30", "2026-12-13 00:30"]
        #expect(Set(requests.list.withLock { $0 }) == expected)
    }
}
