import SwiftUI

/// How much of the screen a sheet covers right now, frame by frame: under the finger, and on its way to rest after it.
/// SwiftUI tells of a detent only once it is chosen, and of the sheet's frame only where it will end up.
@MainActor
@Observable
final class SheetTracker {
    /// From the screen's bottom to the sheet's top; 0 until the sheet is up
    fileprivate(set) var covered: CGFloat = 0
    /// The same where the sheet last came to rest
    fileprivate(set) var resting: CGFloat = 0
    /// It has come up all the way to where it opens
    fileprivate(set) var isUp = false
    /// A station's card over it is, or last was, drawn up over the whole screen
    var isCardUp = false
    /// That card's own, while it is there
    var card: SheetTracker?
}

extension View {
    /// Put on what a sheet holds
    func tracksSheet(_ tracker: SheetTracker) -> some View {
        background { SheetTrackerView(tracker: tracker).ignoresSafeArea().accessibilityHidden(true) }
    }
}

private struct SheetTrackerView: UIViewRepresentable {
    let tracker: SheetTracker

    func makeUIView(context: Context) -> TrackingView { TrackingView(tracker: tracker) }
    func updateUIView(_ view: TrackingView, context: Context) {}
    static func dismantleUIView(_ view: TrackingView, coordinator: ()) { view.stop() }

    /// Reads where the screen shows the sheet, as animations are drawn, on every frame while it moves
    final class TrackingView: UIView {
        private let tracker: SheetTracker
        private var link: CADisplayLink?
        private var stillFrames = 0

        init(tracker: SheetTracker) {
            self.tracker = tracker
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        /// The sheet is laid out again as it is dragged and when it is let go: that starts the reading
        override func layoutSubviews() {
            super.layoutSubviews()
            start()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { stop() } else { start() }
        }

        private func start() {
            stillFrames = 0
            guard link == nil, window != nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(read))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func read() {
            guard let window else { return stop() }
            let shown = layer.presentation() ?? layer
            let top = shown.convert(shown.bounds, to: window.layer.presentation() ?? window.layer).minY
            let covered = max(0, window.bounds.height - top)
            if abs(covered - tracker.covered) > 0.25 {
                // A finger may take it down before it was at rest
                if covered < tracker.covered { tracker.isUp = true }
                tracker.covered = covered
                stillFrames = 0
            } else {
                stillFrames += 1
                // A finger may hold it still; it is laid out again when that moves on
                if stillFrames > 20 {
                    if covered > 0 { tracker.isUp = true }
                    tracker.resting = covered
                    stop()
                }
            }
        }
    }
}
