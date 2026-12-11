import AppIntents
import Foundation

/// Shows which language the system uses for an app's App Intent (Shortcuts, Siri) after an in-app switch.
struct SpikeLanguageIntent: AppIntent {
    static let title = LocalizedStringResource("intent.title", table: "SpikeStrings")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let process = Bundle.main.preferredLocalizations.first ?? "?"
        let text = String(localized: "intent.dialog", table: "SpikeStrings")
        return .result(dialog: IntentDialog(stringLiteral: "\(text) (process: \(process))"))
    }
}

struct SpikeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SpikeLanguageIntent(), phrases: ["Check \(.applicationName) language"],
            shortTitle: LocalizedStringResource("intent.title", table: "SpikeStrings"), systemImageName: "globe")
    }
}
