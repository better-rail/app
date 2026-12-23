import Foundation
import Testing

@testable import BetterRailKit

/// The Android app's are `TrainRunTest`
struct TrainRunTests {
    private func train(_ origin: Int, _ destination: Int, run: [Int]) -> Train {
        RideFixture.train(1, origin, destination, run: RideFixture.run(run))
    }

    @Test func splitsTheRunAroundTheJourney() {
        let outside = train(3, 5, run: [1, 2, 3, 4, 5, 6]).stationsOutsideJourney
        #expect(outside.before.map(\.stationId) == [1, 2])
        #expect(outside.after.map(\.stationId) == [6])
    }

    @Test func aRunWithoutTheJourneyHasNothingOutside() {
        for run in [[], [1, 2, 3], [5, 4, 3]] {
            let outside = train(3, 5, run: run).stationsOutsideJourney
            #expect(outside.before.isEmpty && outside.after.isEmpty)
        }
    }
}
