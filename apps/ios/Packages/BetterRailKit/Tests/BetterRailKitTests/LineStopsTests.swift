import Foundation
import Testing

@testable import BetterRailKit

/// `lineStops` in `line-stations.tsx`, and the push a station alert arrives in (`open-station-alert.ts`)
struct LineStopsTests {
    private let line = RailLines.line("1")

    @Test func aLineStopsWhereItCallsOnTheDaysTimetable() throws {
        let line = try #require(line)
        let weekday = line.stops(status: nil, on: .weekday)
        // Weekday trains of the line run through these without calling
        #expect(!weekday.contains { ["2820", "3100", "3300", "3400", "3500"].contains($0.stationId) })
        #expect(weekday.map(\.stationId) == line.stationIds.filter { id in weekday.contains { $0.stationId == id } })
        #expect(weekday.first { $0.stationId == "2500" }?.irregular == true)
        #expect(weekday.allSatisfy { $0.level == nil })
        // Another day's timetable calls elsewhere: the Be'er Sheva line stops at Binyamina only at the weekend
        let beerSheva = try #require(RailLines.line("3"))
        #expect(!beerSheva.stops(status: nil, on: .weekday).contains { $0.stationId == "2800" })
        #expect(beerSheva.stops(status: nil, on: .weekend).contains { $0.stationId == "2800" })
    }

    @Test func aStationWhereSomeTrainsTurnBackIsMarked() throws {
        // At peak hours every other train of the Haifa line starts or ends at Hadera East
        let haifa = try #require(RailLines.line("12"))
        #expect(haifa.stops(status: nil, on: .weekday).filter(\.isShortTerminal).map(\.stationId) == ["3900"])
    }

    @Test func aStationTakesTheWorstDisruptionNamingIt() throws {
        let line = try #require(line)
        let ids = line.stops(status: nil, on: .weekday).map(\.stationId)
        let first = try #require(ids.first)
        let second = try #require(ids.dropFirst().first)
        let status = StatusFixture.lineStatus(
            "1", .partSuspended,
            [
                StatusFixture.disruption("a", .minorDelays, [first, second], kind: .delays),
                StatusFixture.disruption("b", .partSuspended, [second]),
                // Extra trains are good news, and a disruption without a stretch names no station
                StatusFixture.disruption("c", .goodService, [first], kind: .delays),
                StatusFixture.disruption("d", .suspended, nil),
            ])
        let stops = line.stops(status: status, on: .weekday)
        #expect(stops.first { $0.stationId == first }?.level == .minorDelays)
        #expect(stops.first { $0.stationId == second }?.level == .partSuspended)
        #expect(stops.dropFirst(2).allSatisfy { $0.level == nil })
    }

    @Test func onlyAStationAlertPushIsOne() {
        let push = StationAlertPush(userInfo: ["aps": ["alert": "x"], "type": "station-alert", "stationId": "3700"])
        #expect(push == StationAlertPush(stationId: "3700"))
        #expect(StationAlertPush(userInfo: ["type": "station-alert"]) == nil)
        #expect(StationAlertPush(userInfo: ["type": "station-alert", "stationId": ""]) == nil)
        #expect(StationAlertPush(userInfo: ["type": "delay-guard", "stationId": "3700"]) == nil)
        #expect(StationAlertPush.shouldPresent(payload: ["type": "station-alert", "stationId": "3700"]))
        #expect(!StationAlertPush.shouldPresent(payload: ["type": "recurring-ride"]))
        #expect(
            AppLink.notification(userInfo: ["type": "station-alert", "stationId": "3700"])
                == .stationAlert(stationId: "3700"))
    }

    @Test func aPartlyCancelledTrainIsNamedAtTheStopsItMisses() throws {
        let line1 = try #require(RailLines.line("1"))
        let status = StatusFixture.lineStatus("1", .minorDelays, [StatusFixture.partlyCancelled()])
        let missed = line1.stops(status: status, on: .weekday).filter { !$0.missedBy.isEmpty }
        #expect(missed.map(\.stationId) == ["2200"])
        #expect(missed.first?.missedBy == [121])
    }
}
