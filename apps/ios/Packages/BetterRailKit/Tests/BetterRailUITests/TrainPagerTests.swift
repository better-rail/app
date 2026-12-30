import BetterRailUI
import Observation
import Testing

@MainActor
struct TrainPagerTests {
    @Test func onlyTheCarsInViewChangeDuringASwipe() {
        let pager = TrainPager(initial: 1, count: 5)
        #expect(pager.highlights.map(\.fraction) == [0, 1, 0, 0, 0])
        withObservationTracking {
            _ = pager.highlights[0].fraction
        } onChange: {
            Issue.record("An offscreen car was invalidated")
        }

        pager.move(to: 1.25)
        #expect(pager.current == 1)
        #expect(pager.highlights.map(\.fraction) == [0, 0.75, 0.25, 0, 0])
        pager.move(to: 1.5)
        #expect(pager.current == 2)

        // A tap on the overview can skip straight to another car, e.g. with Reduce Motion.
        pager.move(to: 4)
        #expect(pager.current == 4)
        #expect(pager.highlights.map(\.fraction) == [0, 0, 0, 0, 1])
    }

    @Test func theCurrentCarIsNotInvalidatedUntilTheNextOneTakesOver() {
        let pager = TrainPager(initial: 0, count: 3)
        withObservationTracking {
            _ = pager.current
        } onChange: {
            Issue.record("The current car was invalidated on the way")
        }
        for page in [-0.3, 0.1, 0.3, 0.49] { pager.move(to: page) }
        #expect(pager.current == 0)
    }

    @Test func closingDuringBounceReturnsTheEndCar() {
        let pager = TrainPager(initial: 0, count: 3)
        pager.move(to: -0.75)
        #expect(pager.current == 0)
        #expect(pager.highlights.map(\.fraction) == [0.25, 0, 0])
        pager.move(to: 2.75)
        #expect(pager.current == 2)
        #expect(pager.highlights.map(\.fraction) == [0, 0, 0.25])
    }
}
