import Foundation
import Testing

@testable import BetterRailKit

/// Where the ride is between two calls (`RouteItem.ridePosition`): the map fills the route up to there
struct RidePositionTests {
    private let departure = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { departure.addingTimeInterval(minutes * 60) }

    /// 1 → 10 → 11 → 2 in half an hour, ten minutes at 2, then 2 → 3 in twenty
    private func route(delay: Int = 0, forecasts: [Int: Double] = [:]) -> RouteItem {
        RideFixture.route([
            RideFixture.train(
                101, 1, 2, departure: at(0), arrival: at(30), stops: [(10, at(10)), (11, at(20))],
                forecasts: forecasts, delay: delay),
            RideFixture.train(202, 2, 3, departure: at(40), arrival: at(60)),
        ])
    }

    @Test func thereIsNoneBeforeTheFirstTrainLeaves() {
        #expect(route().ridePosition(at: at(-1)) == nil)
        #expect(RideFixture.route([]).ridePosition(at: at(5)) == nil)
    }

    @Test func itMovesEvenlyBetweenTwoCalls() {
        let route = route()
        #expect(route.ridePosition(at: at(0)) == RidePosition(trainIndex: 0, stretch: 0, fraction: 0))
        #expect(route.ridePosition(at: at(5)) == RidePosition(trainIndex: 0, stretch: 0, fraction: 0.5))
        #expect(route.ridePosition(at: at(17.5)) == RidePosition(trainIndex: 0, stretch: 1, fraction: 0.75))
        #expect(route.ridePosition(at: at(29)) == RidePosition(trainIndex: 0, stretch: 2, fraction: 0.9))
    }

    @Test func itWaitsAtTheChangeStationAndGoesOnWithTheNextTrain() {
        let route = route()
        #expect(route.ridePosition(at: at(30)) == RidePosition(trainIndex: 0, stretch: 2, fraction: 1))
        #expect(route.ridePosition(at: at(39)) == RidePosition(trainIndex: 0, stretch: 2, fraction: 1))
        #expect(route.ridePosition(at: at(45)) == RidePosition(trainIndex: 1, stretch: 0, fraction: 0.25))
        // Arrived, and long after
        #expect(route.ridePosition(at: at(60)) == RidePosition(trainIndex: 1, stretch: 0, fraction: 1))
        #expect(route.ridePosition(at: at(600)) == RidePosition(trainIndex: 1, stretch: 0, fraction: 1))
    }

    @Test func theStationsBehindItAreTheOnesItReached() {
        let route = route()
        func reached(_ minutes: Double) -> [Int] {
            route.ridePosition(at: at(minutes)).map(route.stationIds(reachedBy:)) ?? []
        }
        #expect(reached(-1) == [])
        #expect(reached(5) == [1])
        #expect(reached(15) == [1, 10])
        // At the change station, and on from it: it ends one train and starts the next
        #expect(reached(35) == [1, 10, 11, 2])
        #expect(reached(45) == [1, 10, 11, 2, 2])
        #expect(reached(60) == [1, 10, 11, 2, 2, 3])
    }

    @Test func aLateTrainIsFurtherBack() {
        // Four minutes late all the way: it left at +4 and reaches the first stop at +14
        #expect(route(delay: 4).ridePosition(at: at(3)) == nil)
        #expect(route(delay: 4).ridePosition(at: at(9)) == RidePosition(trainIndex: 0, stretch: 0, fraction: 0.5))
        // Each station by its own forecast: on time at the start, ten minutes late into the first stop
        let forecast = route(forecasts: [10: 10, 11: 10, 2: 10])
        #expect(forecast.ridePosition(at: at(5)) == RidePosition(trainIndex: 0, stretch: 0, fraction: 0.25))
        // It leaves that stop ten minutes late too
        #expect(forecast.ridePosition(at: at(25)) == RidePosition(trainIndex: 0, stretch: 1, fraction: 0.5))
    }

    @Test func itStandsAtAStopUntilTheTrainLeavesIt() {
        var train = RideFixture.train(101, 1, 2, departure: at(0), arrival: at(30))
        train.stopStations = [
            StopStation(
                stationId: 10, arrivalTime: at(10), arrivalTimeString: "", departureTime: at(12),
                departureTimeString: "", platform: 0)
        ]
        let route = RideFixture.route([train])
        #expect(route.ridePosition(at: at(11)) == RidePosition(trainIndex: 0, stretch: 0, fraction: 1))
        #expect(route.ridePosition(at: at(21)) == RidePosition(trainIndex: 0, stretch: 1, fraction: 0.5))
    }

    @Test func aStopTheTrainSkipsIsNotACall() {
        var train = RideFixture.train(101, 1, 2, departure: at(0), arrival: at(30), stops: [(10, at(10)), (11, at(20))])
        train.stopStations[0].cancelled = true
        #expect(train.callStationIds == [1, 11, 2])
        #expect(
            RideFixture.route([train]).ridePosition(at: at(10)) == RidePosition(trainIndex: 0, stretch: 0, fraction: 0.5))
    }
}
