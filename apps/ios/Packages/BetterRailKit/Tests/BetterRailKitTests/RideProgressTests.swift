import Foundation
import Testing

@testable import BetterRailKit

/// `ride-progress.test.ts`
struct RideProgressTests {
    // Not part of the route: what's left while a refetched route's stops change under the previous one
    private let unknownStationId = 999

    @Test func marksEveryStationIdleWhenTheNextStationIsntPartOfTheRoute() throws {
        let route = try RideFixture.route(departingIn: 10)
        let stations = route.stopStationStates(nextStationId: unknownStationId, status: .loading)
        let idle = StopLineState(top: .idle, bottom: .idle)
        #expect(stations == [10: idle, 11: idle, 20: idle])
    }

    @Test func marksThePassedStationsWhileEnRoute() throws {
        let route = try RideFixture.route(departingIn: -15)
        let stations = route.stopStationStates(nextStationId: 11, status: .inTransit)
        // Station 10 was visited, and the leg between it and station 11 is under way
        #expect(stations[10] == StopLineState(top: .passed, bottom: .inProgress))
        #expect(stations[11] == StopLineState(top: .inProgress, bottom: .idle))
    }

    @Test func hasNoEndDateWhenTheNextStationIsntPartOfTheRoute() throws {
        let route = try RideFixture.route(departingIn: 10)
        let state = RideState(status: .loading, delay: 0, nextStationId: unknownStationId)
        #expect(route.statusEndDate(state, now: try RideFixture.now()) == nil)
    }

    @Test func waitingEndsOnTheDelayedDeparture() throws {
        let route = try RideFixture.route(departingIn: 10)
        let now = try RideFixture.now()
        let onTime = RideState(status: .waitForTrain, delay: 0, nextStationId: 1)
        let late = RideState(status: .waitForTrain, delay: 5, nextStationId: 1)
        #expect(route.statusEndDate(onTime, now: now) == route.trains[0].departureTime)
        #expect(route.statusEndDate(late, now: now) == route.trains[0].departureTime.addingRideMinutes(5))
    }

    @Test func reportsNoProgressWhenTheNextStationIsntPartOfTheRoute() throws {
        let progress = try RideFixture.route(departingIn: 10).stationProgress(nextStationId: unknownStationId)
        #expect(progress == (0, 0))
    }

    // From Android's RideLogicTest: the composed state route details shows every minute
    @Test func followsTheRideFromThePlatformToTheTransferAndTheDestination() throws {
        let now = try RideFixture.now()
        func status(_ minutes: Int) throws -> RideStatus {
            try RideFixture.route(departingIn: minutes).rideProgress(at: now, enabled: true).state.status
        }
        #expect(try status(10) == .waitForTrain)
        #expect(try status(-15) == .inTransit)
        let exchange = try RideFixture.route(departingIn: -35).rideProgress(at: now, enabled: true)
        #expect(exchange.state == RideState(status: .inExchange, delay: 0, nextStationId: 2))
        // The second leg leaves at minute 40
        #expect(exchange.minutesLeft == 5)
        // The second leg left at minute 40; station 2 stays next for a minute of grace
        let onward = try RideFixture.route(departingIn: -40).rideProgress(at: now.addingTimeInterval(30), enabled: true)
        #expect(onward.state.status == .inTransit && onward.state.nextStationId == 2)
        #expect(try status(-61) == .arrived)
    }

    // RN passes `enabled: isRideOnThisRoute`: another route's details show no timeline, but still count down
    @Test func aDisabledTimelineKeepsTheCountdown() throws {
        let route = try RideFixture.route(departingIn: -15)
        let now = try RideFixture.now()
        let enabled = route.rideProgress(at: now, enabled: true)
        let disabled = route.rideProgress(at: now, enabled: false)
        #expect(!enabled.stations.isEmpty)
        #expect(disabled.stations.isEmpty)
        #expect(disabled.state == enabled.state)
        #expect(disabled.minutesLeft != nil)
        #expect(disabled.minutesLeft == enabled.minutesLeft)
    }

    // apps/api pushes getOff a minute before the incoming leg reaches the change station, with that leg's arrival delay
    @Test func getOffAtAChangeCountsDownToTheIncomingTrain() throws {
        let route = try RideFixture.route(departingIn: -29)
        // Station 2 is where the second leg starts too, which train(atStation:) finds
        #expect(route.train(atStation: 2)?.trainNumber == 200)
        #expect(route.alightingTrain(atStation: 2)?.trainNumber == 100)
        let interval = try #require(route.getOffInterval(nextStationId: 2, delay: 3))
        #expect(interval.start == route.trains[0].departureTime.addingRideMinutes(3))
        #expect(interval.end == route.trains[0].arrivalTime.addingRideMinutes(3))
    }

    @Test func getOffAtTheDestinationCountsDownToItsArrival() throws {
        let route = try RideFixture.route(departingIn: -59)
        let interval = try #require(route.getOffInterval(nextStationId: 3, delay: 0))
        #expect(interval.end == route.trains[1].arrivalTime)
        #expect(route.getOffInterval(nextStationId: 20, delay: 0) == nil)
    }

    // ActivityUtils.swift's getStatusStartDate
    @Test func waitingStartsWhenTheActivityStarted() throws {
        let route = try RideFixture.route(departingIn: 10)
        let now = try RideFixture.now()
        let start = now.addingRideMinutes(-60)
        let waiting = RideState(status: .waitForTrain, delay: 0, nextStationId: 1)
        #expect(route.statusStartDate(waiting, activityStartDate: start, now: now) == start)
    }

    // Change at 4: the incoming train arrives 10:20 + 1, the onward one leaves 10:25 + 10
    @Test func anExchangeRunsFromTheIncomingArrivalForecastToTheOnwardDepartureForecast() throws {
        let t0 = try RideFixture.date("2026-12-09T10:00:00")
        let at = { (minute: Int) in t0.addingRideMinutes(minute) }
        let route = RideFixture.route([
            RideFixture.train(1, 1, 4, departure: at(0), arrival: at(20), forecasts: [1: 0, 4: 1]),
            RideFixture.train(4, 4, 7, departure: at(25), arrival: at(40), forecasts: [4: 10, 7: 0]),
        ])
        let now = at(22)
        let state = route.rideProgress(at: now, enabled: true).state
        #expect(state == RideState(status: .inExchange, delay: 10, nextStationId: 4))
        #expect(route.statusStartDate(state, activityStartDate: at(-30), now: now) == at(21))
        #expect(route.statusEndDate(state, now: now) == at(35))
    }
}
