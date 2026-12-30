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
        routes = RouteNormalization.routes(from: travels, requestDay: day, stations: try Stations.current.get())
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
        let kept = RouteNormalization.routes(from: travels, requestDay: day, stations: try Stations.current.get())
        // A travel without trains is skipped too
        #expect(kept.map(\.departureTimeString) == ["2026-12-13T05:00:00", "2026-12-14T01:59:00"])
        #expect(kept[0].trains[0].lastStopStationId == nil)
    }
}

/// What an answer covers (`DayTimetable`), read from the rail API's own travels (Android `RouteLogicTest`).
struct AddedTravelsTests {
    /// An answer asked at 22:40: the rail API's last train left at 22:30, so it lists the next day's, and the server
    /// added the 22:45
    func lateAnswer(mark: String) throws -> DayTimetable {
        let travel = { (number: Int, departure: String, extra: String) in
            """
            {"departureTime":"\(departure)","arrivalTime":"\(departure)","freeSeats":0,\(extra)"trains":[{\
            "trainNumber":\(number),"orignStation":680,"destinationStation":2300,"departureTime":"\(departure)",\
            "arrivalTime":"\(departure)","routeStations":[]}]}
            """
        }
        let travels = [
            travel(790, "2026-12-03T22:30:00", ""), travel(596, "2026-12-03T22:45:00", mark),
            travel(702, "2026-12-04T05:26:00", ""),
        ]
        let json = #"{"result":{"travels":["# + travels.joined(separator: ",") + "]}}"
        let response = try JSONDecoder().decode(RailAPI.SearchResponse.self, from: Data(json.utf8))
        let decoded = try #require(response.result?.travels)
        #expect(decoded.count == 3)
        return RouteNormalization.day(
            from: decoded, alternative: nil, requestDay: try fixtureDay("2026-12-03"),
            stations: try Stations.current.get())
    }

    @Test func whatAnAnswerCoversIsReadFromTheRailAPIsOwnTravelsNotTheChangesTheServerAdded() throws {
        let asked = try fixtureTime("2026-12-03T22:40")
        let day = try lateAnswer(mark: #""isAdded":true,"#)
        #expect(day.lastDepartureOnDay == (try fixtureTime("2026-12-03T22:30")))
        #expect(day.lastDeparture == (try fixtureTime("2026-12-04T05:26")))
        #expect(!day.isTheDaysAnswer(asked: asked))
        // The added change is still listed
        #expect(day.routes.map(\.trainNumbers) == [[790], [596]])
    }

    @Test func anAnswerThatMarksNoTravelCountsThemAllAsBefore() throws {
        let asked = try fixtureTime("2026-12-03T22:40")
        for mark in ["", #""isAdded":false,"#, #""isAdded":null,"#] {
            let day = try lateAnswer(mark: mark)
            #expect(day.lastDepartureOnDay == (try fixtureTime("2026-12-03T22:45")))
            #expect(day.isTheDaysAnswer(asked: asked))
        }
    }

    @Test func anAnswerOfAddedChangesOnlyIsNeverAnotherTimes() throws {
        let json = """
            [{"departureTime":"2026-12-03T08:00:00","arrivalTime":"2026-12-03T08:30:00","isAdded":true,"trains":[{\
            "trainNumber":1,"orignStation":3700,"destinationStation":2300,"departureTime":"2026-12-03T08:00:00",\
            "arrivalTime":"2026-12-03T08:30:00","routeStations":[]}]}]
            """
        let travels = try JSONDecoder().decode([RailAPI.Travel].self, from: Data(json.utf8))
        #expect(travels.map(\.isAdded) == [true])
        let day = RouteNormalization.day(
            from: travels, alternative: nil, requestDay: try fixtureDay("2026-12-03"),
            stations: try Stations.current.get())
        #expect(day.lastDeparture == nil)
        #expect(!day.covers(try fixtureTime("2026-12-03T07:00")))
        // It still has a journey to show, so it is kept as its own hour's
        #expect(!day.isEmpty)
    }
}

struct LenientDecodingTests {
    @Test func malformedTravelDoesNotDiscardTheDay() throws {
        let train = { (arrival: String) in
            """
            {"trainNumber":1,"orignStation":3700,"destinationStation":2300,"departureTime":"2026-12-13T08:00:00",\
            "arrivalTime":\(arrival),"routeStations":[]}
            """
        }
        let travel = { (arrival: String) in
            """
            {"departureTime":"2026-12-13T08:00:00","arrivalTime":"2026-12-13T09:00:00","trains":[\(train(arrival))]}
            """
        }
        // The broken travel comes first, so the decoder has to step past it
        let json = #"{"result":{"travels":["# + travel("null") + "," + travel(#""2026-12-13T09:00:00""#) + "]}}"
        let response = try JSONDecoder().decode(RailAPI.SearchResponse.self, from: Data(json.utf8))
        #expect(response.result?.travels?.map(\.arrivalTime) == ["2026-12-13T09:00:00"])
    }

    @Test func brokenEnvelopeIsStillAnError() {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(RailAPI.SearchResponse.self, from: Data(#"{"result":{"travels":{}}}"#.utf8))
        }
    }

    @Test func routeIdIgnoresTheTimestampSpelling() throws {
        let route = { (departure: String) throws in
            let date = try #require(IsraelTime.date(fromAPI: departure))
            let train = Train(
                trainNumber: 101, originStationId: 3700, destinationStationId: 2300, departureTime: date,
                departureTimeString: departure, arrivalTime: date, arrivalTimeString: departure, originPlatform: 1,
                destinationPlatform: 1
            )
            return RouteItem(
                departureTime: date, departureTimeString: departure, arrivalTime: date, arrivalTimeString: departure,
                trains: [train]
            )
        }
        let ids = try ["2026-12-13T08:00", "2026-12-13T08:00:00", "2026-12-13T08:00:00.000"].map { try route($0).id }
        #expect(Set(ids).count == 1)
        #expect(try route("2026-12-14T08:00:00").id != ids[0])
    }
}
