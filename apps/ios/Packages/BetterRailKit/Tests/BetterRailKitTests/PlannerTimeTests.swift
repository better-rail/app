import Foundation
import Testing

@testable import BetterRailKit

/// `PlannerAnchorTest.kt`, and a picked time that comes while the app is open
struct PlannerTimeTests {
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    private func minutes(_ count: Double) -> Date { start.addingTimeInterval(count * 60) }

    @Test func nowMovesWithTheClockNotWithTheAppsStart() {
        var time = PlannerTime(now: start)
        time.refresh(now: minutes(45), maxAge: PlannerTime.searchAge)
        #expect(time.date == minutes(45))
        #expect(time.picked == nil)
    }

    @Test func aRecentNowIsKeptSoTheListFindsTheSearchRunAheadOfIt() {
        var time = PlannerTime(now: start)
        time.refresh(now: minutes(3), maxAge: PlannerTime.searchAge)
        #expect(time.date == start)
        time.refresh(now: minutes(5), maxAge: PlannerTime.searchAge)
        #expect(time.date == minutes(5))
    }

    @Test func aClockSetBackMovesNowBackWithIt() {
        var time = PlannerTime(now: start)
        time.refresh(now: minutes(-60), maxAge: PlannerTime.searchAge)
        #expect(time.date == minutes(-60))
    }

    @Test func aPickedTimeStaysWhileItIsAhead() {
        var time = PlannerTime(now: start)
        time.pick(minutes(60), now: start)
        time.refresh(now: minutes(30), maxAge: PlannerTime.openAge)
        #expect(time.date == minutes(60))
        #expect(time.picked == minutes(60))
    }

    @Test func aPickedTimeThatHasComeIsNowAsItsLabelSays() {
        var time = PlannerTime(now: start)
        time.pick(minutes(60), now: start)
        // The label turns to "Now" at the same moment
        #expect(RelativeDateFormat.plannerLabel(time.date, now: minutes(58), language: .english) != nil)
        time.refresh(now: minutes(58), maxAge: PlannerTime.openAge)
        #expect(time.picked == minutes(60))
        #expect(RelativeDateFormat.plannerLabel(time.date, now: minutes(58.5), language: .english) == nil)
        time.refresh(now: minutes(58.5), maxAge: PlannerTime.openAge)
        #expect(time.picked == nil)
        time.refresh(now: minutes(90), maxAge: PlannerTime.openAge)
        #expect(time.date == minutes(90))
    }

    @Test func pickingNowOrAPastTimeIsNow() {
        var time = PlannerTime(now: start)
        time.pick(minutes(60), now: start)
        time.pick(minutes(5), now: minutes(10))
        #expect(time.picked == nil)
        #expect(time.date == minutes(10))
    }
}
