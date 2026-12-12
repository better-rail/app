import BetterRailKit
import BetterRailUI
import SwiftUI

/// `settings-privacy-screen.tsx`: the privacy policy, the telemetry opt-out (hidden from TestFlight testers) and
/// "Delete Local Data", which asks first.
struct PrivacySettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var isBetaTester = false
    @State private var confirmsDelete = false

    var body: some View {
        PrivacySettingsContent(
            showsTelemetry: !isBetaTester,
            disableTelemetry: Binding(
                get: { environment.settings.flags.disableTelemetry ?? false }, set: setDisableTelemetry),
            openPolicy: { InAppBrowser.open(Localized.string("settings.privacyPolicyLink")) },
            deleteAllData: { confirmsDelete = true }
        )
        .legacyOpaqueNavigationBar(title: Localized.string("settings.privacy"))
        .task { isBetaTester = await AppInfo.isTestFlight() }
        .alert(Localized.string("settings.deleteAllData"), isPresented: $confirmsDelete) {
            Button(Localized.string("common.cancel"), role: .cancel) {}
            Button(Localized.string("common.ok"), role: .destructive) {
                // A failed step stays pending and finishes on the next launch
                Task { try? await environment.deleteAllData() }
            }
        } message: {
            Text(Localized.string("settings.deleteAllDataConfirm"))
        }
    }

    /// The event goes out while telemetry is still on; turning it back on starts the SDKs again
    private func setDisableTelemetry(_ disabled: Bool) {
        environment.telemetry.track(disabled ? "telemetry_disabled" : "telemetry_enabled")
        try? environment.settings.setDisableTelemetry(disabled)
        environment.telemetry.setEnabled(!disabled)
    }
}

struct PrivacySettingsContent: View {
    var showsTelemetry = true
    @Binding var disableTelemetry: Bool
    var openPolicy: () -> Void = {}
    var deleteAllData: () -> Void = {}

    var body: some View {
        SettingsPage(padsBottom: true) {
            SettingsGroup {
                SettingRow(
                    title: Localized.string("settings.privacyPolicy"), isFirst: true, identifier: "settings-privacy-policy",
                    action: openPolicy)
                if showsTelemetry {
                    SettingToggleRow(
                        title: Localized.string("settings.disableTelemetry"), identifier: "settings-disable-telemetry",
                        isOn: $disableTelemetry)
                }
            }
            SettingsGroup {
                SettingRow(
                    title: Localized.string("settings.deleteAllData"), isFirst: true, identifier: "settings-delete-all-data",
                    action: deleteAllData)
            }
        }
    }
}

#Preview("Privacy") {
    @Previewable @State var disabled = false
    NavigationStack {
        PrivacySettingsContent(disableTelemetry: $disabled).legacyOpaqueNavigationBar(title: "Privacy")
    }
    .appLanguage(.hebrew)
}
