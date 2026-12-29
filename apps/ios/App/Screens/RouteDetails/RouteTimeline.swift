import BetterRailKit
import BetterRailUI
import SwiftUI

/// The timeline's columns, shared by every row so the times, the line and the names line up: the time, the line's track,
/// then the names. The Android app's is in `ui/routedetails/Timeline.kt`.
enum TimelineGrid {
    static let inset: CGFloat = 16
    static let track: CGFloat = 24
    static let gap: CGFloat = 10
    static let line: CGFloat = 3

    /// Fits "12:09", or "12:09 PM"
    static func timeWidth(uses12HourClock: Bool, dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        (uses12HourClock ? 72 : 58) * min(max(Typography.fontScale(dynamicTypeSize), 1), 1.15)
    }
}

/// A row on the timeline's grid without a time or a stop: something on the line's track, the row's full height, beside
/// the content.
struct TimelineTrackRow<Track: View, Content: View>: View {
    @ViewBuilder var track: Track
    @ViewBuilder var content: Content

    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let start =
            TimelineGrid.inset + TimelineGrid.gap
            + TimelineGrid.timeWidth(uses12HourClock: uses12HourClock, dynamicTypeSize: dynamicTypeSize)
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, start + TimelineGrid.track + TimelineGrid.gap)
            .background(alignment: .leading) {
                track.frame(width: TimelineGrid.track).padding(.leading, start)
            }
    }
}

/// A row on the timeline's grid, with the line running through its full height so rows join up seamlessly.
struct TimelineRow<Time: View, Content: View>: View {
    enum Node {
        /// The rider boards or leaves a train there
        case station
        /// The train passes it
        case stop

        var radius: CGFloat { self == .station ? 8 : 9 }
    }

    let top: RouteElementState
    let bottom: RouteElementState
    let node: Node
    @ViewBuilder var time: Time
    @ViewBuilder var content: Content

    @Environment(\.appTheme) private var theme
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // As far as the row's texts grow
        let scale = min(max(Typography.fontScale(dynamicTypeSize), 1), 1.25)
        // Half the height of a station's time, which grows less: its circle's middle is that far above the baseline
        let digitCenter = 7 * min(scale, 1.1)
        let timeWidth = TimelineGrid.timeWidth(uses12HourClock: uses12HourClock, dynamicTypeSize: dynamicTypeSize)
        HStack(alignment: node == .station ? .firstTextBaseline : .center, spacing: TimelineGrid.gap) {
            time.frame(width: timeWidth, alignment: .trailing)
            circle
                .anchorPreference(key: NodeCenter.self, value: .center) { $0 }
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + digitCenter }
                .frame(width: TimelineGrid.track)
                .accessibilityHidden(true)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, TimelineGrid.inset)
        .padding(.vertical, node == .station ? 14 : 0)
        .frame(minHeight: node == .stop ? 56 * scale : nil)
        .backgroundPreferenceValue(NodeCenter.self) { center in
            GeometryReader { proxy in
                let y = center.map { proxy[$0].y } ?? 0
                VStack(spacing: node.radius * 2) {
                    line(top).frame(height: max(y - node.radius, 0))
                    line(bottom)
                }
                .frame(width: TimelineGrid.track)
                .padding(.leading, TimelineGrid.inset + timeWidth + TimelineGrid.gap)
            }
            .accessibilityHidden(true)
        }
    }

    private func line(_ state: RouteElementState) -> some View {
        Rectangle()
            .fill(RouteColors.line(state, theme: theme))
            .frame(width: TimelineGrid.line)
            .animation(.default, value: state)
    }

    /// The circle takes the state of the leg that reaches it; a boarding station is behind once the train has left it
    private var state: RouteElementState {
        if top != .hidden, top != .idle || node == .stop { return top }
        return node == .station && bottom != .hidden && bottom != .idle ? .passed : .idle
    }

    @ViewBuilder private var circle: some View {
        let ring = RouteColors.line(state, theme: theme)
        Group {
            if node == .station {
                Circle().fill(state != .idle ? ring : theme.hasOwnColors ? theme.colors.primary : theme.colors.text)
            } else {
                Circle()
                    .fill(RouteColors.circle(state, theme: theme))
                    .strokeBorder(ring, lineWidth: TimelineGrid.line)
            }
        }
        .frame(width: node.radius * 2, height: node.radius * 2)
        .animation(.default, value: state)
    }
}

private struct NodeCenter: PreferenceKey {
    static let defaultValue: Anchor<CGPoint>? = nil

    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) {
        value = value ?? nextValue()
    }
}

/// `route-stop-card.tsx`: a stop the train passes, on the line between the stations; outside the rider's journey
/// (the full route) dimmed, and struck through when the train skips it.
struct RouteStopCard: View {
    let stationName: String
    let time: String
    var delayedTime: String?
    var topLine: RouteElementState = .idle
    var bottomLine: RouteElementState = .idle
    var isOutsideJourney = false
    var isCancelled = false

    @Environment(\.appTheme) private var theme

    var body: some View {
        TimelineRow(top: topLine, bottom: bottomLine, node: .stop) {
            times.maxFontScale(1.2)
        } content: {
            Text(stationName)
                .font(theme.stopNameFont(size: 15, weight: .regular))
                .foregroundStyle(nameColor)
                .strikethrough(isCancelled)
                .opacity(isCancelled ? 0.5 : 1)
                .padding(.vertical, 6)
                .padding(.trailing, TimelineGrid.inset)
                .maxFontScale(1.2)
        }
        .accessibilityElement(children: .combine)
    }

    private var nameColor: DynamicColor {
        isOutsideJourney ? theme.colors.dim : theme.colors.text
    }

    private var times: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if let delayedTime {
                timeText(time, struck: true, size: 12)
                    .opacity(0.5)
                    .padding(.top, -18)
                    .accessibilityHidden(true)
                timeText(delayedTime)
            } else {
                timeText(time, struck: isCancelled).opacity(isCancelled ? 0.5 : 1)
            }
        }
    }

    /// `size` overrides the time's own (the scheduled time above a delayed one)
    @ViewBuilder private func timeText(_ text: String, struck: Bool = false, size: CGFloat? = nil) -> some View {
        let label = Text(text).strikethrough(struck).lineLimit(1).minimumScaleFactor(0.5)
        // Passing stops use the theme's time font a step below the station times
        if let timeFont = theme.timeFont {
            label
                .font(theme.routeTimeFont(size: size.map { $0 * 24 / timeFont.size } ?? 24 * 0.65))
                .tracking(timeFont.letterSpacing)
                .foregroundStyle(isOutsideJourney ? theme.colors.dim : theme.colors.label)
        } else {
            label
                .systemFont(size: size ?? 15, weight: .medium)
                .foregroundStyle(isOutsideJourney ? theme.colors.dim : theme.colors.label)
        }
    }
}

/// The fold under the station the rider leaves at, where the train's run goes on: the line fades out beside how many
/// stops there are, and a tap opens them in place. It stays by the station when open, to close them again.
struct LaterStopsToggle: View {
    let count: Int
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            onToggle()
        } label: {
            LaterStopsToggleLabel(count: count, isExpanded: isExpanded)
                .maxFontScale(1.2)
                .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
        .haptic(.impactLight, trigger: taps)
        .accessibilityLabel(NativeStrings.plural("routeDetails.laterStops", count))
        .accessibilityValue(NativeStrings.string(isExpanded ? "buses.expanded" : "buses.collapsed"))
        .accessibilityIdentifier("route-later-stops")
    }
}

private struct LaterStopsToggleLabel: View {
    let count: Int
    let isExpanded: Bool

    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // The stop rows' columns, with no time
        TimelineTrackRow {
            track
        } content: {
            title.padding(.trailing, TimelineGrid.inset)
                .frame(minHeight: 48 * max(Typography.fontScale(dynamicTypeSize), 1))
        }
    }

    private var title: some View {
        HStack(spacing: 6) {
            Text(NativeStrings.plural("routeDetails.laterStops", count))
                .font(theme.labelFont(size: 13))
            Image(systemName: "chevron.down")
                .systemFont(size: 9, weight: .semibold)
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
        }
        .foregroundStyle(theme.colors.label)
    }

    /// Folded, the line leaves the station's card and breaks into fading dots; open, it runs on to the stops
    private var track: some View {
        let width = TimelineGrid.line
        let color = RouteColors.line(.idle, theme: theme)
        return ZStack {
            Rectangle()
                .fill(color)
                .frame(width: width)
                .opacity(isExpanded ? 0.7 : 0)
            VStack(spacing: width) {
                Rectangle().fill(color).frame(width: width)
                ForEach([0.85, 0.6, 0.35], id: \.self) { Circle().fill(color).frame(width: width, height: width).opacity($0) }
            }
            .padding(.bottom, 6)
            .opacity(isExpanded ? 0 : 1)
        }
    }
}

/// `route-change-warning.tsx` and `long-route-warning.tsx`: a banner above the route, an emoji over a title and text.
struct RouteWarning<Action: View>: View {
    let emoji: String
    let title: String
    let text: String
    @ViewBuilder var action: Action

    @Environment(\.appTheme) private var theme
    @Environment(\.isSplitDetail) private var isSplitDetail

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: emoji).font(.system(size: 48))
            Text(title).font(.heebo(18, weight: .bold))
            Text(text)
                .font(.heebo(16))
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing[5])
                .padding(.bottom, Spacing[3])
            action
        }
        .foregroundStyle(theme.colors.text)
        .frame(maxWidth: .infinity)
        .background(theme.colors.secondary)
        // The split layout's cards are inset and rounded
        .clipShape(.rect(cornerRadius: isSplitDetail ? 16 : 0, style: .continuous))
        .padding(.horizontal, isSplitDetail ? Spacing[4] : 0)
        .padding(.bottom, Spacing[4])
        .accessibilityElement(children: .contain)
    }
}

extension RouteWarning where Action == EmptyView {
    init(emoji: String, title: String, text: String) {
        self.init(emoji: emoji, title: title, text: text) { EmptyView() }
    }
}

/// `RouteChangeWarnings`: the train is cancelled, skips the rider's stations, or ends elsewhere.
struct RouteChangeWarnings: View {
    let train: Train
    let language: AppLanguage

    var body: some View {
        if train.isCancelled {
            RouteWarning(
                emoji: "🚫", title: Localized.string("routeDetails.trainCancelled"),
                text: Localized.string("routeDetails.trainCancelledText"))
        } else if !changes.isEmpty {
            RouteWarning(
                emoji: "⚠️", title: Localized.string("routeDetails.routeChanged"), text: changes.joined(separator: "\n"))
        }
    }

    private var changes: [String] {
        let stations = Stations.app
        var changes: [String] = []
        if train.originCancelled {
            changes.append(
                Localized.string("routeDetails.skippedStationText", stations.name(train.originStationId, language)))
        }
        if train.destinationCancelled {
            changes.append(
                Localized.string("routeDetails.skippedStationText", stations.name(train.destinationStationId, language)))
        }
        if train.isLastStopChanged {
            changes.append(
                Localized.string("routeDetails.lastStopChangedText", stations.name(train.lastStopStationId, language)))
        }
        return changes
    }
}

/// `OvertakenWarning`: a later train gets there sooner, so name it; the link opens it here.
struct OvertakenWarning: View {
    let departure: String
    let arrival: String
    let onOpen: () -> Void

    var body: some View {
        RouteWarning(
            emoji: "⚠️", title: Localized.string("routeDetails.overtakenWarning"),
            text: Localized.string("routeDetails.overtakenWarningText", departure, arrival)
        ) {
            Button(action: onOpen) {
                Text(Localized.string("routeDetails.overtakenWarningLink", departure))
                    .font(.heebo(16, weight: .bold))
                    .underline()
            }
            .buttonStyle(.plain)
            .padding(.top, -Spacing[1])
            .padding(.bottom, Spacing[3])
            .accessibilityIdentifier("open-overtaking-route")
        }
    }
}
