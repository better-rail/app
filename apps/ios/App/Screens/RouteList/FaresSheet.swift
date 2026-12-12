import BetterRailKit
import BetterRailUI
import SwiftUI

/// `fares-screen.tsx`: the route's ticket fares for the rider's passenger profile, from the server's snapshot of Israel
/// Railways' tariff. The chosen profile is remembered in settings.
struct FaresSheet: View {
    let originId: String?
    let destinationId: String?

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var language
    @State private var fare = QueryState<RouteFare?>()
    @State private var profiles = QueryState<[FareProfile]>()
    @State private var selections = 0

    private var fareKey: RouteFareKey? {
        guard let originId, !originId.isEmpty, let destinationId, !destinationId.isEmpty else { return nil }
        return RouteFareKey(originId: originId, destinationId: destinationId)
    }

    var body: some View {
        let profileList = (profiles.data ?? []).filter { !FareLogic.ridesFree($0) }
        let profileCode = environment.settings.settings.profileCode
        let selected =
            profileList.first { $0.id == profileCode }
            ?? profileList.first { $0.id == FareLogic.defaultProfileID }
        FaresSheetContent(
            state: state, profiles: profileList, selected: selected,
            onSelect: select, onRetry: retry)
            .haptic(.impactLight, trigger: selections)
            .task { await observeFare() }
            .task { await observeProfiles() }
            .onAppear {
                environment.telemetry.track(
                    "fares_opened", ["originId": originId ?? "", "destinationId": destinationId ?? ""])
            }
    }

    private var state: FaresSheetContent.State {
        // A disabled fare query (no stations) is idle: not loading, no fare
        let fareLoading = fareKey != nil && fare.data == nil && (fare.isFetching || fare.error == nil)
        let profilesLoading = profiles.data == nil && (profiles.isFetching || profiles.error == nil)
        if fareLoading || profilesLoading { return .loading }
        if let error = fare.error ?? profiles.error {
            // Only a connection the phone couldn't make is worth retrying; the server may simply have no tariff
            return .unavailable(offline: (error as? APIError)?.isConnectionError ?? false)
        }
        guard let routeFare = fare.data ?? nil else { return .noFare }
        return .fare(routeFare)
    }

    private func select(_ profile: FareProfile) {
        selections += 1
        try? environment.settings.update { $0.profileCode = profile.id }
        environment.telemetry.track("fare_profile_selected", ["profileId": profile.id])
    }

    private func retry() {
        selections += 1
        Task {
            if fare.error != nil, let fareKey {
                await environment.queryClient.invalidate(RouteFareKey.self) { $0 == fareKey }
            }
            if profiles.error != nil {
                await environment.queryClient.invalidate(FareProfilesKey.self) { _ in true }
            }
        }
    }

    private func observeFare() async {
        guard let key = fareKey else { return }
        let api = FaresAPI(client: environment.api)
        let observation = await environment.queryClient.observe(key, options: .fares) {
            try await api.getRouteFare(originId: key.originId, destinationId: key.destinationId)
        }
        for await state in observation { fare = state }
    }

    private func observeProfiles() async {
        let api = FaresAPI(client: environment.api)
        let observation = await environment.queryClient.observe(FareProfilesKey(), options: .fares) {
            try await api.getProfiles()
        }
        for await state in observation { profiles = state }
    }
}

struct FaresSheetContent: View {
    enum State {
        case loading
        case unavailable(offline: Bool)
        case noFare
        case fare(RouteFare)
    }

    let state: State
    let profiles: [FareProfile]
    let selected: FareProfile?
    let onSelect: (FareProfile) -> Void
    let onRetry: () -> Void

    @Environment(\.appTheme) private var theme
    @Environment(\.appLanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(text: Localized.string("fares.title"))
                .padding(.bottom, Spacing[3])

            profileMenu
                .padding(.bottom, Spacing[4])

            switch state {
            case .loading:
                ProgressView()
                    .controlSize(.large)
                    .tint(.gray)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing[6])
            case .unavailable(let offline):
                VStack(spacing: 0) {
                    message(offline ? "fares.connectionError" : "fares.unavailable")
                    if offline {
                        Button(action: onRetry) {
                            Text(Localized.string("common.tryAgain"))
                                .font(.heebo(16, weight: .medium))
                                .foregroundStyle(theme.colors.accentText)
                                .padding(Spacing[3])
                                .contentShape(.rect)
                        }
                        .buttonStyle(.unstyled)
                        .padding(.top, -Spacing[3] - Spacing[3])
                        .padding(.bottom, Spacing[4] - Spacing[3])
                    }
                }
                .frame(maxWidth: .infinity)
            case .noFare:
                message("fares.noFareForRoute")
            case .fare(let fare):
                prices(fare)
            }
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .padding(.top, Spacing[5])
        .padding(.horizontal, Spacing[4])
        .padding(.bottom, Spacing[4])
    }

    private func name(_ profile: FareProfile) -> String {
        let label = FareLogic.profileLabelKeys[profile.id].map { Localized.string($0) }
        return FareLogic.profileName(profile, language: language, label: label)
    }

    private var profileMenu: some View {
        let label = Localized.string("profileCodes.passengerProfile")
        let value = selected.map(name) ?? Localized.string("profileCodes.general")
        return Menu {
            Section(label) {
                ForEach(profiles) { profile in
                    Toggle(
                        isOn: Binding(get: { profile.id == selected?.id }, set: { _ in onSelect(profile) })
                    ) {
                        Text(name(profile))
                    }
                }
            }
        } label: {
            HStack(spacing: Spacing[3]) {
                Image(systemName: "person")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.blue.color)
                    .frame(width: 36, height: 36)
                    .background(Color(red: 0, green: 122 / 255, blue: 1, opacity: 0.12), in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.heebo(12.5, weight: .medium))
                        .foregroundStyle(theme.colors.label)
                        .lineLimit(1)
                        // RN's line heights (16, 22), tighter than Heebo's own
                        .frame(height: 16)
                    Text(value)
                        .font(.heebo(17, weight: .semibold))
                        .foregroundStyle(theme.colors.text)
                        .lineLimit(1)
                        .frame(height: 22)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Spacing[3])
            .frame(height: 64)
            .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 16, style: .continuous))
            .shadow(color: theme.colors.dim.color.opacity(0.2), radius: 0.25)
            .contentShape(.rect(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
        }
        .menuStyle(.button)
        .buttonStyle(.unstyled)
        .disabled(profiles.isEmpty)
    }

    private func message(_ key: String) -> some View {
        Text(Localized.string(key))
            .font(.heebo(16))
            .foregroundStyle(theme.colors.dim)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing[5])
    }

    @ViewBuilder private func prices(_ fare: RouteFare) -> some View {
        let discounted = FareLogic.discountedPrices(fare.prices, profile: selected)
        let rates = selected?.discounts ?? FarePrices(single: 0, daily: 0, monthly: 0)
        SheetSettingsGroup {
            PriceRow(
                label: Localized.string("fares.singleRide"), fullPrice: fare.prices.single, price: discounted.single,
                rate: rates.single, isFirst: true)
            PriceRow(
                label: Localized.string("fares.dailyPass"), fullPrice: fare.prices.daily, price: discounted.daily,
                rate: rates.daily)
            PriceRow(
                label: Localized.string("fares.monthlyPass"), fullPrice: fare.prices.monthly,
                price: discounted.monthly, rate: rates.monthly)
        }
        // The rail API's footnote reads as legalese and is also attached to monthly-only profiles, so it isn't shown
        if let selected, FareLogic.hasMonthlyOnlyDiscount(selected) { hint("fares.monthlyOnlyDiscount") }
        if selected?.discountAtTopUp ?? false { hint("fares.topUpDiscount") }
    }

    private func hint(_ key: String) -> some View {
        Text(Localized.string(key))
            .font(.heebo(14))
            .foregroundStyle(theme.colors.text)
            .opacity(0.8)
            .padding(.horizontal, Spacing[2])
            .padding(.top, -Spacing[2])
            .padding(.bottom, Spacing[4])
    }
}

private struct PriceRow: View {
    let label: String
    /// Before the profile's discount
    let fullPrice: Double
    let price: Double
    let rate: Double
    var isFirst = false

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let priceText = FareLogic.isFree(rate) ? Localized.string("fares.free") : FareLogic.formatPrice(price)
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.heebo(16.5)).foregroundStyle(theme.colors.text)
            Spacer(minLength: Spacing[2])
            HStack(alignment: .firstTextBaseline, spacing: Spacing[2]) {
                if rate > 0 {
                    Text(FareLogic.formatPrice(fullPrice))
                        .font(.heebo(14))
                        .strikethrough()
                        .foregroundStyle(theme.colors.dim)
                }
                Text(priceText).font(.heebo(18, weight: .bold)).foregroundStyle(theme.colors.text)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, Spacing[4])
        .overlay(alignment: .top) {
            if !isFirst { Rectangle().fill(theme.colors.background).frame(height: 1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(priceText)")
    }
}

#if DEBUG
#Preview("Fares") {
    let general = FareProfile(
        id: 0, name: FareLocalized(he: "כללי"), discounts: FarePrices(single: 0, daily: 0, monthly: 0))
    let senior = FareProfile(
        id: 4, name: FareLocalized(he: "אזרח ותיק"), discounts: FarePrices(single: 0.5, daily: 0.5, monthly: 0.5))
    FaresSheetContent(
        state: .fare(
            RouteFare(
                from: 3700, to: 680, distanceCode: 6, prices: FarePrices(single: 23.5, daily: 47, monthly: 553),
                updatedAt: "")), profiles: [general, senior], selected: senior, onSelect: { _ in }, onRetry: {}
    )
    .appLanguage(.hebrew)
}
#endif
