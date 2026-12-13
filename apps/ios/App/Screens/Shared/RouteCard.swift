import BetterRailKit
import BetterRailUI
import SwiftUI

/// `route-card.tsx`: a route in the list, with its times, duration, changes and delay / short-route / better-to-wait
/// badges, and the optional train info header (`showRouteCardHeader`). A pure view: the list wraps it in a `Button`
/// (`.buttonStyle(.unstyled)`: no press effect, as RN's `Pressable`) and adds the context menu.
struct RouteCard: View {
    let route: RouteItem
    /// The "show train info" setting: platform and train number above the times
    var showTrainInfo = false
    /// The filter hides slow trains, so the short-route badge isn't needed
    var hideSlowTrains = false
    /// The live ride is on this route's trains: the card turns green
    var isActiveRide = false
    var isPast = false
    /// Open in the split layout's detail column: outlined in the accent color
    var isSelected = false
    /// Set when the rider holds a voucher for this route: a gold card, with a ticket labelled this by the departure
    var voucherLabel: String?
    /// The list's call (font scale, screen width, label lengths); the card also drops them when crowded or on 12-hour
    var showsDashedLines = true
    /// Replaces the default surface (the appearance settings' preview sits on the page color)
    var cardBackground: DynamicColor?
    /// Another station's night train: the open station it really leaves from / arrives at, named in that side's label
    var stationLabels: AlternativeStationLabels?

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.uses12HourClock) private var uses12HourClock
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var changes: Int { route.trains.count - 1 }
    private var routeBadge: RouteBadge? { RouteBadge(route, hideSlowTrains: hideSlowTrains) }
    // More than one of the route badge, delay and changes crowds the row
    private var isCrowded: Bool {
        !route.isCancelled && [routeBadge != nil, route.delay > 0, changes > 0].filter { $0 }.count > 1
    }
    private var showTrainInfoHeader: Bool { showTrainInfo && route.trains.first != nil }

    var body: some View {
        // RN's fixed row heights, taller once the system font scale passes 1.1
        let tall = Typography.fontScale(dynamicTypeSize) > 1.1
        let height: CGFloat = (showTrainInfoHeader ? 95 : 75) + (tall ? 10 : 0)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(spacing: 0) {
            if showTrainInfoHeader, let train = route.trains.first { TrainInfoHeader(train: train) }
            mainRow.frame(maxHeight: .infinity)
        }
        .padding(.vertical, Spacing[2])
        .padding(.horizontal, Spacing[4])
        .frame(height: height)
        .background(background, in: shape)
        .overlay { if voucherLabel != nil { shape.strokeBorder(theme.colors.voucherBorder, lineWidth: 1) } }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(theme.colors.accentText, lineWidth: 2)
                    .padding(-3)
            }
        }
        .shadow(color: Palette.black.color.opacity(isActiveRide ? 0.15 : 0.05), radius: 3)
        .opacity(isPast ? 0.4 : 1)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .contentShape(shape)
        .contentShape(.contextMenuPreview, shape)
    }

    private var background: DynamicColor {
        if isActiveRide { return theme.colors.greenBackground }
        if voucherLabel != nil { return theme.colors.voucherBackground }
        return cardBackground ?? theme.colors.inputBackground
    }

    private var mainRow: some View {
        let departureStation = stationLabels?.departure
        let arrivalStation = stationLabels?.arrival
        // A station's name in a label needs the dashes' room
        let dashes =
            showsDashedLines && !isCrowded && !uses12HourClock && departureStation == nil && arrivalStation == nil
        let timeSpacing = !route.isCancelled && routeBadge != nil && changes > 0 ? Spacing[1] : Spacing[3]
        // space-between: equal room between the columns and the dashes
        return HStack(spacing: 0) {
            timeColumn(
                label("routes.departure", stationKey: "routes.departureFromStation", station: departureStation),
                truncates: departureStation != nil, route.departureTime, alignment: .leading, voucher: voucherLabel
            )
            .padding(.trailing, timeSpacing)
            Spacer(minLength: 0)
            if dashes {
                DashedLine()
                Spacer(minLength: 0)
            }
            middleColumn
                .padding(.horizontal, Spacing[1])
                // The dashes give way first, then a label's station name, before the duration or the changes shrink
                .layoutPriority(2)
            Spacer(minLength: 0)
            if dashes {
                DashedLine()
                Spacer(minLength: 0)
            }
            timeColumn(
                label("routes.arrival", stationKey: "routes.arrivalAtStation", station: arrivalStation),
                truncates: arrivalStation != nil, route.arrivalTime, alignment: .trailing, voucher: nil
            )
            .padding(.leading, timeSpacing)
        }
    }

    /// "Departure", or "From <station>" with the station in the accent color
    private func label(_ key: String, stationKey: String, station: String?) -> AttributedString {
        guard let station else { return AttributedString(Localized.string(key)) }
        var name = AttributedString(station)
        name[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = theme.colors.accentText.color
        return AttributedString(Localized.string(stationKey) + " ") + name
    }

    /// - Parameter truncates: the label names a station, which gives way (an ellipsis) before the duration does; the
    ///   column stays at least as wide as its time
    @ViewBuilder
    private func timeColumn(
        _ label: AttributedString, truncates: Bool, _ time: Date, alignment: HorizontalAlignment, voucher: String?
    ) -> some View {
        let column = VStack(alignment: alignment, spacing: -2) {
            HStack(spacing: Spacing[1]) {
                Text(label)
                    .font(theme.labelFont(size: 14, weight: .medium))
                    .foregroundStyle(theme.colors.dim)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let voucher {
                    Image(systemName: "ticket")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 15, height: 15)
                        .foregroundStyle(theme.colors.voucherText)
                        .padding(.top, 2)
                        .accessibilityLabel(voucher)
                }
            }
            Text(ClockFormat.time(time, use12Hour: uses12HourClock))
                .font(theme.routeTimeFont(size: uses12HourClock ? 20 : 24))
                .tracking(theme.timeFont?.letterSpacing ?? 0)
                .strikethrough(route.isCancelled)
                .foregroundStyle(theme.colors.text)
                .opacity(route.isCancelled ? 0.6 : 1)
                .lineLimit(1)
                .fixedSize()
        }
        if truncates {
            column.fixedSize(horizontal: false, vertical: true).layoutPriority(1)
        } else {
            column.fixedSize()
        }
    }

    private var middleColumn: some View {
        VStack(spacing: 0) {
            Text(DurationFormat.route(route.duration, language: language))
                .font(theme.labelFont(size: 16))
                .foregroundStyle(theme.colors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .dynamicTypeSize(...DynamicTypeSize.large)
            RouteIndicators(
                route: route, changes: changes, badge: routeBadge, isActiveRide: isActiveRide, language: language)
        }
    }
}

/// The station another station's night train really uses (`RouteItem.alternative`), in its departure / arrival label; nil on the side that didn't change
struct AlternativeStationLabels {
    var departure: String?
    var arrival: String?

    init(_ route: RouteItem, originId: String, destinationId: String, stations: Stations, language: AppLanguage) {
        guard let alternative = route.alternative else { return }
        let replaced = alternative.replaced(originId: originId, destinationId: destinationId)
        if replaced != .destination {
            departure = stations.alternativeLabelName(of: alternative.originId, replacing: originId, in: language)
        }
        if replaced != .origin {
            arrival = stations.alternativeLabelName(
                of: alternative.destinationId, replacing: destinationId, in: language)
        }
    }
}

/// The short-route or better-to-wait badge (`route-indicators.tsx`).
enum RouteBadge {
    case short, wait

    /// A later train arrives sooner: say so instead of anything else. The short badge only shows with the filter off.
    init?(_ route: RouteItem, hideSlowTrains: Bool) {
        if route.overtakenBy != nil {
            self = .wait
        } else if route.isMuchShorter && !route.isMuchLonger && !hideSlowTrains {
            self = .short
        } else {
            return nil
        }
    }
}

/// `route-indicators.tsx`: changes, delay, cancellation and the route badge under the duration.
private struct RouteIndicators: View {
    let route: RouteItem
    let changes: Int
    let badge: RouteBadge?
    let isActiveRide: Bool
    let language: AppLanguage

    @Environment(\.appTheme) private var theme

    var body: some View {
        if route.isCancelled {
            CancelledBadge()
        } else if badge == nil && route.delay <= 0 {
            changesText
        } else if badge == nil && changes == 0 {
            DelayBadge(delay: route.delay)
        } else if badge != nil && changes > 0 {
            // Keep the delay with the transfer count, leaving both time columns unchanged.
            if route.delay > 0 {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    inline
                    stacked
                }
            }
        } else {
            inline
        }
    }

    private var stacked: some View {
        VStack(spacing: 1) {
            HStack(spacing: Spacing[1]) {
                if route.delay > 0 { DelayBadge(delay: route.delay, compact: true).fixedSize() }
                changesText
            }
            routeBadge
        }
    }

    private var inline: some View {
        HStack(spacing: Spacing[2]) {
            HStack(spacing: Spacing[1]) {
                if route.delay > 0 { DelayBadge(delay: route.delay, compact: true) }
                routeBadge
            }
            if changes > 0 { changesText }
        }
        .padding(.top, language == .hebrew ? 4 : 2)
    }

    @ViewBuilder private var routeBadge: some View {
        switch badge {
        case .short: shortRouteBadge
        case .wait: waitBadge
        case nil: EmptyView()
        }
    }

    private var labelSize: CGFloat { badge != nil && changes > 0 ? 13 : 14 }

    private var changesText: some View {
        Text(Self.changesText(changes))
            .font(theme.labelFont(size: labelSize))
            .foregroundStyle(theme.colors.text)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .dynamicTypeSize(...DynamicTypeSize.large)
    }

    // Theme label fonts run wider than Heebo, so there the badge shrinks as soon as it sits next to the changes
    private var shortRouteBadge: some View {
        let crowded = changes > 0 && (route.delay > 0 || theme.hasFont(.label))
        return RouteBadgeLabel(
            text: Localized.string(crowded ? "routes.shortRouteCompact" : "routes.shortRoute"),
            size: labelSize,
            foreground: theme.colors.greenText,
            background: isActiveRide ? theme.colors.contrastedGreenBackground : theme.colors.greenBackground)
    }

    private var waitBadge: some View {
        RouteBadgeLabel(
            text: Localized.string("routes.betterToWait"),
            size: labelSize,
            foreground: DynamicColor(light: .argb(0xFF9A5B00), dark: .argb(0xFFF5C46B)),
            background: DynamicColor(light: .argb(0xFFFFF1D6), dark: .argb(0xFF5A4523)))
    }

    static func changesText(_ changes: Int) -> String {
        switch changes {
        case 0: Localized.string("routes.noChange")
        case 1: Localized.string("routes.oneChange")
        default: "\(changes) \(Localized.string("routes.changes"))"
        }
    }
}

private struct RouteBadgeLabel: View {
    let text: String
    let size: CGFloat
    let foreground: DynamicColor
    let background: DynamicColor

    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(text)
            .font(theme.labelFont(size: size))
            .foregroundStyle(foreground)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.vertical, 1)
            .padding(.horizontal, Spacing[2])
            .background(background, in: .rect(cornerRadius: 6))
    }
}

/// `route-card.tsx` header: the departure platform (red when changed, a dimmed dash before it's assigned) and the
/// train number, over a hairline.
private struct TrainInfoHeader: View {
    let train: Train

    @Environment(\.appTheme) private var theme

    var body: some View {
        let platformKnown = train.originPlatform > 0
        let platformColor = train.originPlatformChanged ? theme.colors.destroy : theme.colors.dim
        HStack {
            HStack(spacing: Spacing[1]) {
                caption("routeDetails.platform", color: platformColor)
                value(platformKnown ? String(train.originPlatform) : "—")
                    .foregroundStyle(
                        !platformKnown ? theme.colors.dim : train.originPlatformChanged ? theme.colors.destroy : theme.colors.text)
            }
            Spacer(minLength: Spacing[2])
            HStack(spacing: Spacing[1]) {
                caption("routeDetails.trainNo", color: theme.colors.dim)
                value(String(train.trainNumber)).foregroundStyle(theme.colors.text)
            }
        }
        .padding(.bottom, Spacing[1])
        .overlay(alignment: .bottom) { Rectangle().fill(theme.colors.separator).frame(height: 0.5) }
        .padding(.bottom, Spacing[2])
    }

    private func caption(_ key: String, color: DynamicColor) -> some View {
        Text(Localized.string(key))
            .font(theme.labelFont(size: 11, weight: .semibold))
            .tracking(0.5)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }

    private func value(_ text: String) -> Text {
        Text(text).font(theme.labelFont(size: 12, weight: .bold))
    }
}

/// `DashedLine`: up to 35pt (20 with a compact time font) of 5-on-5 dashes, giving up its room first.
private struct DashedLine: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        // RN's SVG draws a 4pt stroke on the top edge of a 5pt box, so its top half shows, 1.5pt above center
        Line()
            .stroke(theme.colors.dim, style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
            .frame(maxWidth: theme.timeFont?.compact == true ? 20 : 35)
            .frame(height: 2)
            .offset(y: -1.5)
            .accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }
}

/// `delay-badge.tsx`: "5 min late", or "+5" next to other indicators. Red, or the theme's delay color.
struct DelayBadge: View {
    let delay: Int
    var compact = false

    var body: some View {
        DelayBadgeLabel(text: compact ? "+\(delay)" : "\(delay) \(Localized.string("routes.delayTime"))")
    }
}

/// `CancelledBadge`: the delay badge's look with "Cancelled"
struct CancelledBadge: View {
    var body: some View {
        DelayBadgeLabel(text: Localized.string("routes.cancelled"))
    }
}

private struct DelayBadgeLabel: View {
    let text: String

    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(text)
            .font(theme.labelFont(size: 14, weight: .medium))
            .foregroundStyle(theme.colors.whiteText)
            .lineLimit(1)
            .padding(.vertical, 1)
            .padding(.horizontal, Spacing[2])
            .background(theme.delay ?? Self.standardRed, in: .rect(cornerRadius: 6))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    static let standardRed = DynamicColor(light: .argb(0xFFEE6958), dark: .argb(0xFFB22E4D))
}

#if DEBUG
#Preview("Route cards") {
    ScrollView {
        VStack(spacing: Spacing[3]) {
            ForEach(RouteFixtures.cards) { card in
                card.view
            }
        }
        .padding(Spacing[3])
    }
    .background(AppTheme.default.colors.background)
    .appLanguage(.hebrew)
}
#endif
