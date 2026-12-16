import SwiftUI

/// `use-station-swap.ts`: the two station cards trading places. Each card keeps its station and moves by transform, so
/// a swap never redraws a photo. `isFlipped` says the upper card now holds the destination.
struct StationSwap {
    private(set) var isFlipped = false
    /// 0: the upper card holds the origin; 1: the cards have traded places
    private(set) var progress: CGFloat = 0

    /// A spring lands softly and keeps its speed when a second tap reverses it mid-glide
    static let spring = Animation.interpolatingSpring(mass: 1, stiffness: 210, damping: 26)

    /// Trades the cards' places; animate it with `spring`
    mutating func swap() {
        isFlipped.toggle()
        progress = isFlipped ? 1 : 0
    }

    /// Which station the card in `slot` holds
    func holdsOrigin(upper: Bool) -> Bool { upper != isFlipped }
}

/// Where a card sits `progress` of the way through the glide; the scale follows a sine arc, so it eases in and out.
nonisolated struct GlideEffect: ViewModifier, Animatable {
    var progress: CGFloat
    let distance: CGFloat
    let direction: CGFloat
    let midScale: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let arc = sin(.pi * min(max(progress, 0), 1))
        content
            .scaleEffect(1 + (midScale - 1) * arc)
            .offset(y: progress * direction * distance)
    }
}
