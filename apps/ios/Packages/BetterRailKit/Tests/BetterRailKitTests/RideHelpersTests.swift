import Foundation
import Testing

@testable import BetterRailKit

/// `ride-helpers.test.ts` and `is-ride-over.test.ts`
struct RideHelpersTests {
    @Test func findsTheTrainAStopStationBelongsTo() throws {
        let route = try RideFixture.route(departingIn: 10)
        #expect(route.train(atStation: 11)?.trainNumber == 100)
        #expect(route.train(atStation: 20)?.trainNumber == 200)
        #expect(route.train(atStation: 999) == nil)
    }

    @Test func hasNoPreviousTrainForTheFirstLegAndTheFirstLegForTheSecond() throws {
        let route = try RideFixture.route(departingIn: 10)
        #expect(route.previousTrain(atStation: 10) == nil)
        #expect(route.previousTrain(atStation: 20)?.trainNumber == 100)
        #expect(route.previousTrain(atStation: 999) == nil)
    }

    @Test func fallsBackToTheFinalDestinationOnceTheRouteIsOver() throws {
        #expect(try RideFixture.route(departingIn: -120).closestStation(at: RideFixture.now()) == 3)
    }

    @Test func tracksTheClosestStationAsTheRideAdvances() throws {
        let now = try RideFixture.now()
        #expect(try RideFixture.route(departingIn: 10).closestStation(at: now) == 1)
        // 15 minutes in: past station 10, before station 11
        #expect(try RideFixture.route(departingIn: -15).closestStation(at: now) == 11)
    }

    @Test func reportsLoadingWhenTheTrainIsMissing() throws {
        let route = try RideFixture.route(departingIn: 10)
        let now = try RideFixture.now()
        #expect(route.rideStatus(train: nil, nextStationId: 999, now: now) == .loading)
        #expect(route.rideStatus(train: route.train(atStation: 999), nextStationId: 999, now: now) == .loading)
    }

    @Test func waitsForTheTrainBeforeItDepartsFromTheRouteOrigin() throws {
        let route = try RideFixture.route(departingIn: 10)
        #expect(route.rideStatus(train: route.trains[0], nextStationId: 1, now: try RideFixture.now()) == .waitForTrain)
    }

    @Test func isInTransitWhileHeadingTowardsAnIntermediateStop() throws {
        let route = try RideFixture.route(departingIn: -15)
        #expect(route.rideStatus(train: route.trains[0], nextStationId: 11, now: try RideFixture.now()) == .inTransit)
    }

    @Test func reportsInExchangeFromTheMomentTheExchangeStationIsNext() throws {
        // Keyed off the next train's future departure, not off the current leg having arrived
        let route = try RideFixture.route(departingIn: -15)
        #expect(route.rideStatus(train: route.trains[0], nextStationId: 2, now: try RideFixture.now()) == .inExchange)
    }

    @Test func isInExchangeOnceTheFirstLegArrivedAndTheSecondHasntDeparted() throws {
        // 35 minutes in: the first leg arrived at minute 30, the second departs at minute 40
        let route = try RideFixture.route(departingIn: -35)
        let now = try RideFixture.now()
        #expect(route.rideStatus(train: route.trains[0], nextStationId: 2, now: now) == .inExchange)
        // The second leg's origin is the exchange station, and the first leg has already arrived
        #expect(route.rideStatus(train: route.trains[1], nextStationId: 2, now: now) == .inExchange)
    }

    @Test func hasArrivedOnceTheFinalLegReachedItsDestination() throws {
        let route = try RideFixture.route(departingIn: -70)
        #expect(route.rideStatus(train: route.trains[1], nextStationId: 3, now: try RideFixture.now()) == .arrived)
    }

    @Test func theCurrentTrainFollowsTheLegsArrivals() throws {
        let now = try RideFixture.now()
        #expect(try RideFixture.route(departingIn: 10).currentTrainIndex(at: now) == 0)
        #expect(try RideFixture.route(departingIn: -15).currentTrainIndex(at: now) == 0)
        // The first leg arrived at minute 30, waiting for the second leg
        #expect(try RideFixture.route(departingIn: -35).currentTrainIndex(at: now) == 1)
        #expect(try RideFixture.route(departingIn: -70).currentTrainIndex(at: now) == 1)
    }

    @Test func theCurrentTrainAccountsForTheFirstLegsDelay() throws {
        // 35 minutes in, but the first leg is 10 minutes late and arrives at minute 40
        var route = try RideFixture.route(departingIn: -35)
        route.trains[0].delay = 10
        #expect(route.currentTrainIndex(at: try RideFixture.now()) == 0)
    }

    @Test func matchesTheActiveRideOnlyAgainstTheSameTrip() throws {
        let route = try RideFixture.route(departingIn: 10)
        var later = route
        later.departureTime = route.departureTime.addingTimeInterval(1)
        #expect(!RouteItem.isSameRoute(nil, route))
        #expect(RouteItem.isSameRoute(route, route))
        #expect(!RouteItem.isSameRoute(route, later))
    }

    @Test func matchesRoutesRidingTheRidesTrainsFromAnotherStation() throws {
        let ride = try RideFixture.route(departingIn: 10)
        // Boards the same train one stop later
        var laterBoarding = ride
        laterBoarding.trains[0].originStationId = 10
        laterBoarding.trains[0].departureTime = ride.trains[0].departureTime.addingRideMinutes(10)
        let firstLegOnly = RideFixture.route([ride.trains[0]])

        #expect(!RouteItem.isOnRideTrains(ride: nil, route: ride))
        #expect(RouteItem.isOnRideTrains(ride: ride, route: laterBoarding))
        #expect(!RouteItem.isOnRideTrains(ride: ride, route: firstLegOnly))
        #expect(!RouteItem.isOnRideTrains(ride: ride, route: try RideFixture.route(departingIn: 10 + 24 * 60)))
    }

    @Test func keepsTheRidersChosenTransferStationOnTheRidesRoute() throws {
        let route = try RideFixture.route(departingIn: 10)
        #expect([route].rideOnTrains(trainNumbers: [100, 200], viaStationId: 2)?.viaStationId == "2")
        #expect([route].rideOnTrains(trainNumbers: [100, 200]) == route)
        #expect([route].rideOnTrains(trainNumbers: [100, 300], viaStationId: 2) == nil)
    }

    // is-ride-over.test.ts
    @Test func aRideIsOverAnHourAfterItsDelayedArrival() throws {
        let arrival = try RideFixture.date("2026-11-12T09:00:00")
        func ride(delay: Int, forecasts: [Int: Double] = [:]) -> RouteItem {
            var route = RideFixture.route([
                RideFixture.train(arrival: arrival),
                RideFixture.train(0, 0, 3, arrival: arrival, forecasts: forecasts, delay: delay),
            ])
            route.arrivalTime = arrival
            return route
        }

        #expect(ride(delay: 0).isRideOver(at: arrival.addingRideMinutes(24 * 60)))
        // Just arrived: it may have run later than it last said
        #expect(!ride(delay: 0).isRideOver(at: arrival.addingRideMinutes(30)))
        let anHourAndAHalfLater = arrival.addingRideMinutes(90)
        #expect(ride(delay: 0).isRideOver(at: anHourAndAHalfLater))
        #expect(!ride(delay: 45).isRideOver(at: anHourAndAHalfLater))
        // The destination's own forecast counts over the train's delay
        #expect(!ride(delay: 0, forecasts: [3: 45]).isRideOver(at: anHourAndAHalfLater))
    }
}
