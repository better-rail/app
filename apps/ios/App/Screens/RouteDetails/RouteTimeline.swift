import BetterRailKit
import BetterRailUI
import SwiftUI

/// `route-station-card.tsx`: a station the rider boards or leaves a train at, with its time (struck through above the
/// delayed one), platform, and on boarding the train number and its last stop. Live changes show in red.
struct RouteStationCard: View {
    let stationName: String
    let time: String
    var delayedTime: String?
    let platform: Int
    var platformChanged = false
    /// Set on boarding: the train number and its last stop
    var trainNumber: Int?
    var lastStop: String?
    var lastStopChanged = false

    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isSplitDetail) private var isSplitDetail
    @ScaledMetric(relativeTo: .body) private var splitTimeWidth = SplitTimelineGrid.timeWidth

    var body: some View {
        if isSplitDetail { splitBody } else { phoneBody }
    }

    /// The split layout's fixed grid: the time, the glyph on the line's track, then the details, on the card's fill
    private var splitBody: some View {
        HStack(alignment: .center, spacing: SplitTimelineGrid.gap) {
            splitTime
                .frame(width: splitTimeWidth, alignment: .trailing)
            Image.railwayStation
                .resizable()
                .scaledToFit()
                .frame(width: 36, height: 36)
                .foregroundStyle(theme.hasOwnColors ? theme.colors.primary : DynamicColor(.argb(0xFF55_5555)))
                .frame(width: SplitTimelineGrid.trackWidth)
                .accessibilityHidden(true)
            details
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, SplitTimelineGrid.inset)
        .padding(.vertical, Spacing[3])
        .accessibilityElement(children: .combine)
    }

    private var splitTime: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if let delayedTime {
                timeText(time, size: 12).strikethrough().opacity(0.6).accessibilityHidden(true)
                timeText(delayedTime, size: 18)
            } else {
                timeText(time, size: 18)
            }
        }
        .maxFontScale(1.1)
    }

    private var phoneBody: some View {
        let fontScale = Typography.fontScale(dynamicTypeSize)
        return FlexRow {
            timeColumn(fontScale: fontScale)
                .frame(maxWidth: .infinity, alignment: fontScale > 1.2 ? .leading : .trailing)
                .flex(0.4)
            Image.railwayStation
                .resizable()
                .scaledToFit()
                .frame(width: 42.5, height: 42.5)
                // RN's icon grey for the system look; themes with their own colors tint it
                .foregroundStyle(theme.hasOwnColors ? theme.colors.primary : DynamicColor(.argb(0xFF55_5555)))
                .accessibilityHidden(true)
            details
                .padding(.leading, Spacing[4])
                .frame(maxWidth: .infinity, alignment: .leading)
                .flex(1)
        }
        .padding(.vertical, Spacing[3])
        .padding(.leading, Spacing[5] + 8)
        .padding(.trailing, Spacing[2])
        .background(theme.colors.secondaryBackground)
        .accessibilityElement(children: .combine)
    }

    private func timeColumn(fontScale: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            if let delayedTime {
                timeText(time, size: 12)
                    .strikethrough()
                    .opacity(0.6)
                    .accessibilityHidden(true)
                timeText(delayedTime, size: 18)
            } else {
                timeText(time, size: 18)
            }
        }
        .frame(minWidth: 52 * fontScale, alignment: .trailing)
        .padding(.trailing, Spacing[4])
        .maxFontScale(1.1)
    }

    @ViewBuilder private func timeText(_ text: String, size: CGFloat) -> some View {
        // "12:09 PM" is wider than the column, so the text scales down instead of wrapping
        let label = Text(text).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(theme.colors.text)
        if let timeFont = theme.timeFont {
            // Route card times are 24 where these are 18
            label.font(theme.routeTimeFont(size: size == 18 ? 18 : size * 24 / timeFont.size))
                .tracking(timeFont.letterSpacing)
        } else {
            label.systemFont(size: size, weight: .bold)
        }
    }

    private var details: some View {
        let detailSize: CGFloat = theme.hasFont(.subheading) ? 13 : 14
        return VStack(alignment: .leading, spacing: 0) {
            // Wide theme fonts have short caps, so they get more size and room to head the details
            Text(stationName)
                .font(theme.subheadingFont(size: theme.hasFont(.subheading) ? 19 : 17))
                .foregroundStyle(theme.colors.text)
                .padding(.bottom, theme.hasFont(.subheading) ? 3 : -1)
                .padding(.trailing, Spacing[3])
                .maxFontScale(1.25)
            Group {
                let platform = Text(platformText)
                    .foregroundStyle(platformChanged ? theme.colors.destroy : theme.colors.text)
                    .fontWeight(platformChanged ? .bold : nil)
                let train = trainNumber.map { " · \(Localized.string("routeDetails.trainNo")) \($0)" } ?? ""
                Text("\(platform)\(Text(verbatim: train))").foregroundStyle(theme.colors.text)
                if trainNumber != nil {
                    let stop = Text(lastStop ?? "")
                        .foregroundStyle(lastStopChanged ? theme.colors.destroy : theme.colors.label)
                        .fontWeight(lastStopChanged ? .bold : nil)
                    Text("\(Text(verbatim: Localized.string("routeDetails.lastStop") + ": "))\(stop)").foregroundStyle(theme.colors.label)
                }
            }
            .font(theme.labelFont(size: detailSize))
            .maxFontScale(1.2)
        }
    }

    private var platformText: String {
        platform == 0
            ? Localized.string("routeDetails.noPlatformSet") : "\(Localized.string("routeDetails.platform")) \(platform)"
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
    @Environment(\.isSplitDetail) private var isSplitDetail
    @ScaledMetric(relativeTo: .body) private var splitTimeWidth = SplitTimelineGrid.timeWidth

    var body: some View {
        if isSplitDetail { splitBody } else { phoneBody }
    }

    private var splitBody: some View {
        HStack(alignment: .center, spacing: SplitTimelineGrid.gap) {
            times.frame(width: splitTimeWidth, alignment: .trailing)
            VStack(spacing: 0) {
                RouteLine(state: topLine)
                RouteStationCircle(state: topLine == .hidden ? .idle : topLine)
                RouteLine(state: bottomLine)
            }
            .frame(width: SplitTimelineGrid.trackWidth)
            Text(stationName)
                .font(theme.stopNameFont(size: 15))
                .foregroundStyle(nameColor)
                .strikethrough(isCancelled)
                .opacity(isCancelled ? 0.5 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, SplitTimelineGrid.inset)
        .maxFontScale(1.2)
        .accessibilityElement(children: .combine)
    }

    private var phoneBody: some View {
        FlexRow {
            times.frame(maxWidth: .infinity, alignment: .trailing).flex(0.265)
            VStack(spacing: 0) {
                RouteLine(state: topLine)
                RouteStationCircle(state: topLine == .hidden ? .idle : topLine)
                RouteLine(state: bottomLine)
            }
            .frame(maxWidth: .infinity)
            .flex(0.2)
            Text(stationName)
                .font(theme.stopNameFont(size: 15))
                .foregroundStyle(nameColor)
                .strikethrough(isCancelled)
                .opacity(isCancelled ? 0.5 : 1)
                .padding(.leading, Spacing[3])
                .frame(maxWidth: .infinity, alignment: .leading)
                // RN: `right: 15`, toward the line
                .offset(x: -15)
                .flex(0.55)
        }
        .maxFontScale(1.2)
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
        let label = Text(text).strikethrough(struck)
        // Passing stops use the theme's time font a step below the station times
        if let timeFont = theme.timeFont {
            label
                .font(theme.routeTimeFont(size: size.map { $0 * 24 / timeFont.size } ?? 24 * 0.65))
                .tracking(timeFont.letterSpacing)
                .foregroundStyle(isOutsideJourney ? theme.colors.dim : theme.colors.label)
        } else {
            label
                .systemFont(size: size ?? 16, weight: .semibold)
                .foregroundStyle(isOutsideJourney ? theme.colors.dim : theme.colors.text)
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
    @Environment(\.isSplitDetail) private var isSplitDetail
    @ScaledMetric(relativeTo: .body) private var splitTimeWidth = SplitTimelineGrid.timeWidth

    var body: some View {
        // The stop rows' columns, with no time
        if isSplitDetail {
            HStack(spacing: SplitTimelineGrid.gap) {
                Color.clear.frame(width: splitTimeWidth, height: 0)
                track.frame(width: SplitTimelineGrid.trackWidth)
                title.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, SplitTimelineGrid.inset)
        } else {
            FlexRow {
                Color.clear.frame(height: 0).flex(0.265)
                track.frame(maxWidth: .infinity).flex(0.2)
                title
                    .padding(.leading, Spacing[3])
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(x: -15)
                    .flex(0.55)
            }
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
        let height = 44 * max(Typography.fontScale(dynamicTypeSize), 1)
        let width: CGFloat = isSplitDetail ? 3 : 4
        let color = RouteColors.line(.idle, theme: theme)
        return ZStack {
            Rectangle()
                .fill(color)
                .frame(width: width, height: height)
                .opacity(isExpanded ? 0.7 : 0)
            VStack(spacing: width) {
                Rectangle().fill(color).frame(width: width)
                ForEach([0.85, 0.6, 0.35], id: \.self) { Circle().fill(color).frame(width: width, height: width).opacity($0) }
            }
            .padding(.bottom, 6)
            .frame(height: height)
            .opacity(isExpanded ? 0 : 1)
        }
    }
}

/// The split layout's timeline grid, shared by every row so the times, the line and the names line up
enum SplitTimelineGrid {
    /// The card's inner margin
    static let inset: CGFloat = 14
    static let timeWidth: CGFloat = 58
    /// The line's track, under the station glyph
    static let trackWidth: CGFloat = 40
    static let gap: CGFloat = 12
}

/// `route-line.tsx`: a segment of the timeline, colored by the ride's progress.
struct RouteLine: View {
    var state: RouteElementState = .idle
    var height: CGFloat?

    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.isSplitDetail) private var isSplitDetail

    var body: some View {
        Rectangle()
            .fill(RouteColors.line(state, theme: theme))
            .frame(
                width: isSplitDetail ? 3 : 4,
                height: height ?? (isSplitDetail ? 16 : 18) * Typography.fontScale(dynamicTypeSize))
            .animation(.default, value: state)
    }
}

/// `route-station-circle.tsx`: a stop's dot, filled and ringed by the ride's progress.
struct RouteStationCircle: View {
    let state: RouteElementState

    @Environment(\.appTheme) private var theme
    @Environment(\.isSplitDetail) private var isSplitDetail

    var body: some View {
        Circle()
            .fill(RouteColors.circle(state, theme: theme))
            .strokeBorder(RouteColors.line(state, theme: theme), lineWidth: isSplitDetail ? 2.5 : 3.5)
            .frame(width: isSplitDetail ? 18 : 30, height: isSplitDetail ? 18 : 30)
            .animation(.default, value: state)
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
