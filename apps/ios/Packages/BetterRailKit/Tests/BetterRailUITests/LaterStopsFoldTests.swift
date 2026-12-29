import BetterRailUI
import SwiftUI
import Testing

@MainActor @Test func scrollFollowsLaterStopsAsTheyCollapse() {
    let fold = LaterStopsFold()
    fold.geometry = ScrollGeometry(
        contentOffset: CGPoint(x: 0, y: 166), contentSize: CGSize(width: 400, height: 842),
        contentInsets: EdgeInsets(top: 0, leading: 0, bottom: 105, trailing: 0),
        containerSize: CGSize(width: 400, height: 550))
    _ = fold.offset(at: 1)
    fold.begin(opening: false)
    fold.geometry?.contentSize.height -= 264

    #expect(fold.offset(at: 0.5) == 97)
    #expect(fold.offset(at: 0) == 28)
}
