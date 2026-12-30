import SwiftUI

/// The row-to-viewer animation and the rider's pull in screen coordinates. Keep the pull on release so
/// closing interpolates from the last touch to the row, wherever the row is.
public struct TrainTransition: Animatable, Sendable {
    /// 0 on the row, 1 open
    public var progress: CGFloat
    public var pull: CGSize

    public init(progress: CGFloat = 0, pull: CGSize = .zero) {
        self.progress = progress
        self.pull = pull
    }

    public nonisolated var animatableData: AnimatablePair<CGFloat, CGSize.AnimatableData> {
        get { AnimatablePair(progress, pull.animatableData) }
        set {
            progress = newValue.first
            pull.animatableData = newValue.second
        }
    }

    private var pulled: CGFloat { min(max(pull.height / 200, 0), 1) }

    public var zoom: CGFloat { 1 - 0.14 * pulled }

    /// Bring the track in with the other cars, but hide it as soon as the train lifts away.
    public func railOpacity(isClosing: Bool) -> CGFloat {
        let lift = max(0, 1 - abs(pull.height) / 6)
        let visibility = isClosing ? max(0, 1 - (1 - progress) / 0.02) : details
        return min(lift, visibility)
    }

    /// The rest of the train comes in with the details, once the trip underneath has mostly faded.
    public var details: CGFloat {
        min(max((progress - 0.45) / 0.55, 0), 1) * max(1 - 2.5 * pulled, 0)
    }

    public var backdrop: CGFloat {
        let remaining = min(max(1 - progress / 0.68, 0), 1)
        // Fade the labels before the trip underneath becomes legible.
        return (1 - remaining * remaining) * (1 - 0.8 * pulled * pulled)
    }

    /// A short flick can finish a pull. Pulling back up can cancel one that crossed the threshold.
    public static func shouldClose(distance: CGFloat, velocity: CGFloat) -> Bool {
        distance > 0 && distance + velocity * 0.15 > 110
    }
}
