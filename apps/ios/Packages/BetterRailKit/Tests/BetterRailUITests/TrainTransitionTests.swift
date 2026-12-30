import BetterRailUI
import Testing

struct TrainTransitionTests {
    @Test func railAppearsWithTheCarsDuringOpening() {
        let opening = TrainTransition(progress: 0.7)
        let opacity = opening.railOpacity(isClosing: false)
        #expect(opacity == opening.details)
        #expect(opacity > 0 && opacity < 1)
        #expect(opening.railOpacity(isClosing: true) == 0)
    }

    @Test func railFadesAwayOnPullAndClose() {
        var motion = TrainTransition(progress: 1)
        #expect(motion.railOpacity(isClosing: false) == 1)
        motion.pull.height = 3
        #expect(motion.railOpacity(isClosing: false) == 0.5)
        motion.pull.height = 60
        #expect(motion.railOpacity(isClosing: false) == 0)
        motion.pull = .zero
        #expect(motion.railOpacity(isClosing: false) == 1)
        motion.progress = 0.95
        #expect(motion.railOpacity(isClosing: true) == 0)
        motion.progress = 0
        #expect(motion.railOpacity(isClosing: false) == 0)
    }

    @Test func backdropStaysClearPastTheRow() {
        let overshoot = TrainTransition(progress: -0.03)
        #expect(overshoot.backdrop == 0)
        #expect(overshoot.details == 0)
    }

    @Test func releaseUsesDistanceAndDirection() {
        #expect(!TrainTransition.shouldClose(distance: 60, velocity: 0))
        #expect(TrainTransition.shouldClose(distance: 60, velocity: 600))
        #expect(TrainTransition.shouldClose(distance: 130, velocity: 0))
        #expect(!TrainTransition.shouldClose(distance: 130, velocity: -500))
    }

    @Test func labelsFadeBeforeTheTripShowsThrough() {
        let drag = TrainTransition(progress: 1, pull: .init(width: 0, height: 80))
        #expect(drag.details == 0)
        #expect(drag.backdrop > 0.85)
    }

    @Test func longPullsKeepTheCarVisibleAndClosingNeverBrightensTheBackdrop() {
        let open = TrainTransition(progress: 1)
        #expect(open.details == 1)
        #expect(open.zoom == 1)
        let pulled = TrainTransition(progress: 1, pull: .init(width: 30, height: 120))
        #expect(pulled.zoom < open.zoom)
        #expect(pulled.backdrop < open.backdrop)
        let far = TrainTransition(progress: 1, pull: .init(width: 0, height: 800))
        #expect(far.zoom > 0)
        #expect(far.details == 0)
        for step in 0...10 {
            let closing = TrainTransition(progress: Double(step) / 10, pull: pulled.pull)
            #expect((0...pulled.backdrop).contains(closing.backdrop))
            #expect((0...pulled.details).contains(closing.details))
        }
    }
}
