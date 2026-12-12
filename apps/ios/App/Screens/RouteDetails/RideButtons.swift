import BetterRailKit
import BetterRailUI
import SwiftUI

/// The floating buttons' side (`floatingButtonSize`): the text button renders 4pt taller than its minimum at the
/// default font scale, so the square ones match that.
func floatingButtonSize(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
    max(59, 55 * min(Typography.fontScale(dynamicTypeSize), 1.2))
}

/// `start-ride-button.tsx` on Liquid Glass: the secondary-color glass button with the train glyph. Disabled outside
/// the hour before departure, after arrival, or with Live Activities off; a tap then says why.
struct StartRideButton: View {
    let isLoading: Bool
    let isDisabled: Bool
    let onStart: () -> Void
    let onDisabledTap: () -> Void
    /// The split layout's action bar: as wide as the bar allows instead of RN's fixed width
    var fillsWidth = false

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection

    /// Floating near a corner of the screen (the Duo's map): its corners follow the screen's, and it's clear glass
    /// while disabled rather than grey over the map
    var hugsScreenCorner = false

    var body: some View {
        if hugsScreenCorner {
            Button { isDisabled ? onDisabledTap() : onStart() } label: { label(stylePadding: .zero) }
                .buttonStyle(.plain)
                .contentShape(.rect)
                .glassEffect(
                    isDisabled ? .regular.interactive() : .regular.tint(theme.colors.secondary.color).interactive(),
                    in: ConcentricRectangle(corners: .concentric(minimum: .fixed(16)), isUniform: true)
                )
                .foregroundStyle(isDisabled ? Color.secondary : theme.colors.whiteText.color)
                .disabled(isLoading)
                .maxFontScale(1.3)
                .accessibilityIdentifier("start-ride-button")
        } else {
            Button { isDisabled ? onDisabledTap() : onStart() } label: {
                label(stylePadding: SystemGlassButton.insets(.regular)).foregroundStyle(theme.colors.whiteText)
            }
            // The system's glass press: the stretch and glow while held, and the fluid release
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.roundedRectangle(radius: 16))
            .controlSize(.regular)
            .tint((isDisabled ? theme.colors.disabled : theme.colors.secondary).color)
            // A second start while one registers would race it
            .disabled(isLoading)
            .maxFontScale(1.3)
            .accessibilityIdentifier("start-ride-button")
        }
    }

    /// - Parameter stylePadding: the system glass style's own padding, which comes off RN's size
    @ViewBuilder
    private func label(stylePadding: CGSize) -> some View {
        let scale = min(Typography.fontScale(dynamicTypeSize), 1.2)
        if hugsScreenCorner {
            // Over the map there's room to widen, so the title stays on one line (Russian's would wrap at RN's width)
            content(wraps: false)
                .padding(.horizontal, Spacing[5])
                .padding(.vertical, Spacing[4])
                .frame(minWidth: (language == .hebrew ? 160 : 148) * scale, minHeight: max(55, 55 * scale))
        } else {
            phoneLabel(stylePadding: stylePadding, scale: scale)
        }
    }

    private func phoneLabel(stylePadding: CGSize, scale: CGFloat) -> some View {
        // RN's title wraps once it can't fit even into the padding (Russian); one a little wider (Hebrew) runs into
        // the padding instead
        ViewThatFits(in: .horizontal) {
            content(wraps: false).padding(.vertical, Spacing[4])
            content(wraps: true).padding(Spacing[4])
        }
        .frame(width: fillsWidth ? nil : (language == .hebrew ? 160 : 148) * scale)
        .frame(maxWidth: fillsWidth ? .infinity : nil)
        .frame(minHeight: max(55, 55 * scale))
        .padding(.horizontal, -stylePadding.width)
        .padding(.vertical, -stylePadding.height)
    }

    private func content(wraps: Bool) -> some View {
        HStack(spacing: 8) {
            if isLoading {
                ProgressView().tint(theme.colors.whiteText.color)
            } else {
                // RN's train.ios.png box, so the title keeps its full size beside it
                Image(systemName: "train.side.front.car")
                    .resizable()
                    .fontWeight(.semibold)
                    .scaledToFit()
                    .frame(width: 22.5, height: 14)
                    .scaleEffect(x: layoutDirection == .rightToLeft ? -1 : 1)
                    .accessibilityHidden(true)
                Text(Localized.string("ride.startRide"))
                    .font(theme.buttonFont(size: 18))
                    .multilineTextAlignment(.center)
                    .lineLimit(wraps ? nil : 1)
                    .fixedSize(horizontal: !wraps, vertical: true)
            }
        }
    }
}

/// `train-info-button.tsx`: opens the train's composition (accessible, bike and quiet cars); dimmed without data.
struct TrainInfoButton: View {
    let hasWagonData: Bool
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        FloatingIconButton(action: action) {
            // Thin, like the stroke of RN's info.circle.png
            Image(systemName: "info.circle")
                .font(.system(size: 22, weight: .thin))
                .frame(width: 24, height: 24)
                .foregroundStyle(theme.colors.text)
                // Dims only the icon, so the button surface stays opaque over the route
                .opacity(hasWagonData ? 1 : 0.4)
        }
        .accessibilityLabel(Localized.string("routeDetails.trainInformation"))
        .accessibilityHint(hasWagonData ? "" : Localized.string("routeDetails.noTrainDetails"))
        .accessibilityIdentifier("train-info-button")
    }
}

/// `voucher-button.tsx`: orders, or shows the ordered, Jerusalem entry voucher for the route's Yitzhak Navon train.
struct VoucherButton: View {
    let state: VoucherButtonState
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        FloatingIconButton(action: action) {
            Image(systemName: "ticket")
                .resizable()
                .scaledToFit()
                // Light, closer to station-ticket.png's thin outline at this size
                .fontWeight(.light)
                .frame(width: 26, height: 26)
                .foregroundStyle(iconColor)
                .opacity(state.isSoldOut && !state.isBooked ? 0.4 : 1)
        }
        .accessibilityLabel(state.accessibilityLabel)
        .accessibilityHint(Localized.string(state.isBooked ? "voucher.show" : "voucher.book"))
        .accessibilityIdentifier("voucher-button")
    }

    private var iconColor: DynamicColor {
        if state.isBooked { return theme.colors.greenText }
        if state.isLow { return theme.colors.error }
        return theme.colors.text
    }
}

/// What the voucher button shows for its train
struct VoucherButtonState: Hashable {
    var title: String
    var bookedPassengers: Int?
    var isSoldOut = false
    var isLow = false
    var remaining: Int?

    var isBooked: Bool { bookedPassengers != nil }

    var accessibilityLabel: String {
        let availability: String? =
            if let bookedPassengers { Localized.plural("voucher.booked", count: bookedPassengers) }
            else if isSoldOut { Localized.string("voucher.soldOut") }
            else if let remaining { Localized.string(isLow ? "voucher.almostSoldOut" : "voucher.seatsAvailable", remaining) }
            else { nil }
        return [title, availability].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The square glass buttons beside Start Ride, tinted like the system's tertiary background
private struct FloatingIconButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let size = floatingButtonSize(dynamicTypeSize)
        let insets = SystemGlassButton.insets(.regular)
        Button(action: action) {
            label
                .frame(width: size - 2 * insets.width, height: size - 2 * insets.height)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.roundedRectangle(radius: 16))
        .controlSize(.regular)
        .tint(Color(uiColor: .tertiarySystemBackground))
    }
}

/// Why Start Ride is off, checked in this order; nil when it's on
enum StartRideBlock: Identifiable {
    case activitiesDisabled, past, future

    var id: Self { self }

    var title: String {
        switch self {
        case .activitiesDisabled: Localized.string("ride.liveActivitiesDisabledTitle")
        case .past: Localized.string("ride.rideInPastAlert")
        case .future: Localized.string("ride.rideInFutureAlert")
        }
    }

    var message: String? {
        self == .activitiesDisabled ? Localized.string("ride.liveActivitiesDisabledMessage") : nil
    }

    var telemetryReason: String {
        switch self {
        case .activitiesDisabled: "Live Activities disabled"
        case .past: "Route in past"
        case .future: "Route in future"
        }
    }

    @MainActor
    static func of(_ route: RouteItem, ride: RideSession, now: Date = .now) -> StartRideBlock? {
        if !ride.canRunLiveActivities || !(ride.authorization?.areActivitiesEnabled ?? true) { return .activitiesDisabled }
        if ClockFormat.isRouteInThePast(arrivalTime: route.arrivalTime, delayMinutes: route.delay, now: now) {
            return .past
        }
        // Only from an hour before the (delayed) departure
        let delayedDeparture = route.departureTime.addingTimeInterval(TimeInterval(route.delay) * 60)
        if delayedDeparture.timeIntervalSince(now) / 60 > 60 { return .future }
        return nil
    }
}
