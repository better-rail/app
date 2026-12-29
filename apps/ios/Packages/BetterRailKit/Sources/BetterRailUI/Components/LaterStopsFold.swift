import SwiftUI

/// Follow the fold without redrawing the timeline on every scroll (Android: `LaterStopsFold`).
@MainActor
public final class LaterStopsFold {
    public var geometry: ScrollGeometry?
    public var toggleTop: CGFloat = 0

    private var progress: CGFloat = 0
    private var motion: (from: CGFloat, to: CGFloat, start: CGFloat, end: CGFloat)?

    public init() {}

    /// A second tap can reverse the fold from its current position.
    public func begin(opening: Bool) {
        motion = nil
        guard let geometry else { return }
        let offset = geometry.contentOffset.y + geometry.contentInsets.top
        let viewport = geometry.containerSize.height
        // Move a low toggle up on opening. On closing, keep the current offset wherever it still fits.
        guard !opening || toggleTop > viewport * 0.6 else { return }
        let target = opening ? offset + toggleTop - viewport * 0.42 : offset
        motion = (offset, target, progress, opening ? 1 : 0)
    }

    /// SwiftUI reports the final layout size while the fold animates. Clamp the destination once the
    /// new size is available so the scroll and the rows move together from the first frame.
    public func offset(at progress: CGFloat) -> CGFloat? {
        self.progress = progress
        guard let geometry, let motion, motion.start != motion.end else { return nil }
        if progress == motion.end { self.motion = nil }
        // The scroll view's container already excludes the bottom bar's safeAreaInset.
        let limit = max(0, geometry.contentSize.height - geometry.containerSize.height)
        let target = min(motion.to, limit)
        guard target != motion.from else { return nil }
        let fraction = (progress - motion.start) / (motion.end - motion.start)
        return motion.from + (target - motion.from) * min(max(fraction, 0), 1)
    }

    public func interrupt() { motion = nil }
}
