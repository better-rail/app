import BetterRailKit
import BetterRailUI
import SwiftUI

/// `settings-language-screen.tsx`: the four languages, each in its own name. Picking another asks first, then the root
/// rebuilds in it and returns to the planner (RN restarts). Tapping the current one five times asks the rider to relax.
struct LanguageSettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.appLanguage) private var current
    @State private var pending: AppLanguage?
    @State private var sameLanguageTaps = 0
    @State private var showsRelax = false

    var body: some View {
        LanguageSettingsContent(current: current) { language in
            if language == current {
                sameLanguageTaps += 1
                if sameLanguageTaps == 5 { showsRelax = true }
            } else {
                pending = language
            }
        }
        .legacyOpaqueNavigationBar(title: Localized.string("settings.language"))
        .haptic(.error, trigger: showsRelax) { $0 }
        .alert(
            Localized.string("settings.languageChangeAlertTitle"),
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { language in
            Button(Localized.string("common.cancel"), role: .cancel) {}
            Button(Localized.string("common.ok")) { try? environment.settings.setLanguage(language) }
        } message: { _ in
            Text(Localized.string("settings.languageChangeAlertMessage"))
        }
        .alert(Localized.string("common.relax"), isPresented: $showsRelax) {
            Button(Localized.string("common.ok")) {}
        }
    }
}

struct LanguageSettingsContent: View {
    let current: AppLanguage
    let choose: (AppLanguage) -> Void

    /// RN's order and names
    private static let languages: [(AppLanguage, String)] = [
        (.hebrew, "עברית"), (.arabic, "العربية"), (.english, "English"), (.russian, "Русский"),
    ]

    var body: some View {
        SettingsPage {
            SettingsGroup {
                ForEach(Array(Self.languages.enumerated()), id: \.offset) { index, item in
                    SettingRow(
                        title: item.1, isFirst: index == 0, trailing: item.0 == current ? .checkmark : .none,
                        identifier: "language-option-\(item.0.rawValue)"
                    ) { choose(item.0) }
                }
            }
        }
    }
}

#Preview("Language") {
    NavigationStack {
        LanguageSettingsContent(current: .hebrew) { _ in }.legacyOpaqueNavigationBar(title: "App Language")
    }
    .appLanguage(.hebrew)
}
