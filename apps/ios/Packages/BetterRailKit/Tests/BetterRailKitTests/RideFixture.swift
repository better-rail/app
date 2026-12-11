import Foundation
import Testing

@testable import BetterRailKit

/// `test/fixtures/ride-route.ts`: the shared `ride-route.json`, placed on the clock, plus a train builder for the
/// tests that need only a few of its fields.
enum RideFixture {
    private struct File: Decodable {
        struct Stop: Decodable {
            var stationId: Int
            var departureMinute: Int
        }

        struct Leg: Decodable {
            var trainNumber: Int
            var originStationId: Int
            var destinationStationId: Int
            var departureMinute: Int
            var arrivalMinute: Int
            var stopStations: [Stop]
            var delay: Int
        }

        var trains: [Leg]
    }

    static func date(_ api: String) throws -> Date {
        try #require(IsraelTime.date(fromAPI: api))
    }

    /// The fixed clock the ride tests run at
    static func now() throws -> Date { try date("2026-12-13T10:00:00") }

    /// The two-leg route (1 -> (10, 11) -> 2, then 2 -> (20) -> 3), departing `departingIn` minutes from `now()`; pass a
    /// negative value for a route in progress.
    static func route(departingIn minutes: Int) throws -> RouteItem {
        let file = try JSONDecoder().decode(File.self, from: Fixture.data("ride-route"))
        let departure = try now().addingRideMinutes(minutes)
        let at = { (minute: Int) in departure.addingRideMinutes(minute) }
        let trains = file.trains.map { leg in
            train(
                leg.trainNumber, leg.originStationId, leg.destinationStationId, departure: at(leg.departureMinute),
                arrival: at(leg.arrivalMinute),
                stops: leg.stopStations.map { ($0.stationId, at($0.departureMinute)) }, delay: leg.delay
            )
        }
        return route(trains)
    }

    static func route(_ trains: [Train]) -> RouteItem {
        let first = trains.first
        let last = trains.last
        return RouteItem(
            departureTime: first?.departureTime ?? .distantPast, departureTimeString: "",
            arrivalTime: last?.arrivalTime ?? .distantPast, arrivalTimeString: "", trains: trains
        )
    }

    static func train(
        _ trainNumber: Int = 0, _ originStationId: Int = 0, _ destinationStationId: Int = 0,
        departure: Date = .distantPast, arrival: Date = .distantPast, stops: [(Int, Date)] = [],
        run: [RouteStation] = [], position: TrainPosition? = nil, forecasts: [Int: Double] = [:], delay: Int = 0
    ) -> Train {
        Train(
            trainNumber: trainNumber, originStationId: originStationId, destinationStationId: destinationStationId,
            departureTime: departure, departureTimeString: "", arrivalTime: arrival, arrivalTimeString: "",
            originPlatform: 0, destinationPlatform: 0,
            stopStations: stops.map { id, time in
                StopStation(
                    stationId: id, arrivalTime: time, arrivalTimeString: "", departureTime: time,
                    departureTimeString: "",
                    platform: 0
                )
            },
            routeStations: run, delay: delay, trainPosition: position,
            etaDiffTimes: forecasts.isEmpty
                ? nil : forecasts.sorted { $0.key < $1.key }.map { EtaDiffTime(stationId: $0.key, difMin: $0.value) }
        )
    }

    /// A train's run with optional platforms and "HH:mm" times
    static func run(_ stationIds: [Int], platforms: [Int] = [], times: [String] = []) -> [RouteStation] {
        stationIds.enumerated().map { index, id in
            RouteStation(
                stationId: id, arrivalTime: index < times.count ? times[index] : "",
                platform: index < platforms.count ? platforms[index] : 0
            )
        }
    }
}
