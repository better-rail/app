import BetterRailKit
import BetterRailUI
import SwiftUI

/// The apps a bus line, a stop and the walk to it open in (the buses sheet). The buses sheet remembers the rider's
/// first pick in each; here they change it, or go back to being asked. RN has no such screen; the Android app's is in
/// `ui/settings`.
struct BusSettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let settings = environment.settings.settings
        BusSettingsContent(
            transitApp: Binding(
                get: { settings.busTransitApp },
                set: { app in
                    try? environment.settings.update { $0.busTransitApp = app }
                    environment.telemetry.track("bus_app_setting_changed", ["kind": "transit", "app": app?.rawValue ?? "ask"])
                }),
            mapsApp: Binding(
                get: { settings.busMapsApp },
                set: { app in
                    try? environment.settings.update { $0.busMapsApp = app }
                    environment.telemetry.track("bus_app_setting_changed", ["kind": "maps", "app": app?.rawValue ?? "ask"])
                })
        )
        .legacyOpaqueNavigationBar(title: NativeStrings.string("buses.settings.title"))
    }
}

struct BusSettingsContent: View {
    @Binding var transitApp: TransitApp?
    @Binding var mapsApp: MapsApp?

    @Environment(\.appTheme) private var theme

    var body: some View {
        let ask = NativeStrings.string("buses.settings.ask")
        SettingsPage {
            SettingsGroup {
                SettingsMenuPickerRow(
                    label: NativeStrings.string("buses.settings.transitApp"), selection: $transitApp,
                    options: [(nil, ask)] + TransitApp.allCases.map { (Optional($0), $0.title) },
                    identifier: "bus-transit-app-picker")
                SettingsRowSeparator()
                SettingsMenuPickerRow(
                    label: NativeStrings.string("buses.settings.mapsApp"), selection: $mapsApp,
                    options: [(nil, ask)] + MapsApp.allCases.map { (Optional($0), $0.title) },
                    identifier: "bus-maps-app-picker")
            }
            Text(NativeStrings.string("buses.settings.hint"))
                .font(theme.labelFont(size: 14))
                .foregroundStyle(theme.colors.label)
                .padding(.horizontal, Spacing[3])
        }
    }
}

#if DEBUG
#Preview("Bus settings") {
    @Previewable @State var transit: TransitApp? = .moovit
    @Previewable @State var maps: MapsApp?
    NavigationStack {
        BusSettingsContent(transitApp: $transit, mapsApp: $maps)
            .legacyOpaqueNavigationBar(title: "אוטובוסים")
    }
    .appLanguage(.hebrew)
}
#endif
