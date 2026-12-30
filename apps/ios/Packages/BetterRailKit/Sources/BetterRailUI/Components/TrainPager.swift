import SwiftUI

/// The train viewer's position, counted from the front. Each car in the overview observes only its own highlight.
@MainActor @Observable
public final class TrainPager {
    @MainActor @Observable
    public final class Highlight {
        public fileprivate(set) var fraction: CGFloat = 0
    }

    public let initial: Int
    public let highlights: [Highlight]
    /// 1.5 is halfway between the second and third cars. The scroll view can bounce past either end.
    public private(set) var page: CGFloat
    /// The car to return to the station row, even when closing mid-swipe. Stored so that its observers only hear of a new
    /// car, not of every frame.
    public private(set) var current: Int

    public init(initial: Int, count: Int) {
        self.initial = initial
        page = CGFloat(initial)
        current = initial
        highlights = (0..<count).map { _ in Highlight() }
        highlights[initial].fraction = 1
    }

    public func move(to page: CGFloat) {
        self.page = page
        let nearest = Int(min(max(page, 0), CGFloat(highlights.count - 1)).rounded())
        if nearest != current { current = nearest }
        for (index, highlight) in highlights.enumerated() {
            highlight.fraction = max(1 - abs(page - CGFloat(index)), 0)
        }
    }
}
