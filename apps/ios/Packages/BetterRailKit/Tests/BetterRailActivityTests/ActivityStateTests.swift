import BetterRailKit
import Foundation
import Testing

@testable import BetterRailActivity

/// Hof HaCarmel → Tel Aviv Savidor (change) → Jerusalem Yitzhak Navon, both trains 2 minutes late
private let route = ActivityRoute(
    departureTime: "2026-11-15T07:45:00",
    arrivalTime: "2026-11-15T09:31:00",
    trains: [
        ActivityTrain(
            trainNumber: 131, orignStation: 2300, destinationStation: 3700, arrivalTime: "2026-11-15T08:41:00",
            departureTime: "2026-11-15T07:45:00",
            stopStations: [ActivityStopStation(stationId: 2800, platform: 1, arrivalTime: "2026-11-15T08:05:00", departureTime: "2026-11-15T08:06:00")],
            routeStations: [ActivityRouteStation(stationId: 4600, arrivalTime: "08:55", platform: 1)],
            originPlatform: 2, destPlatform: 3, trainPosition: ActivityTrainPosition(calcDiffMinutes: 2)
        ),
        ActivityTrain(
            trainNumber: 7031, orignStation: 3700, destinationStation: 680, arrivalTime: "2026-11-15T09:31:00",
            departureTime: "2026-11-15T08:52:00",
            stopStations: [ActivityStopStation(stationId: 8600, platform: 1, arrivalTime: "2026-11-15T09:05:00", departureTime: "2026-11-15T09:06:00")],
            routeStations: [ActivityRouteStation(stationId: 680, arrivalTime: "09:31", platform: 1)],
            originPlatform: 5, destPlatform: 1, trainPosition: ActivityTrainPosition(calcDiffMinutes: 2)
        ),
    ]
)

struct ActivityStateTests {
    /// The state a ride's activity starts in, as route details shows it: `getOff` only ever comes from a push
    @Test(arguments: [
        ("07:40:00", ActivityStatus.waitForTrain, 2300),
        ("08:20:00", .inTransit, 3700),
        // 30 s before the delayed arrival at the change station
        ("08:42:30", .inTransit, 3700),
        ("08:47:00", .inExchange, 3700),
        // The onward train left 30 s ago: the rider is on it, not arrived at the change station
        ("08:54:30", .inTransit, 3700),
        ("09:20:00", .inTransit, 680),
        ("09:32:30", .inTransit, 680),
        ("09:40:00", .arrived, 680),
    ])
    func startState(time: String, status: ActivityStatus, nextStationId: Int) throws {
        let now = try #require(IsraelTime.date(fromAPI: "2026-11-15T\(time)"))
        let state = try route.currentState(now: now)
        #expect(state == .init(delay: 2, nextStationId: nextStationId, status: status))
    }

    /// A rider abroad (or a phone set to another zone) gets the same state: the times are Israel time, not the device's
    @Test func deviceTimeZoneDoesntShiftTheRoute() throws {
        let deviceZone = NSTimeZone.default
        NSTimeZone.default = try #require(TimeZone(identifier: "America/New_York"))
        defer { NSTimeZone.default = deviceZone }

        let now = try #require(IsraelTime.date(fromAPI: "2026-11-15T08:42:30"))
        #expect(try route.currentState(now: now) == .init(delay: 2, nextStationId: 3700, status: .inTransit))
    }
}
