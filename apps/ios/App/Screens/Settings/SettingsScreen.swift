import BetterRailKit
import BetterRailUI
import StoreKit
import SwiftUI

/// The settings modal's screens (`app/settings`), each under the opaque themed bar of RN's settings stack.
struct SettingsRoute: View {
    let page: AppScreen.Settings?

    var body: some View {
        switch page {
        case nil: SettingsScreen()
        case .language: LanguageSettingsScreen()
        case .uiSettings: AppearanceSettingsScreen()
        case .live: LiveSettingsScreen()
        case .alarmSound: AlarmSoundSettingsScreen()
        case .privacy: PrivacySettingsScreen()
        case .about: AboutSettingsScreen()
        case .tipJar: TipJarScreen()
        }
    }
}

/// `settings-screen.tsx`: the settings list. The modal host adds RN's close button.
struct SettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.requestReview) private var requestReview
    @State private var isBetaTester = false

    var body: some View {
        SettingsContent(
            showsWidgetGuide: language != .arabic, isBetaTester: isBetaTester,
            open: { router.open(.settings($0)) },
            openWidgetGuide: { router.open(.widgetOnboarding(step: nil)) },
            rate: rate,
            openSocial: openSocial,
            testArrivalAlarm: { Task { await environment.arrivalAlarms.scheduleTestAlarm(seconds: 10) } }
        )
        .legacyOpaqueNavigationBar(title: Localized.string("settings.title"))
        .task { isBetaTester = await AppInfo.isTestFlight() }
    }

    /// `openStoreReviewPage`: the write-review page, or the in-app prompt when the App Store can't open
    private func rate() {
        Task {
            if await !UIApplication.shared.open(StoreReview.writeReviewURL) { requestReview() }
        }
    }

    private func openSocial(_ network: SocialNetwork) {
        environment.telemetry.track("social_link_press", ["source": "settings", "network": network.rawValue])
        Task {
            // open() fails when no app handles the scheme; the web page opens instead
            if await !UIApplication.shared.open(network.deepLink) {
                if network == .discord { await UIApplication.shared.open(network.webURL) } else { InAppBrowser.open(network.webURL) }
            }
        }
    }
}

/// `social-links.tsx`
enum SocialNetwork: String {
    case discord, x

    var deepLink: URL {
        switch self {
        case .discord: URL(string: "https://discord.gg/uJ65ABeQsh")!
        case .x: URL(string: "twitter://user?screen_name=better_rail")!
        }
    }

    var webURL: URL {
        switch self {
        case .discord: URL(string: "https://discord.gg/uJ65ABeQsh")!
        case .x: URL(string: "https://x.com/better_rail")!
        }
    }
}

struct SettingsContent: View {
    var showsWidgetGuide = true
    var isBetaTester = false
    var open: (AppScreen.Settings) -> Void = { _ in }
    var openWidgetGuide: () -> Void = {}
    var rate: () -> Void = {}
    var openSocial: (SocialNetwork) -> Void = { _ in }
    var testArrivalAlarm: () -> Void = {}

    @Environment(\.appTheme) private var theme

    var body: some View {
        SettingsPage {
            SettingsGroup {
                SettingRow(
                    title: Localized.string("settings.language"), icon: "💬", isFirst: true, trailing: .chevron,
                    identifier: "settings-language"
                ) { open(.language) }
                SettingRow(
                    title: Localized.string("settings.uiSettings"), icon: "🎨", trailing: .chevron,
                    identifier: "settings-appearance"
                ) { open(.uiSettings) }
            }
            SettingsGroup {
                SettingRow(
                    title: Localized.string("settings.live"), icon: "🚆", isFirst: true, trailing: .chevron,
                    identifier: "settings-live"
                ) { open(.live) }
            }
            SettingsGroup {
                SettingRow(
                    title: Localized.string("settings.tipJar"), icon: "💖", isFirst: true, trailing: .chevron,
                    identifier: "settings-tip-jar"
                ) { open(.tipJar) }
            }
            if showsWidgetGuide {
                SettingsGroup {
                    SettingRow(
                        title: Localized.string("settings.widget"), icon: "📱", isFirst: true,
                        identifier: "settings-widget", action: openWidgetGuide)
                }
            }
            SettingsGroup {
                shareRow
                SettingRow(title: Localized.string("settings.rateIOS"), icon: "⭐️", identifier: "settings-rate", action: rate)
                SettingRow(
                    title: Localized.string("settings.about"), icon: "ℹ️", trailing: .chevron, identifier: "settings-about"
                ) { open(.about) }
            }
            #if DEBUG
            if !ProcessInfo.processInfo.isiOSAppOnMac {
                SettingsGroup {
                    SettingRow(title: "Test arrival alarms (10s, 40s)", icon: "⏰", isFirst: true, action: testArrivalAlarm)
                    SettingRow(title: "Test Live Activity (local)", icon: "🚆", action: DebugLiveActivity.start)
                }
            }
            #endif
            versionText
            socialLinks
        }
    }

    /// `shareApp`: the app's pitch and the website, with "Better Rail" as the subject
    private var shareRow: some View {
        let message = Localized.string("settings.shareMessage")
        return ShareLink(
            item: "\(message) \(WebLinks.websiteOrigin)/", subject: Text(verbatim: "Better Rail"),
            preview: SharePreview(message)
        ) {
            SettingRowLabel(title: Localized.string("settings.share"), icon: "🕺") { EmptyView() }
        }
        .buttonStyle(SettingRowButtonStyle())
        .accessibilityIdentifier("settings-share")
    }

    private var versionText: some View {
        Text(verbatim: "Better Rail \(isBetaTester ? "Beta " : "")v\(AppInfo.version) (Build \(AppInfo.build))")
            .font(isBetaTester ? .system(size: 16, weight: .medium) : theme.labelFont(size: 16))
            .foregroundStyle(isBetaTester ? Color(uiColor: .systemOrange) : theme.colors.dim.color)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private var socialLinks: some View {
        HStack(spacing: Spacing[4]) {
            socialButton(.discord, icon: SocialIcon.discord, label: "Discord")
            socialButton(.x, icon: SocialIcon.x, label: "X")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing[3])
        .padding(.bottom, Spacing[4])
    }

    private func socialButton(_ network: SocialNetwork, icon: SVGPath, label: String) -> some View {
        Button { openSocial(network) } label: {
            icon
                .fill(Palette.lightGrey)
                .frame(width: 22, height: 22)
                .frame(width: 22 + Spacing[2], height: 22 + Spacing[2])
                .contentShape(.rect.inset(by: -8))
        }
        .buttonStyle(PressedOpacityButtonStyle(opacity: 0.5))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(.isLink)
    }
}

/// RN's `Pressable` with a pressed opacity
struct PressedOpacityButtonStyle: ButtonStyle {
    var opacity: Double

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? opacity : 1)
    }
}

#Preview("Settings") {
    NavigationStack {
        SettingsContent().legacyOpaqueNavigationBar(title: "Settings")
    }
    .appLanguage(.hebrew)
}
