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

    public init(initial: Int, count: Int) {
        self.initial = initial
        page = CGFloat(initial)
        highlights = (0..<count).map { _ in Highlight() }
        highlights[initial].fraction = 1
    }

    /// The car to return to the station row, even when closing mid-swipe.
    public var current: Int {
        Int(min(max(page, 0), CGFloat(highlights.count - 1)).rounded())
    }

    public func move(to page: CGFloat) {
        self.page = page
        for (index, highlight) in highlights.enumerated() {
            highlight.fraction = max(1 - abs(page - CGFloat(index)), 0)
        }
    }
}
