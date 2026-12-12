import BetterRailKit
import BetterRailUI
import SwiftUI

@main
struct BetterRailApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let page = SharedGallery.page {
                SharedGallery(page: page)
            } else {
                root
            }
            #else
            root
            #endif
        }
    }

    private var root: some View {
        AppRoot()
            .environment(delegate.environment)
            .environment(delegate.environment.router)
    }
}

/// Routes every incoming link into the environment: URLs (custom schemes and universal links), Handoff, and quick
/// actions tapped while the app runs.
private struct AppRoot: View {
    @Environment(AppEnvironment.self) private var environment
    @EnvironmentObject private var sceneDelegate: SceneDelegate

    var body: some View {
        let language = environment.language
        let settings = environment.settings.settings
        // A language switch rebuilds the hierarchy, so every string is looked up again in the new language
        content
            .id(language)
            .appLanguage(language)
            .appTheme(settings.accentTheme, colorScheme: settings.colorScheme)
            .onOpenURL { url in
                if let link = AppLink.parse(url.absoluteString) { environment.receive(link) }
            }
            .onContinueUserActivity(WebsiteActivity.activityType, perform: continueActivity)
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb, perform: continueActivity)
            .onAppear { sceneDelegate.onLink = { [environment] in environment.receive($0) } }
    }

    /// RN's `AppStack`: the force-update screen instead of the app while `force-app-update` asks for a newer version
    @ViewBuilder private var content: some View {
        if environment.featureFlags.isUpdateRequired(appVersion: AppEnvironment.appVersion) {
            ForceUpdateScreen()
        } else {
            RootView()
        }
    }

    private func continueActivity(_ activity: NSUserActivity) {
        let href = activity.userInfo?["href"] as? String
        if let link = AppLink.handoff(webpageURL: activity.webpageURL, href: href) { environment.receive(link) }
    }
}
