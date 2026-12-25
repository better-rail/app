import BetterRailUI
import SwiftUI

/// Holds the timeline at the boarding station while the train's earlier stops wait above it: a pull past the station
/// drags at a fraction of the finger's speed, then gives way with a tick, and the stops scroll freely until the
/// station is back at the top. A shorter pull springs back.
@MainActor @Observable
final class EarlierStopsDetent {
    /// The stops' height, which is where the timeline rests; 0 without a detent
    private(set) var rest: CGFloat = 0
    /// Where the timeline is scrolled to
    @ObservationIgnored private(set) var offset: CGFloat = 0
    private(set) var isOpen = false
    /// How far the content trails the finger
    private(set) var lag: CGFloat = 0
    /// The line above the station runs on to the stops, rather than fading out
    private(set) var showsStops = false
    /// The stops before a change, of the trains after it, are unfolded: the same pull does it, for good, since the rider
    /// scrolls down to them
    private(set) var showsConnectingStops = false
    /// Only the trains after a change have earlier stops: with none to hold back here, a pull past the top gives way
    @ObservationIgnored var pullsWithoutStops = false
    private(set) var ticks = 0
    @ObservationIgnored var isDragging = false
    /// How far down the content shows while held
    @ObservationIgnored private var shown: CGFloat = 0
    @ObservationIgnored private var isSettling = false
    @ObservationIgnored var reducesMotion = false
    private var animation: Animation? { reducesMotion ? nil : .snappy(duration: 0.3) }

    /// How far the finger pulls before it gives way
    private static let pullLength: CGFloat = 120
    /// The same pull in the scroll view's offset, which past its top moves at about half the finger's speed
    private var threshold: CGFloat {
        rest >= Self.pullLength ? Self.pullLength : rest + (Self.pullLength - rest) / 2
    }
    private static let resistance: CGFloat = 0.35

    /// The stops were laid out at another height, or are gone (0)
    func rests(at height: CGFloat) {
        rest = height
        guard height == 0 else { return }
        isOpen = false
        isSettling = false
        shown = 0
        lag = 0
        showsStops = false
    }

    func scrolled(to offset: CGFloat) {
        self.offset = offset
        guard rest > 0 else {
            // The scroll view's own bounce resists it, at about half the finger's speed
            if pullsWithoutStops, !showsConnectingStops, isDragging, offset < -Self.pullLength / 2 {
                ticks += 1
                showConnectingStops(true)
            }
            return
        }
        let pull = rest - offset
        if (pull > 1) != showsStops { showsStops = pull > 1 }
        if isOpen {
            if pull <= 0 { isOpen = false }
        } else if pull > threshold {
            if isDragging { ticks += 1 }
            open()
        } else if pull > 0 {
            isSettling = false
            shown = pull * Self.resistance
            lag = shown - pull
        } else if shown > 4 {
            settle()
        } else if !isSettling, lag != 0 {
            lag = 0
        }
    }

    func showConnectingStops(_ shows: Bool) {
        withAnimation(reducesMotion ? nil : RouteDetailsMotion.stops) { showsConnectingStops = shows }
    }

    /// Another route opened in place starts folded, unless the rider is up among the earlier stops: the detent is open
    /// there, so no pull would unfold them
    func routeChanged() {
        showsConnectingStops = isOpen
    }

    /// Let go with some speed, the scroll view jumps back to the station in one frame: ease the content back instead
    private func settle() {
        isSettling = true
        lag = shown
        shown = 0
        Task {
            await Task.yield()
            guard isSettling else { return }
            withAnimation(animation) { lag = 0 } completion: { self.isSettling = false }
        }
    }

    private func open() {
        isOpen = true
        isSettling = false
        shown = 0
        withAnimation(animation) { lag = 0 }
        showConnectingStops(true)
    }
}

/// Moves the timeline by the detent's lag; its own view, so a pull doesn't redraw the timeline
struct DetentLag: ViewModifier {
    let detent: EarlierStopsDetent

    func body(content: Content) -> some View {
        content
            .offset(y: detent.lag)
            .haptic(.impactMedium, trigger: detent.ticks)
    }
}

/// Lands a fling or a short pull at the boarding station until the detent gives way
struct DetentScrollBehavior: ScrollTargetBehavior {
    /// Where the timeline rests while held; nil when it scrolls freely
    let rest: CGFloat?

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if let rest, target.rect.minY < rest { target.rect.origin.y = rest }
    }
}

/// The boarding station's hint; its own view, so a pull doesn't redraw the timeline
struct EarlierStopsDetentHint: View {
    let detent: EarlierStopsDetent

    var body: some View {
        EarlierStopsHint(showsStops: detent.showsStops).accessibilityHidden(true)
    }
}

/// The gap above the station the rider boards a train at: the line fades out in it, or runs on to the train's earlier
/// stops once they're in view
struct EarlierStopsHint: View {
    let showsStops: Bool

    @Environment(\.appTheme) private var theme

    var body: some View {
        let color = RouteColors.line(.idle, theme: theme)
        FlexRow {
            Color.clear.frame(height: 0).flex(0.265)
            ZStack {
                Rectangle().fill(color).frame(width: 4).opacity(showsStops ? 0.7 : 0)
                VStack(spacing: 3) {
                    Circle().fill(color).frame(width: 4, height: 4).opacity(0.4)
                    Circle().fill(color).frame(width: 4, height: 4).opacity(0.7)
                    Rectangle().fill(color).frame(width: 4)
                }
                .opacity(showsStops ? 0 : 1)
            }
            .frame(height: Spacing[4])
            .frame(maxWidth: .infinity)
            .flex(0.2)
            Color.clear.frame(height: 0).flex(0.55)
        }
        .animation(.easeOut(duration: 0.15), value: showsStops)
    }
}
