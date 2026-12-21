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
        case .notifications: NotificationsSetupScreen()
        case .notificationsStations: NotificationsSetupScreen(opensPickerOnAppear: true)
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
    @State private var notificationPermission: NotificationPermission?

    var body: some View {
        let followedCount = environment.settings.settings.stationAlerts.filter { environment.stations[$0.stationId] != nil }.count
        let alertsPaused = followedCount > 0 && notificationPermission != nil && notificationPermission != .granted
        SettingsContent(
            language: language, accentTheme: environment.settings.settings.accentTheme,
            stationAlertsCount: followedCount, stationAlertsPaused: alertsPaused,
            showsWidgetGuide: showsWidgetGuide, selected: split?.selected,
            open: { page in
                if page == .notifications {
                    environment.telemetry.track("station_alerts_settings_pressed", ["source": "settings"])
                }
                open(page)
            },
            openWidgetGuide: { router.open(.widgetOnboarding(step: nil)) },
            rate: rate,
            openSocial: openSocial,
            testArrivalAlarm: { Task { await environment.arrivalAlarms.scheduleTestAlarm(seconds: 10) } }
        )
        .readsNotificationPermission(into: $notificationPermission)
        .legacyOpaqueNavigationBar(title: Localized.string("settings.title"))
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
    var stationAlertsCount = 0
    var stationAlertsPaused = false
    var showsWidgetGuide = true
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
        SettingsGroup {
            pageRow(
                .language, isFirst: true, detail: LanguageSettingsContent.languages.first { $0.0 == language }?.1,
                identifier: "settings-language")
            pageRow(.uiSettings, detail: Localized.string(accentTheme.labelKey), identifier: "settings-appearance")
        }
        SettingsGroup {
            pageRow(.live, isFirst: true, identifier: "settings-live")
            stationAlertsRow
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
            pageRow(.about, identifier: "settings-about")
        }
        #if DEBUG
        if !ProcessInfo.processInfo.isiOSAppOnMac {
            SettingsGroup {
                SettingRow(
                    title: "Test arrival alarms (10s, 40s)", icon: .testAlarm,
                    isFirst: true, action: testArrivalAlarm)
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

    private var stationAlertsRow: some View {
        let statusText =
            if stationAlertsPaused {
                NativeStrings.string("stationAlerts.statusPaused")
            } else if stationAlertsCount > 0 {
                NativeStrings.plural("stationAlerts.stationCount", stationAlertsCount)
            } else {
                NativeStrings.string("stationAlerts.statusOff")
            }
        return SettingRow(
            title: AppScreen.Settings.notifications.title,
            icon: .stationAlerts,
            detail: stationAlertsPaused ? nil : statusText,
            trailing: selected == nil ? .chevron : .none,
            isSelected: selected == .notifications,
            identifier: "settings-station-alerts",
            accessibilityValue: statusText
        ) {
            open(.notifications)
        } accessory: {
            if stationAlertsPaused {
                Text(statusText)
                    .font(theme.labelFont(size: 16.5))
                    .foregroundStyle(theme.colors.error)
                    .lineLimit(1)
                    .padding(.trailing, Spacing[2])
            }
        }
    }

    /// `shareApp`: the app's pitch and the website, with "Better Rail" as the subject
    private var shareRow: some View {
        let message = Localized.string("settings.shareMessage")
        return VStack(spacing: 0) {
            SettingsRowSeparator()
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
