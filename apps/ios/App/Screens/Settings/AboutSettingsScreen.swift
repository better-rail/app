import BetterRailKit
import BetterRailUI
import SwiftUI

/// `settings-about-screen.tsx`: the app icon, what the app is and its version, feedback by mail, image credits, privacy and the
/// source code.
struct AboutSettingsScreen: View {
    @Environment(Router.self) private var router
    @State private var showsMailError = false
    @State private var isBetaTester = false

    var body: some View {
        AboutSettingsContent(
            isBetaTester: isBetaTester,
            sendFeedback: sendFeedback,
            openImageAttributions: { InAppBrowser.open("https://better-rail.co.il/image-attributions/") },
            openPrivacy: { router.open(.settings(.privacy)) },
            openSourceCode: { UIApplication.shared.open(URL(string: "https://github.com/guytepper/better-rail")!) }
        )
        .legacyOpaqueNavigationBar(title: Localized.string("settings.about"))
        .task { isBetaTester = await AppInfo.isTestFlight() }
        .alert(Localized.string("settings.feedbackMailError"), isPresented: $showsMailError) {
            Button(Localized.string("common.ok")) {}
        }
    }

    /// The mail app with RN's Hebrew subject; RN sends no body on iOS
    private func sendFeedback() {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "feedback@better-rail.co.il"
        components.queryItems = [URLQueryItem(name: "subject", value: "פידבק על Better Rail"), URLQueryItem(name: "body", value: "")]
        guard let url = components.url else { return }
        Task {
            if await !UIApplication.shared.open(url) { showsMailError = true }
        }
    }
}

struct AboutSettingsContent: View {
    var isBetaTester = false
    var sendFeedback: () -> Void = {}
    var openImageAttributions: () -> Void = {}
    var openPrivacy: () -> Void = {}
    var openSourceCode: () -> Void = {}

    @Environment(\.appTheme) private var theme

    var body: some View {
        SettingsPage(padsBottom: true, fillsHeight: true) {
            SettingsGroup {
                VStack(spacing: 0) {
                    BrandImage.appIcon.image
                        .resizable()
                        .frame(width: 120, height: 120)
                        .clipShape(.rect(cornerRadius: 20))
                        .shadow(color: Color(white: 0x22 / 255).opacity(0.25), radius: 4)
                        .padding(.bottom, Spacing[4])
                        .accessibilityHidden(true)
                    Text(Localized.string("settings.aboutText"))
                        .font(.heebo(18))
                        .foregroundStyle(theme.colors.text)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, Spacing[2])
                }
                .padding(Spacing[4])
            }
            SettingsGroup {
                SettingRow(
                    title: Localized.string("settings.feedback"), icon: .feedback, isFirst: true, identifier: "settings-feedback",
                    action: sendFeedback)
            }
            SettingsGroup {
                SettingRow(
                    title: Localized.string("settings.imageAttribution"), icon: .imageAttribution, isFirst: true,
                    identifier: "settings-image-attribution", action: openImageAttributions)
                SettingRow(
                    title: Localized.string("settings.privacy"), icon: .privacy, trailing: .chevron,
                    identifier: "settings-privacy", action: openPrivacy)
            }
            SettingsGroup {
                SettingRow(
                    title: Localized.string("settings.sourceCode"), icon: .sourceCode, isFirst: true, trailing: .externalLink,
                    identifier: "settings-source-code", action: openSourceCode)
            }
            Spacer(minLength: 0)
            // At the bottom of the page, on its background; TestFlight builds say Beta, in orange
            Text(verbatim: "\(isBetaTester ? "Beta " : "")v\(AppInfo.version) (Build \(AppInfo.build))")
                .font(isBetaTester ? .system(size: 14, weight: .medium) : theme.labelFont(size: 14))
                .foregroundStyle(isBetaTester ? Color(uiColor: .systemOrange) : theme.colors.dim.color)
                .frame(maxWidth: .infinity)
        }
    }
}

#Preview("About") {
    NavigationStack {
        AboutSettingsContent().legacyOpaqueNavigationBar(title: "About")
    }
    .appLanguage(.english)
}
