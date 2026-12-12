import BetterRailKit
import BetterRailUI
import SwiftUI

/// `settings-tip-jar-screen.tsx`: four tips through StoreKit (`TipJar`), the running total, and a thank-you once a tip
/// is paid. Rows show only with the whole catalog and while no purchase sheet is up.
struct TipJarScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var isTestFlight = false
    @State private var toasts = ToastPresenter()
    @State private var showsThanks = false

    private var tipJar: TipJar { environment.tipJar }

    #if DEBUG
    private let isFixture = UserDefaults.standard.bool(forKey: "TipJarFixture")
    #else
    private let isFixture = false
    #endif

    var body: some View {
        let state = tipJar.state
        TipJarContent(
            offers: tipJar.offers, isUnavailable: state.isUnavailable,
            isLoading: !(state.connected && tipJar.offers.count == TipProducts.ids.count && !state.isPurchasing),
            canTip: state.canTip, isTestFlight: isTestFlight, totalTip: environment.settings.settings.tips.totalTip,
            tip: { id in
                guard !isFixture else { return }
                Task { await tipJar.requestTip(id) }
            }
        )
        .legacyOpaqueNavigationBar(title: Localized.string("settings.tipJar"))
        .toastHost(toasts)
        .task { isTestFlight = await AppInfo.isTestFlight() }
        .task { await loadCatalog() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await tipJar.loadOffers() } }
        }
        .onChange(of: tipJar.failureMessage) { _, failure in
            guard let failure else { return }
            toasts.show(Localized.string("settings.purchaseFailed"), message: failure.message, preset: .error)
            tipJar.failureMessage = nil
        }
        .onChange(of: state.showThanks, initial: true) { _, show in
            // RN's modal fades in over everything; the cover itself doesn't slide
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { showsThanks = show }
        }
        .fullScreenCover(isPresented: $showsThanks, onDismiss: { tipJar.dismissThanks() }) {
            TipThanksModal { showsThanks = false }
                .presentationBackground(.clear)
        }
    }

    /// Retries every 5 seconds while the catalog is incomplete (RN's `loadCatalog`)
    private func loadCatalog() async {
        #if DEBUG
        if isFixture {
            tipJar.showFixture()
            return
        }
        #endif
        while !Task.isCancelled {
            await tipJar.loadOffers()
            if !tipJar.offers.isEmpty { return }
            try? await Task.sleep(for: .seconds(5))
        }
    }
}

struct TipJarContent: View {
    let offers: [TipOffer]
    var isUnavailable = false
    var isLoading = false
    var canTip = true
    var isTestFlight = false
    var totalTip: Double = 0
    var tip: (String) -> Void = { _ in }

    @Environment(\.appTheme) private var theme

    /// By price, cheapest first
    private static let titles = ["settings.generousTip", "settings.amazingTip", "settings.massiveTip", "settings.hugeTip"]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(verbatim: "💖")
                    .font(.system(size: 68))
                    // RN's line box around the emoji is about 8pt taller than the system font's
                    .padding(.vertical, 4)
                    .padding(.bottom, Spacing[2])
                    .accessibilityHidden(true)
                Text(Localized.string("settings.tipJarTitle"))
                    .font(.heebo(21, weight: .medium))
                    .tracking(-0.35)
                    .padding(.bottom, Spacing[2])
                Text(Localized.string("settings.tipJarSubtitle"))
                    .font(.heebo(16.5))
                    .padding(.horizontal, Spacing[4] + 2)
                    .padding(.bottom, Spacing[4])
                if isTestFlight {
                    Text(Localized.string("settings.testflightMessage"))
                        .font(.heebo(16, weight: .medium))
                        .foregroundStyle(theme.colors.error)
                        .padding(.bottom, Spacing[4])
                }

                if isUnavailable {
                    Text(Localized.string("settings.purchasesUnavailable"))
                        .font(.heebo(16, weight: .medium))
                        .padding(.vertical, Spacing[4])
                        .padding(.horizontal, Spacing[4])
                } else if isLoading {
                    ProgressView()
                        .controlSize(.large)
                        .padding(.vertical, Spacing[5])
                } else {
                    ForEach(Array(offers.prefix(Self.titles.count).enumerated()), id: \.element.id) { index, offer in
                        TipRow(
                            title: Localized.string(Self.titles[index]), amount: offer.displayPrice, isEnabled: canTip
                        ) { tip(offer.id) }
                    }
                    if totalTip > 0, let first = offers.first {
                        Text(verbatim: "\(Localized.string("settings.totalTips")): \(Self.jsNumber(totalTip)) \(first.currencyCode == "ILS" ? "₪" : "$")")
                            .font(.heebo(16))
                            .padding(.top, Spacing[4])
                    }
                }
            }
            .foregroundStyle(theme.colors.text)
            .multilineTextAlignment(.center)
            .padding([.top, .horizontal], Spacing[4])
        }
        .background(theme.colors.background)
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    /// The total as JavaScript prints a number: no ".0" on whole amounts
    static func jsNumber(_ value: Double) -> String {
        value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }
}

/// A tip's title and its green price button
private struct TipRow: View {
    let title: String
    let amount: String
    let isEnabled: Bool
    let action: () -> Void

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack {
            Text(title).font(.heebo(16))
            Spacer(minLength: Spacing[2])
            Button(action: action) {
                Text(amount)
                    .font(.heebo(14, weight: .medium))
                    .foregroundStyle(theme.colors.whiteText)
                    // RN's transparent 1pt border adds to the padding
                    .frame(minWidth: 70 - (Spacing[3] + 1) * 2)
                    .padding(.horizontal, Spacing[3] + 1)
                    .padding(.vertical, Spacing[1] + 1)
                    .background(theme.colors.success, in: .rect(cornerRadius: 6))
                    .opacity(isEnabled ? 1 : 0.5)
            }
            .buttonStyle(PressedOpacityButtonStyle(opacity: 0.6))
            .disabled(!isEnabled)
            .accessibilityLabel(Text(verbatim: "\(title), \(amount)"))
        }
        .padding(.horizontal, Spacing[3])
        .padding(.vertical, Spacing[2] + 2)
        .background(theme.colors.secondaryBackground, in: .rect(cornerRadius: 10))
        .shadow(color: theme.colors.dim.color.opacity(0.2), radius: 0.5)
        .padding(.horizontal, Spacing[2])
        .padding(.bottom, Spacing[2])
    }
}

/// `tip-thanks-modal-native.tsx`: a card over a dimmed screen; tapping outside closes it too.
private struct TipThanksModal: View {
    let close: () -> Void

    @Environment(\.appTheme) private var theme
    @State private var isShown = false

    var body: some View {
        ZStack {
            Color.black.opacity(isShown ? 0.6 : 0)
                .ignoresSafeArea()
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            if isShown {
                // Scales in rather than fading: the card holds a glass button (glass-under-faded-ancestor)
                card.transition(.scale(scale: 0.9))
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 0.25)) { isShown = true } }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
    }

    private var card: some View {
        VStack(spacing: 0) {
            Text(verbatim: "🙏").font(.system(size: 72.5)).accessibilityHidden(true)
            Text(Localized.string("settings.thankYou"))
                .font(.heebo(22, weight: .bold))
                .padding(.bottom, Spacing[2])
                .accessibilityAddTraits(.isHeader)
            Text(Localized.string("settings.thankYouText"))
                .font(.heebo(18))
                .padding(.bottom, Spacing[3])
            Button(Localized.string("common.close"), action: close)
                .buttonStyle(.themedGlass())
        }
        .foregroundStyle(theme.colors.text)
        .multilineTextAlignment(.center)
        .padding(Spacing[6])
        .background(theme.colors.modalBackground, in: .rect(cornerRadius: 14))
        .shadow(color: Palette.black.color.opacity(0.45), radius: 4, y: 1)
        .padding(.horizontal, Spacing[4])
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

#Preview("Tip jar") {
    NavigationStack {
        TipJarContent(
            offers: [("1", "₪9.90"), ("2", "₪19.90"), ("3", "₪34.90"), ("4", "₪69.90")].map {
                TipOffer(id: "better_rail_tip_\($0.0)", price: 0, displayPrice: $0.1, currencyCode: "ILS")
            },
            totalTip: 29.8
        )
        .legacyOpaqueNavigationBar(title: "Tip Jar")
    }
    .appLanguage(.hebrew)
}
