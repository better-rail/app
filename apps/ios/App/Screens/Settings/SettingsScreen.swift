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

/// `settings-screen.tsx`: the settings list. The modal host adds RN's close button. In the split settings it's the list beside the page, and picking a page shows it there.
struct SettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(Router.self) private var router
    @Environment(\.appLanguage) private var language
    @Environment(\.requestReview) private var requestReview
    @Environment(\.settingsSplit) private var split
    @State private var isBetaTester = false

    var body: some View {
        SettingsContent(
            language: language, accentTheme: environment.settings.settings.accentTheme,
            showsWidgetGuide: showsWidgetGuide, isBetaTester: isBetaTester, selected: split?.selected,
            open: open,
            openWidgetGuide: { router.open(.widgetOnboarding(step: nil)) },
            rate: rate,
            openSocial: openSocial,
            testArrivalAlarm: { Task { await environment.arrivalAlarms.scheduleTestAlarm(seconds: 10) } }
        )
        .legacyOpaqueNavigationBar(title: Localized.string("settings.title"))
        .task { isBetaTester = await AppInfo.isTestFlight() }
    }

    private var showsWidgetGuide: Bool { language != .arabic }

    /// Pushed in the stack; in the split settings, shown beside the list in place of the open page
    private func open(_ page: AppScreen.Settings) {
        if let split { split.select(page) } else { router.open(.settings(page)) }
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
    var language = AppLanguage.hebrew
    var accentTheme = AccentTheme.default
    var showsWidgetGuide = true
    var isBetaTester = false
    /// The page beside the list in the split settings
    var selected: AppScreen.Settings?
    var open: (AppScreen.Settings) -> Void = { _ in }
    var openWidgetGuide: () -> Void = {}
    var rate: () -> Void = {}
    var openSocial: (SocialNetwork) -> Void = { _ in }
    var testArrivalAlarm: () -> Void = {}

    @Environment(\.appTheme) private var theme

    var body: some View {
        SettingsPage {
        SettingsGroup { appRow }
        SettingsGroup {
            pageRow(
                .language, isFirst: true, detail: LanguageSettingsContent.languages.first { $0.0 == language }?.1,
                identifier: "settings-language")
            pageRow(.uiSettings, detail: Localized.string(accentTheme.labelKey), identifier: "settings-appearance")
        }
        SettingsGroup {
            pageRow(.live, isFirst: true, identifier: "settings-live")
            if showsWidgetGuide {
                SettingRow(
                    title: Localized.string("settings.widget"), icon: .widget, identifier: "settings-widget",
                    action: openWidgetGuide)
            }
        }
        SettingsGroup {
            pageRow(.tipJar, isFirst: true, identifier: "settings-tip-jar")
            shareRow
            SettingRow(title: Localized.string("settings.rateIOS"), icon: .rate, identifier: "settings-rate", action: rate)
        }
        #if DEBUG
        if !ProcessInfo.processInfo.isiOSAppOnMac {
            SettingsGroup {
                SettingRow(
                    title: "Test arrival alarms (10s, 40s)", icon: SettingsIcon(symbol: "alarm.waves.left.and.right", color: .red),
                    isFirst: true, action: testArrivalAlarm)
                SettingRow(
                    title: "Test Live Activity (local)", icon: SettingsIcon(symbol: "bolt.fill", color: .purple),
                    action: DebugLiveActivity.start)
            }
        }
        #endif
        socialLinks
        }
    }

    private func pageRow(
        _ page: AppScreen.Settings, isFirst: Bool = false, detail: String? = nil, identifier: String
    ) -> some View {
        SettingRow(
            title: page.title, icon: page.icon, detail: detail, isFirst: isFirst,
            trailing: selected == nil ? .chevron : .none, isSelected: selected == page, identifier: identifier
        ) { open(page) }
    }

    /// The app icon, name and version, leading to About
    private var appRow: some View {
        Button { open(.about) } label: {
            HStack(spacing: Spacing[3]) {
                BrandImage.appIcon.image
                    .resizable()
                    .frame(width: 58, height: 58)
                    .clipShape(.rect(cornerRadius: 13, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(theme.colors.separator, lineWidth: 0.5)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Better Rail")
                        .font(theme.subheadingFont(size: 20, weight: .semibold))
                        .foregroundStyle(theme.colors.text)
                    versionText
                }
                Spacer(minLength: 0)
                SettingRowTrailingMark(trailing: selected == nil ? .chevron : .none)
            }
            .padding(12)
            .contentShape(.rect)
        }
        .buttonStyle(SettingRowButtonStyle(isSelected: selected == .about))
        .accessibilityElement(children: .combine)
        .accessibilityHint(Localized.string("settings.about"))
        .accessibilityAddTraits(selected == .about ? .isSelected : [])
        .accessibilityIdentifier("settings-about")
    }

    /// `shareApp`: the app's pitch and the website, with "Better Rail" as the subject
    private var shareRow: some View {
        let message = Localized.string("settings.shareMessage")
        return VStack(spacing: 0) {
            SettingsRowSeparator(leadingInset: SettingsIcon.separatorInset)
            ShareLink(
                item: "\(message) \(WebLinks.websiteOrigin)/", subject: Text(verbatim: "Better Rail"),
                preview: SharePreview(message)
            ) {
                SettingRowLabel(title: Localized.string("settings.share"), icon: .share) { EmptyView() }
            }
            .buttonStyle(SettingRowButtonStyle())
            .accessibilityIdentifier("settings-share")
        }
    }

    private var versionText: some View {
        Text(verbatim: "\(isBetaTester ? "Beta " : "")v\(AppInfo.version) (Build \(AppInfo.build))")
            .font(isBetaTester ? .system(size: 14, weight: .medium) : theme.labelFont(size: 14))
            .foregroundStyle(isBetaTester ? Color(uiColor: .systemOrange) : theme.colors.dim.color)
    }

    private var socialLinks: some View {
        HStack(spacing: Spacing[4]) {
            socialButton(.discord, icon: SocialIcon.discord, label: "Discord")
            socialButton(.x, icon: SocialIcon.x, label: "X")
        }
        .frame(maxWidth: .infinity)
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
