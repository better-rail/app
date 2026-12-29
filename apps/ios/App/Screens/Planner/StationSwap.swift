import SwiftUI

/// `use-station-swap.ts`: the two station cards trading places. Each card keeps its station and moves by transform, so
/// a swap never redraws a photo. `isFlipped` says the upper card now holds the destination.
struct StationSwap {
    private(set) var isFlipped = false
    /// 0: the upper card holds the origin; 1: the cards have traded places
    var progress: CGFloat { isFlipped ? 1 : 0 }

    /// A spring lands softly and keeps its speed when a second tap reverses it mid-glide
    static let spring = Animation.spring(Spring(stiffness: 100, damping: 20))

    /// Trades the cards' places; animate it with `spring`
    mutating func swap() {
        isFlipped.toggle()
    }

    /// Which station the card in `slot` holds
    func holdsOrigin(upper: Bool) -> Bool { upper != isFlipped }
}

/// Apply the glide as one transform so SwiftUI doesn't reevaluate a modifier body on every frame.
nonisolated struct GlideEffect: GeometryEffect {
    var progress: CGFloat
    let distance: CGFloat
    let direction: CGFloat
    let midScale: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        // The two cards trace opposite halves of an ellipse. Vertical speed eases to zero
        // at both slots and the difference in depth peaks where the cards cross.
        let angle = .pi * progress
        let travel = (1 - cos(angle)) / 2
        let scale = 1 + (midScale - 1) * sin(angle)
        // Scale around the card's center, keeping the distance independent of its scale.
        let transform = CGAffineTransform(
            translationX: size.width * (1 - scale) / 2,
            y: size.height * (1 - scale) / 2 + travel * direction * distance
        ).scaledBy(x: scale, y: scale)
        return ProjectionTransform(transform)
    }
}
