import SwiftUI
import UIKit

/// Reports a touch that moves further than a tap may, and its end. It never recognizes, so it blocks nothing.
struct TouchDragObserver: UIGestureRecognizerRepresentable {
    var onChange: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> TouchDragRecognizer {
        let recognizer = TouchDragRecognizer()
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        recognizer.onChange = onChange
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: TouchDragRecognizer, context: Context) {
        recognizer.onChange = onChange
    }
}

final class TouchDragRecognizer: UIGestureRecognizer {
    /// How far a scroll view lets a finger move before it scrolls
    private static let slop: CGFloat = 10

    var onChange: (Bool) -> Void = { _ in }
    private var touch: UITouch?
    private var start = CGPoint.zero
    private var isDragged = false
    private var touchCount = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, let first = touches.first else { return }
        touch = first
        touchCount += 1
        // In the window: the row may move along with the finger
        start = first.location(in: nil)
        isDragged = false
        // Always said: a recognizer this one replaced may have left the row dragged
        onChange(false)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch, touches.contains(touch) { follow(touch) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        follow(touch)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch, touches.contains(touch) { state = .failed }
    }

    override func reset() {
        touch = nil
        guard isDragged else { return }
        // Once the button has handled the same lift; VoiceOver's next activation comes without a touch to clear it
        let ended = touchCount
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            guard touchCount == ended else { return }
            isDragged = false
            onChange(false)
        }
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    private func follow(_ touch: UITouch) {
        let place = touch.location(in: nil)
        guard !isDragged, hypot(place.x - start.x, place.y - start.y) > Self.slop else { return }
        isDragged = true
        onChange(true)
    }
}
