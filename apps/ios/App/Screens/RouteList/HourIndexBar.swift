import BetterRailKit
import BetterRailUI
import SwiftUI

/// The first route of an hour on the indexed day, and its row in the list
struct HourIndexEntry: Hashable {
    var hour: Int
    var index: Int
}

/// `hour-index-bar.tsx`: a contacts-style side index that jumps the route list to the first train of each hour. A
/// pill behind the hour at the top of the list doubles as a scroll indicator; scrubbing shows the hour in a bubble.
struct HourIndexBar: View {
    let entries: [HourIndexEntry]
    /// Departure hour of the route at the top of the list; -1 for none
    let topHour: Int
    let onSelect: (HourIndexEntry) -> Void

    /// Past this, the cards' text spills into the bar's narrow gutter, so the bar is hidden
    static let maxFontScale: CGFloat = 1.3

    private static let bubbleSize = CGSize(width: 86, height: 56)
    // Far enough from the bar that the scrubbing thumb doesn't cover it
    private static let bubbleGap: CGFloat = 56
    private static let labelSize: CGFloat = 11
    private static let labelLineHeight: CGFloat = 17
    // Keeps the first and last labels off the list's edges
    private static let verticalInset: CGFloat = 16
    // Let the bubble finish growing before the list jumps
    private static let firstJumpDelay: Duration = .milliseconds(120)
    private static let spring = Animation.interpolatingSpring(mass: 0.8, stiffness: 260, damping: 18)

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var containerHeight: CGFloat = 0
    @State private var activeIndex: Int?
    @State private var bubbleY: CGFloat = 0
    @State private var bubbleVisible = false
    @State private var bubble: (hour: Int, countsDown: Bool)?
    @State private var jump: Task<Void, Never>?
    @State private var selections = 0

    private var count: Int { entries.count }

    /// Labels follow the system text size, but shrink so every hour fits in the list's height
    private var labelScale: CGFloat {
        let fit =
            containerHeight > 0
            ? (containerHeight - Self.verticalInset) / (CGFloat(count) * Self.labelLineHeight) : .infinity
        return min(Typography.fontScale(dynamicTypeSize), Self.maxFontScale, fit)
    }

    private var rowHeight: CGFloat { Self.labelLineHeight * labelScale }
    private var barHeight: CGFloat { rowHeight * CGFloat(count) }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
            bar
                .frame(maxHeight: .infinity)
            bubbleView
        }
        .frame(maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { containerHeight = $0 }
        .sensoryFeedback(.selection, trigger: selections)
    }

    private var bar: some View {
        let hours = entries.map(\.hour)
        let indicatorIndex = activeIndex ?? hours.firstIndex(of: topHour)
        return VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.hour) { index, entry in
                Text(Self.label(entry.hour, use12Hour: uses12HourClock))
                    .font(.heebo(Self.labelSize * labelScale, weight: .semibold, relativeTo: nil))
                    .monospacedDigit()
                    .foregroundStyle(theme.colors.accentText)
                    .frame(height: rowHeight)
                    .scaleEffect(activeIndex == index ? 1.3 : 1)
                    .animation(.easeInOut(duration: 0.12), value: activeIndex)
            }
        }
        // The labels set their own size, so Dynamic Type doesn't scale them again
        .dynamicTypeSize(.large)
        .padding(.horizontal, Spacing[1])
        .background(alignment: .top) {
            Capsule()
                .fill(theme.colors.primary.color.opacity(0.18))
                .frame(height: rowHeight)
                .offset(y: CGFloat(max(indicatorIndex ?? 0, 0)) * rowHeight)
                .opacity(indicatorIndex == nil ? 0 : 1)
                .animation(Self.spring, value: indicatorIndex)
                .animation(.easeInOut(duration: 0.15), value: indicatorIndex == nil)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .contentShape(.rect)
        .padding(.vertical, -8)
        .padding(.horizontal, -12)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in track(value.location.y, isFirstTouch: activeIndex == nil) }
                .onEnded { _ in endTracking() }
        )
        .accessibilityElement()
        .accessibilityLabel(Localized.string("routes.hourIndex"))
        .accessibilityValue(topHour >= 0 ? Self.time(topHour, use12Hour: uses12HourClock) : "")
        .accessibilityAdjustableAction { direction in
            step(direction == .increment ? 1 : -1)
        }
    }

    private var bubbleView: some View {
        // The bubble grows out of the bar, so it starts shifted toward it
        let enterOffset: CGFloat = (layoutDirection == .rightToLeft ? -1 : 1) * 40
        return ZStack {
            if let bubble {
                Text(Self.label(bubble.hour, use12Hour: uses12HourClock) + ":00")
                    .font(.heebo(20, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(theme.colors.text)
                    // Capped so the hour still fits the fixed-size bubble at large text sizes
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .contentTransition(.numericText(countsDown: bubble.countsDown))
                    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: bubble.hour)
            }
        }
        .frame(width: Self.bubbleSize.width, height: Self.bubbleSize.height)
        .background(theme.colors.secondaryBackground, in: .capsule)
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .scaleEffect(bubbleVisible ? 1 : 0.5)
        .offset(x: bubbleVisible ? 0 : enterOffset, y: bubbleY)
        .opacity(bubbleVisible ? 1 : 0)
        .padding(.trailing, Self.bubbleGap)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Scrubbing

    private func track(_ y: CGFloat, isFirstTouch: Bool) {
        guard count > 0, rowHeight > 0 else { return }
        let index = min(count - 1, max(0, Int((y / rowHeight).rounded(.down))))
        guard index != activeIndex else { return }
        activeIndex = index

        let barTop = (containerHeight - barHeight) / 2
        let rowCenter = barTop + CGFloat(index) * rowHeight + rowHeight / 2
        // Kept inside the list, since the edge rows can sit close to it
        let targetY = min(
            max(rowCenter - Self.bubbleSize.height / 2, 0), containerHeight - Self.bubbleSize.height)
        if isFirstTouch {
            bubbleY = targetY
            withAnimation(Self.spring) { bubbleVisible = true }
        } else {
            withAnimation(Self.spring) { bubbleY = targetY }
        }
        select(index, isFirstTouch: isFirstTouch)
    }

    private func select(_ index: Int, isFirstTouch: Bool) {
        let entry = entries[index]
        selections += 1
        bubble = (entry.hour, bubble.map { entry.hour < $0.hour } ?? false)
        jump?.cancel()
        if isFirstTouch {
            jump = Task {
                try? await Task.sleep(for: Self.firstJumpDelay)
                guard !Task.isCancelled else { return }
                onSelect(entry)
            }
        } else {
            onSelect(entry)
        }
    }

    private func endTracking() {
        activeIndex = nil
        withAnimation(.easeOut(duration: 0.18)) { bubbleVisible = false }
    }

    /// VoiceOver swipes step from the hour at the top of the list
    private func step(_ direction: Int) {
        let hours = entries.map(\.hour)
        let index = min(count - 1, max(0, (hours.firstIndex(of: topHour) ?? -1) + direction))
        guard entries.indices.contains(index) else { return }
        onSelect(entries[index])
    }

    // MARK: Formatting (`hour-format.ts`)

    /// "13" on a 24-hour clock, "1" on a 12-hour one, without AM/PM
    static func label(_ hour: Int, use12Hour: Bool) -> String {
        use12Hour ? String(hour % 12 == 0 ? 12 : hour % 12) : String(format: "%02d", hour)
    }

    /// The full hour as route cards show it, for screen readers
    static func time(_ hour: Int, use12Hour: Bool) -> String {
        let date = IsraelTime.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: .now) ?? .now
        return ClockFormat.time(date, use12Hour: use12Hour)
    }
}
