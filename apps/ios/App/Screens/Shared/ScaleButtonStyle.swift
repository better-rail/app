import SwiftUI
import UIKit

/// RN's `TouchableScale` (`activeScale`, `friction`, tension 150): the label springs smaller on touch-down and back on
/// release. A Button's `isPressed` arrives late inside a scroll view, so the press comes from a UIKit touch observer;
/// the Button still owns the tap, so scrolls, flings and VoiceOver behave as before.
struct ScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    var friction: Double = 9

    func makeBody(configuration: Configuration) -> some View {
        PressScale(label: configuration.label, scale: scale, friction: friction)
    }

    /// RN `Animated.spring`'s origami conversion of tension and friction
    static func spring(tension: Double = 150, friction: Double) -> Animation {
        .interpolatingSpring(mass: 1, stiffness: (tension - 30) * 3.62 + 194, damping: (friction - 8) * 3 + 25)
    }
}

private struct PressScale<Label: View>: View {
    let label: Label
    let scale: CGFloat
    let friction: Double

    @Environment(\.isEnabled) private var isEnabled
    @State private var isPressed = false

    var body: some View {
        let pressed = isEnabled && isPressed
        label
            .animation(ScaleButtonStyle.spring(friction: friction)) { $0.scaleEffect(pressed ? scale : 1) }
            .gesture(TouchDownObserver { isPressed = $0 })
    }
}

/// Reports a touch at once and its release, held at least 130ms (RN Pressability's minimum press). An enclosing
/// scroll view's drag releases it, as RN's scroll view takes the responder. It never recognizes, so it blocks nothing.
private struct TouchDownObserver: UIGestureRecognizerRepresentable {
    var onChange: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> TouchDownRecognizer {
        let recognizer = TouchDownRecognizer()
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesEnded = false
        recognizer.onChange = onChange
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: TouchDownRecognizer, context: Context) {
        recognizer.onChange = onChange
    }
}

private final class TouchDownRecognizer: UIGestureRecognizer {
    var onChange: (Bool) -> Void = { _ in }
    private var touch: UITouch?
    private var pressedAt: Date?
    private var press = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, let first = touches.first else { return }
        touch = first
        press += 1
        pressedAt = .now
        onChange(true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        let scrolling = touch.gestureRecognizers?.contains { other in
            other.view is UIScrollView && other is UIPanGestureRecognizer
                && (other.state == .began || other.state == .changed)
        }
        if scrolling == true { finish() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch, touches.contains(touch) { finish() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch, touches.contains(touch) { finish() }
    }

    override func reset() {
        release()
        touch = nil
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    private func finish() {
        release()
        state = .failed
    }

    private func release() {
        guard let pressedAt else { return }
        self.pressedAt = nil
        let remaining = 0.13 - Date.now.timeIntervalSince(pressedAt)
        guard remaining > 0 else { return onChange(false) }
        let press = press
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard let self, self.press == press, self.pressedAt == nil else { return }
            self.onChange(false)
        }
    }
}
