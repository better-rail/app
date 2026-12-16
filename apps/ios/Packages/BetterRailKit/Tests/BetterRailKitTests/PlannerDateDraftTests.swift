import Foundation
import Testing

@testable import BetterRailKit

struct PlannerDateDraftTests {
    private let now = Date(timeIntervalSinceReferenceDate: 0)

    @Test func untouchedWheelPreservesNowAndFuturePlans() {
        for date in [now, now.addingTimeInterval(3600)] {
            var draft = PlannerDateDraft(date)
            #expect(draft.selection == date)
            #expect(draft.commit(now: now.addingTimeInterval(60)) == nil)
        }
    }

    @Test func dismissalAfterConfirmationDoesNotRepeatTheSearch() {
        var draft = PlannerDateDraft(now)
        let later = now.addingTimeInterval(900)
        draft.selection = later
        #expect(draft.commit(now: now) == later)
        #expect(draft.commit(now: now) == nil)
    }

    @Test func timeThatPassedWhileThePickerWasOpenBecomesNow() {
        var draft = PlannerDateDraft(now)
        draft.selection = now.addingTimeInterval(900)
        let closingTime = now.addingTimeInterval(901)
        #expect(draft.commit(now: closingTime) == closingTime)
        #expect(draft.commit(now: closingTime.addingTimeInterval(1)) == nil)
    }
}
