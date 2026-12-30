import Foundation
import Testing

@testable import BetterRailKit

/// `station-delay.test.ts`. A train running 1 -> 2 -> 3 -> 4, 4 minutes late, with forecasts for stations 3 and 4 only.
struct StationDelayTests {
    private func train(
        currentLastStation: Int? = nil, nextStation: Int? = nil, forecasts: [Int: Double] = [3: 2, 4: 0]
    ) -> Train {
        RideFixture.train(
            run: RideFixture.run([1, 2, 3, 4]),
            position: TrainPosition(
                calcDiffMinutes: 4, currentLastStation: currentLastStation, nextStation: nextStation),
            forecasts: forecasts, delay: 4
        )
    }

    @Test func usesTheStationsOwnForecast() {
        #expect(train().stationDelay(at: 3) == 2)
        #expect(train().stationDelay(at: 4) == 0)
    }

    @Test func fallsBackToTheTrainsDelayWithoutAForecast() {
        #expect(train().stationDelay(at: 2) == 4)
    }

    @Test func neverForecastsAnEarlyTrain() {
        #expect(train(forecasts: [3: -2]).stationDelay(at: 3) == 0)
    }

    @Test func showsNoDelayAtStationsTheTrainAlreadyLeft() {
        #expect(train(currentLastStation: 3, nextStation: 4).displayedStationDelay(at: 2) == 0)
        #expect(train(currentLastStation: 3, nextStation: 4).displayedStationDelay(at: 3) == 0)
    }

    @Test func keepsTheDelayAtTheStationTheTrainStandsAt() {
        #expect(train(currentLastStation: 3, nextStation: 0).displayedStationDelay(at: 3) == 2)
    }
}

/// Train 722 on 2026-12-30: 16 minutes late leaving its last station, held up since, and forecast 25 late at the end.
struct ExpectedArrivalTests {
    private let t0: Date

    init() throws { t0 = try RideFixture.date("2026-12-09T10:00:00") }

    private func route(forecasts: [Int: Double]) -> RouteItem {
        var route = RideFixture.route([
            RideFixture.train(1, 1, 4, departure: t0, arrival: t0.addingRideMinutes(30), forecasts: forecasts, delay: 16)
        ])
        route.delay = 16
        return route
    }

    @Test func arrivesByTheForecastAtTheRidersStop() {
        let heldUp = route(forecasts: [4: 25])
        #expect(heldUp.expectedArrival == t0.addingRideMinutes(55))
        #expect(!heldUp.isInThePast(now: t0.addingRideMinutes(50)))
        #expect(heldUp.isInThePast(now: t0.addingRideMinutes(56)))
    }

    @Test func arrivesByTheTrainsDelayWithoutAForecast() {
        #expect(route(forecasts: [:]).expectedArrival == t0.addingRideMinutes(46))
    }

    /// A refresh replaces the trains and keeps the route's own times
    @Test func arrivesByTheRefreshedTrainsTime() {
        var refreshed = route(forecasts: [4: 25])
        refreshed.trains[0].arrivalTime = t0.addingRideMinutes(40)
        #expect(refreshed.expectedArrival == t0.addingRideMinutes(65))
    }

    @Test func showsTheBoardingDelayUntilTheTrainLeavesAndThenTheArrivalForecast() {
        let waiting = t0.addingRideMinutes(-10)
        #expect(route(forecasts: [4: 25]).currentDelay(at: waiting) == 16)
        #expect(route(forecasts: [1: 5, 4: 25]).currentDelay(at: waiting) == 5)
        #expect(route(forecasts: [4: 25]).currentDelay(at: t0.addingRideMinutes(20)) == 25)
        // Still the arrival forecast once the ride is over
        #expect(route(forecasts: [4: 25]).currentDelay(at: t0.addingRideMinutes(90)) == 25)
    }
}

/// `station-delay.test.ts` `rideStateDelay`: change at station 4. 1 -> 4 (stopping at 2) arrives 10:20, 4 -> 7 leaves
/// 10:25.
struct RideStateDelayTests {
    private let t0: Date
    private let route: RouteItem

    init() throws {
        t0 = try RideFixture.date("2026-12-09T10:00:00")
        let at = { [t0] (minute: Int) in t0.addingRideMinutes(minute) }
        route = RideFixture.route([
            RideFixture.train(
                1, 1, 4, departure: at(0), arrival: at(20), stops: [(2, at(10))], forecasts: [1: 6, 4: 1]
            ),
            RideFixture.train(4, 4, 7, departure: at(25), arrival: at(40), forecasts: [4: 10, 7: 0]),
        ])
    }

    @Test func countsWaitingByTheBoardingForecastAndRidingByTheArrivalForecast() {
        #expect(route.rideStateDelay(nextStationId: 1, now: t0) == 6)
        #expect(route.rideStateDelay(nextStationId: 2, now: t0) == 1)
    }

    @Test func countsTheWayToAChangeStationByTheIncomingTrainsArrivalForecast() {
        #expect(route.rideStateDelay(nextStationId: 4, now: t0.addingRideMinutes(15)) == 1)
        #expect(route.rideStateDelay(nextStationId: 4, now: t0.addingRideMinutes(22)) == 10)
    }

    @Test func waitsAtAChangeStationUntilTheNextTrainsForecastDeparture() {
        // Arrived 10:21, the next train leaves 10:35
        let now = t0.addingRideMinutes(22)
        let nextStationId = route.closestStation(at: now)
        #expect(nextStationId == 4)
        let delay = route.rideStateDelay(nextStationId: nextStationId, now: now)
        #expect(
            route.rideStatus(train: route.train(atStation: 4), nextStationId: 4, delay: delay, now: now) == .inExchange)
    }
}
