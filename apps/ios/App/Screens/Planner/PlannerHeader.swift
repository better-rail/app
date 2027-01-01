import BetterRailKit
import BetterRailUI
import SwiftUI

// `planner-screen-header.tsx`'s items, which sit in the planner's toolbar: the live ride chip, the upcoming voucher chip
// and settings. The updates button and the urgent announcement bar stay behind RN's kill switch
// (`HIDE_RAIL_SERVICE_UPDATES`); the "New" chip isn't ported, as it opens the live announcement onboarding, which
// MIGRATION_PLAN.md open question 4 leaves out.
//
// The chips draw their own glass: in a toolbar the system's glass button styles have no background.

/// The green "Live" chip while a ride runs; opens the active ride.
struct LiveRideChip: View {
    var action: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let fontScale = Typography.fontScale(dynamicTypeSize)
        Button(action: action) {
            HStack(spacing: layoutDirection == .rightToLeft ? Spacing[1] : Spacing[2]) {
                Image(systemName: "train.side.front.car")
                    .font(.system(size: 14, weight: .semibold))
                    .flipsForRightToLeftLayoutDirection(true)
                    .accessibilityHidden(true)
                Text(Localized.string("ride.live"))
                    .font(.heebo(16, weight: .medium))
                    .lineLimit(1)
                    .padding(.vertical, Spacing[1])
            }
            .foregroundStyle(.white)
            .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            // `GlassChipStyle`'s padding
            .padding(.horizontal, Spacing[3] * min(fontScale, 1.5))
            .padding(.vertical, fontScale > 1 ? fontScale : 0)
            .contentShape(.capsule)
            .glassEffect(.regular.tint(theme.colors.success.color).interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("live-ride-chip")
    }
}

/// `UpcomingVoucherChip`: a gold pill with the next Jerusalem voucher's departure; opens the voucher.
struct UpcomingVoucherChip: View {
    let voucher: Voucher
    let departure: String
    var action: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "ticket")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text(departure)
                    .font(.heebo(16, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .dynamicTypeSize(...Typography.maxDynamicTypeSize)
            }
            .foregroundStyle(theme.colors.voucherText)
            .padding(.vertical, 4 * min(Typography.fontScale(dynamicTypeSize), 1.3))
            .padding(.horizontal, Spacing[3])
            .contentShape(.capsule)
            .glassEffect(.regular.tint(theme.colors.voucherBackground.color).interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(Localized.string(VoucherHelpers.titleKey(fromStationId: voucher.fromStationId))), \(departure)")
        .accessibilityHint(Localized.string("voucher.show"))
        .accessibilityIdentifier("upcoming-voucher-chip")
    }
}

/// The settings gear, in the accent color at RN's 70% opacity.
struct PlannerSettingsButton: View {
    var action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) {
            // RN's 25pt settings.png, whose gear fills 23pt
            Image(systemName: "gearshape")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(theme.colors.accentText.color.opacity(0.7))
                .frame(width: 25, height: 25)
                .contentShape(.rect)
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.8))
        .accessibilityLabel(Localized.string("settings.title"))
        .accessibilityIdentifier("open-settings-button")
    }
}

extension Array where Element == Voucher {
    /// `useUpcomingVoucher`: the voucher for the live ride's train while one runs, else the next one, kept an hour past
    /// its arrival since delays push the real arrival past the scheduled one
    func plannerVoucher(rideRoute: RouteItem?, now: Date) -> Voucher? {
        if let rideRoute, let voucher = VoucherHelpers.routeVoucher(self, route: rideRoute) { return voucher }
        return upcomingVoucher(at: now.addingTimeInterval(-Self.arrivalGrace))
    }

    static var arrivalGrace: TimeInterval { 60 * 60 }
}

#Preview("Header chips") {
    let voucher = Voucher(
        confirmationCode: "123", trainNumber: 1, departureDate: "2026-12-12", departureTime: .now,
        arrivalTime: .now.addingTimeInterval(3600), fromStationId: 680, toStationId: 3700, passengers: 1, phone: "",
        createdAt: .now)
    GlassEffectContainer {
        HStack {
            LiveRideChip {}
            UpcomingVoucherChip(voucher: voucher, departure: "17:45") {}
            PlannerSettingsButton {}
        }
    }
    .padding()
    .appLanguage(.english)
}
