import BetterRailKit
import BetterRailUI
import SwiftUI

/// `force-update-screen.tsx`: replaces the whole app while the `force-app-update` flag's version is above this one.
struct ForceUpdateScreen: View {
    static let storeURL = URL(string: "https://apps.apple.com/app/better-rail/id1562982976")!

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL

    var body: some View {
        ForceUpdateContent {
            environment.telemetry.track("force_update_store_press")
            openURL(Self.storeURL)
        }
    }
}

struct ForceUpdateContent: View {
    let update: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            Text(verbatim: "🚂")
                .font(.system(size: 64))
                .padding(.bottom, Spacing[2])
                .accessibilityHidden(true)
            Text(Localized.string("forceUpdate.title"))
                .font(.heebo(24, weight: .bold))
                .foregroundStyle(theme.colors.text)
                .multilineTextAlignment(.center)
            Text(Localized.string("forceUpdate.description"))
                // Heebo's own line height is RN's 24pt here
                .font(.heebo(16))
                .foregroundStyle(theme.colors.text)
                .multilineTextAlignment(.center)
            Button(Localized.string("forceUpdate.button"), action: update)
                .buttonStyle(.themedGlass())
        }
        .dynamicTypeSize(...Typography.maxDynamicTypeSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, Spacing[4])
        .background(theme.colors.background)
    }
}

#Preview {
    ForceUpdateContent {}
        .appLanguage(.hebrew)
}
