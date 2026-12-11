import Foundation
import Testing

@testable import BetterRailKit

/// `route-api.ts` normalization against a recorded response (see `_fixtureNotes` in the fixture for the edits).
struct RouteNormalizationTests {
    let routes: [RouteItem]

    init() throws {
        let response = try JSONDecoder().decode(RailAPI.SearchResponse.self, from: Fixture.data("search-train-response"))
        let travels = try #require(response.result?.travels)
        let day = try #require(IsraelTime.day(fromAPI: "2026-12-13"))
        routes = RouteNormalization.routes(from: travels, requestDay: day, stations: try Stations.bundled.get())
    }

    @Test func keepsTheServiceDaysTravelsInOrder() {
        #expect(routes.map(\.trainNumbers) == [[1, 3, 5, 613], [7, 429], [21], [103, 403], [23], [135, 683]])
        #expect(routes.map(\.isExchange) == [true, true, false, true, false, true])
    }

    @Test func readsTimesAsIsraelWallClock() throws {
        let route = routes[0]
        // December is UTC+2
        #expect(route.departureTime == (try Date("2026-12-12T22:54:00Z", strategy: .iso8601)))
        #expect(route.departureTimeString == "2026-12-13T00:54:00")
        #expect(route.duration == 7 * 3600 + 5 * 60)
        let stop = route.trains[0].stopStations[0]
        #expect(stop.stationId == 1500 && stop.platform == 2)
        #expect(stop.arrivalTime == (try Date("2026-12-12T23:01:00Z", strategy: .iso8601)))
        // The last leg arrives after midnight
        #expect(routes[5].arrivalTime == (try Date("2026-12-13T23:28:00Z", strategy: .iso8601)))
    }

    @Test func liveDelayPlatformChangeAndCars() {
        let route = routes[1]
        let train = route.trains[0]
        #expect(route.delay == 4)
        #expect(train.delay == 4 && route.trains[1].delay == 0)
        #expect(train.originPlatform == 3 && train.originPlatformChanged && !train.destinationPlatformChanged)
        #expect(train.etaDiffTimes == [EtaDiffTime(stationId: 3300, difMin: 3.6), EtaDiffTime(stationId: 3500, difMin: 4.2)])
        #expect(train.visaWagonData?.trainType == "DD")
        #expect(train.visaWagonData?.wagons.map(\.position) == [1, 2])
        #expect(train.visaWagonData?.wagons.first?.handicapped == true)
        #expect(!route.isCancelled)
    }

    @Test func shortenedRunCancelsTheDestination() {
        let train = routes[2].trains[0]
        #expect(train.lastStopStationId == 7300 && train.isLastStopChanged)
        #expect(train.destinationCancelled && !train.originCancelled && !train.isCancelled)
        #expect(routes[2].isCancelled)
    }

    @Test func ghostLastStopKeepsTheScheduledOne() {
        let train = routes[3].trains[0]
        #expect(train.lastStopStationId == 400 && !train.isLastStopChanged)
    }

    @Test func cancelledTrainCancelsTheRoute() {
        let train = routes[4].trains[0]
        #expect(train.isCancelled && routes[4].isCancelled)
        #expect(train.destinationPlatformChanged && train.stopStations[0].platformChanged)
        #expect(!routes[0].isCancelled && !routes[3].isCancelled)
    }

    @Test func laterFasterRouteOvertakes() {
        // 03:47 → 07:00 with two trains beats 00:54 → 07:59 with four
        #expect(routes[0].overtakenBy?.trainNumbers == [7, 429])
        #expect(routes[1].overtakenBy == nil)
        // The cancelled 06:30 can't overtake anything
        #expect(routes.allSatisfy { $0.overtakenBy?.trainNumbers != [23] })
    }

    @Test func dropsOtherDaysAndKeepsDeparturesBefore2am() throws {
        let travel = { (departure: String) in
            """
            {"departureTime":"\(departure)","arrivalTime":"\(departure)","trains":[{"trainNumber":1,"orignStation":3700,\
            "destinationStation":2300,"departureTime":"\(departure)","arrivalTime":"\(departure)","routeStations":[]}]}
            """
        }
        let departures = ["2026-12-12T23:59:00", "2026-12-13T05:00:00", "2026-12-14T01:59:00", "2026-12-14T02:00:00"]
        let json = "[\(departures.map(travel).joined(separator: ",")),{\"departureTime\":\"2026-12-13T06:00:00\",\"arrivalTime\":\"2026-12-13T07:00:00\",\"trains\":[]}]"
        let travels = try JSONDecoder().decode([RailAPI.Travel].self, from: Data(json.utf8))
        let day = try #require(IsraelTime.day(fromAPI: "2026-12-13"))
        let kept = RouteNormalization.routes(from: travels, requestDay: day, stations: try Stations.bundled.get())
        // A travel without trains is skipped too
        #expect(kept.map(\.departureTimeString) == ["2026-12-13T05:00:00", "2026-12-14T01:59:00"])
        #expect(kept[0].trains[0].lastStopStationId == nil)
    }
}
