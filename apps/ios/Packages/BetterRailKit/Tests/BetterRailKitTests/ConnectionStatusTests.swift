import Foundation
import Testing

@testable import BetterRailKit

/// `connection-status.test.ts`. Change at station 4: the first train runs 1 -> 2 -> 3 -> 4; the connecting train runs
/// 9 -> 4 -> 5 -> 6.
struct ConnectionStatusTests {
    private let departure: Date
    private let beforeDeparture: Date
    private let afterDeparture: Date

    init() throws {
        departure = try RideFixture.date("2026-11-17T16:18:00")
        beforeDeparture = departure.addingRideMinutes(-1)
        afterDeparture = departure.addingRideMinutes(2)
    }

    private func train(_ origin: Int, _ run: [Int], current: Int? = nil, next: Int? = nil) -> Train {
        RideFixture.train(
            0, origin, departure: departure, run: RideFixture.run(run),
            position: TrainPosition(calcDiffMinutes: 0, currentLastStation: current, nextStation: next)
        )
    }

    private func firstAt(_ current: Int, next: Int = 0) -> Train {
        train(1, [1, 2, 3, 4], current: current, next: next)
    }
    private func secondAt(_ current: Int, next: Int = 0) -> Train {
        train(4, [9, 4, 5, 6], current: current, next: next)
    }

    private func status(_ first: Train, _ second: Train, _ now: Date) -> ConnectionStatus {
        ConnectionStatus(first: first, second: second, now: now)
    }

    @Test func theConnectingTrainIsStillThereOnceItsDepartureTimePassed() {
        #expect(status(firstAt(3, next: 4), secondAt(4), afterDeparture) == .stillAtStation)
    }

    @Test func saysNothingWhileTheConnectingTrainStandsThereBeforeItsDepartureTime() {
        #expect(status(firstAt(2, next: 3), secondAt(4), beforeDeparture) == .unknown)
    }

    @Test func theConnectingTrainLeftWhenHeadingToTheNextStationOrPastIt() {
        #expect(status(firstAt(3, next: 4), secondAt(4, next: 5), afterDeparture) == .left)
        #expect(status(firstAt(3, next: 4), secondAt(5), afterDeparture) == .left)
    }

    @Test func saysNothingWhileTheConnectingTrainHasntReachedTheChangeStation() {
        #expect(status(firstAt(3, next: 4), secondAt(9, next: 4), afterDeparture) == .unknown)
    }

    @Test func saysNothingOnceTheFirstTrainIsAtTheChangeStation() {
        // The rider may well be on the connecting train by the time it leaves
        #expect(status(firstAt(4), secondAt(4, next: 5), afterDeparture) == .unknown)
        #expect(status(firstAt(4), secondAt(4), afterDeparture) == .unknown)
    }

    @Test func saysNothingWithoutLivePositions() {
        var noPosition = firstAt(3)
        noPosition.trainPosition = TrainPosition(calcDiffMinutes: 0)
        #expect(status(noPosition, secondAt(4), afterDeparture) == .unknown)
        var secondWithout = secondAt(4)
        secondWithout.trainPosition = TrainPosition(calcDiffMinutes: 0)
        #expect(status(firstAt(3, next: 4), secondWithout, afterDeparture) == .unknown)
    }

    @Test func saysNothingWhenTheConnectingTrainsNextStationIsMissing() {
        #expect(status(firstAt(3, next: 4), train(4, [9, 4, 5, 6], current: 4), afterDeparture) == .unknown)
    }

    @Test func saysNothingWhenAPositionIsntOnTheTrainsRun() {
        #expect(status(firstAt(3, next: 4), secondAt(42), afterDeparture) == .unknown)
        #expect(status(firstAt(42), secondAt(4, next: 5), afterDeparture) == .unknown)
    }
}
