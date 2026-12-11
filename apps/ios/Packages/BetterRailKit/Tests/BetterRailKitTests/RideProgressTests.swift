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
        #expect(try RideFixture.route(departingIn: 10).rideProgress(at: now).state.status == .waitForTrain)
        #expect(try RideFixture.route(departingIn: -15).rideProgress(at: now).state.status == .inTransit)
        let exchange = try RideFixture.route(departingIn: -35).rideProgress(at: now)
        #expect(exchange.state == RideState(status: .inExchange, delay: 0, nextStationId: 2))
        // The second leg leaves at minute 40
        #expect(exchange.minutesLeft == 5)
        #expect(try RideFixture.route(departingIn: -61).rideProgress(at: now).state.status == .arrived)
    }

    // ActivityUtils.swift's getStatusStartDate: an exchange starts when the incoming train arrives
    @Test func anExchangeStartsOnTheIncomingTrainsArrival() throws {
        let route = try RideFixture.route(departingIn: -35)
        let now = try RideFixture.now()
        let start = now.addingRideMinutes(-60)
        let exchange = RideState(status: .inExchange, delay: 2, nextStationId: 2)
        #expect(
            route.statusStartDate(exchange, activityStartDate: start, now: now)
                == route.trains[0].arrivalTime.addingRideMinutes(2))
        let waiting = RideState(status: .waitForTrain, delay: 0, nextStationId: 1)
        #expect(route.statusStartDate(waiting, activityStartDate: start, now: now) == start)
    }
}
