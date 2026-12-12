import Foundation
import Testing

@testable import BetterRailKit

private let minute: TimeInterval = 60

/// `buildRoute` from `test/fixtures/ride-route.ts`: train 100 from 1 to 2, then train 200 from 2 to 3.
/// `departureOffset` is from `now`; negative for a route in progress.
private func buildRoute(_ departureOffset: TimeInterval, now: Date) -> RouteItem {
    let departure = now.addingTimeInterval(departureOffset)
    func train(_ number: Int, from origin: Int, to destination: Int, departs: TimeInterval, arrives: TimeInterval) -> Train {
        Train(
            trainNumber: number, originStationId: origin, destinationStationId: destination,
            departureTime: departure.addingTimeInterval(departs * minute), departureTimeString: "",
            arrivalTime: departure.addingTimeInterval(arrives * minute), arrivalTimeString: "", originPlatform: 1,
            destinationPlatform: 1
        )
    }
    let trains = [train(100, from: 1, to: 2, departs: 0, arrives: 30), train(200, from: 2, to: 3, departs: 40, arrives: 60)]
    return RouteItem(
        departureTime: trains[0].departureTime, departureTimeString: "", arrivalTime: trains[1].arrivalTime,
        arrivalTimeString: "", trains: trains
    )
}

struct ArrivalAlarmHelpersTests {
    let now = Date(timeIntervalSince1970: 1_797_140_000)

    @Test func ringsTheLeadTimeBeforeEachStopsDelayedArrival() {
        var route = buildRoute(10 * minute, now: now)
        route.trains[1].delay = 3

        #expect(ArrivalAlarmHelpers.fireDate(route: route, train: 0, leadMinutes: 5) == route.trains[0].arrivalTime - 5 * minute)
        #expect(ArrivalAlarmHelpers.fireDate(route: route, train: 1, leadMinutes: 5) == route.trains[1].arrivalTime - 2 * minute)
    }

    @Test func ringsAsTheTrainDepartsWhenTheRideOnItIsShorterThanTheLeadTime() {
        let route = buildRoute(10 * minute, now: now)

        #expect(ArrivalAlarmHelpers.fireDate(route: route, train: 1, leadMinutes: 30) == route.trains[1].departureTime)
    }

    @Test func defaultsToTheNextStopTheRiderGetsOff() {
        // On the first train
        #expect(ArrivalAlarmHelpers.stops(route: buildRoute(-10 * minute, now: now), chosen: nil, now: now) == [0])
        // On the second train
        #expect(ArrivalAlarmHelpers.stops(route: buildRoute(-35 * minute, now: now), chosen: nil, now: now) == [1])
        // Arrived
        #expect(ArrivalAlarmHelpers.stops(route: buildRoute(-120 * minute, now: now), chosen: nil, now: now) == [])
        #expect(ArrivalAlarmHelpers.nextStopTrain(route: buildRoute(-120 * minute, now: now), now: now) == nil)
    }

    @Test func keepsTheRidersChoiceWhileItHasAStopAhead() {
        #expect(ArrivalAlarmHelpers.stops(route: buildRoute(-10 * minute, now: now), chosen: [0, 1], now: now) == [0, 1])
        #expect(ArrivalAlarmHelpers.stops(route: buildRoute(-35 * minute, now: now), chosen: [0, 1], now: now) == [1])
        // Only the passed transfer was chosen
        #expect(ArrivalAlarmHelpers.stops(route: buildRoute(-35 * minute, now: now), chosen: [0], now: now) == [1])
    }

    @Test func followsTheDelayWhenTellingAPassedStop() {
        var route = buildRoute(-35 * minute, now: now)
        route.trains[0].delay = 10

        #expect(ArrivalAlarmHelpers.nextStopTrain(route: route, now: now) == 0)
    }

    @Test func checksAndUnchecksStopsButNeverTheLastOne() {
        #expect(ArrivalAlarmHelpers.toggle([1], train: 0) == [0, 1])
        #expect(ArrivalAlarmHelpers.toggle([0, 1], train: 1) == [0])
        #expect(ArrivalAlarmHelpers.toggle([0], train: 0) == nil)
    }

    @Test func showsTheStopThatRingsNext() {
        let stops = [
            ArrivalAlarm.Stop(train: 0, fireDate: now - minute), ArrivalAlarm.Stop(train: 1, fireDate: now + 20 * minute),
        ]

        #expect(ArrivalAlarmHelpers.nextStop(stops, now: now) == stops[1])
        #expect(ArrivalAlarmHelpers.nextStop(stops, now: now + 30 * minute) == stops[1])
    }

    @Test func offersEveryStopButLocksTheDoneAndTheLastPendingOne() {
        typealias Option = ArrivalAlarmHelpers.StopOption
        let onFirst = buildRoute(-10 * minute, now: now)
        // Only the next stop is checked, and it's the only one left to ring
        #expect(
            ArrivalAlarmHelpers.stopOptions(route: onFirst, chosen: nil, rang: [], now: now)
                == [Option(train: 0, checked: true, disabled: true), Option(train: 1, checked: false, disabled: false)])
        // Both checked: either can be unchecked, unless the other already rang
        #expect(
            ArrivalAlarmHelpers.stopOptions(route: onFirst, chosen: [0, 1], rang: [], now: now).map(\.disabled)
                == [false, false])
        #expect(
            ArrivalAlarmHelpers.stopOptions(route: onFirst, chosen: [0, 1], rang: [0], now: now).map(\.disabled)
                == [true, true])
        // The transfer is behind the rider
        #expect(
            ArrivalAlarmHelpers.stopOptions(route: buildRoute(-35 * minute, now: now), chosen: nil, rang: [], now: now)
                .map(\.disabled) == [true, true])
        // Arrived, or no transfer
        let arrived = ArrivalAlarmHelpers.stopOptions(
            route: buildRoute(-120 * minute, now: now), chosen: nil, rang: [], now: now)
        #expect(arrived.map(\.disabled) == [true, true])
        var direct = onFirst
        direct.trains.removeLast()
        #expect(ArrivalAlarmHelpers.stopOptions(route: direct, chosen: nil, rang: [], now: now).isEmpty)
    }
}
