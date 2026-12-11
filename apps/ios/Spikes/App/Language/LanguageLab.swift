import BetterRailKit
import BetterRailUI
import CoreLocation
import SwiftUI
import WidgetKit

/// The plan's in-app language switch: write `AppleLanguages`, then rebuild the root with the new locale and layout
/// direction (no process restart).
@Observable @MainActor
final class LanguageState {
    var language: AppLanguage = .launched
    /// Bumped on every switch, so the root's identity changes
    var generation = 0

    func switchTo(_ language: AppLanguage) {
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
        self.language = language
        generation += 1
        WidgetCenter.shared.reloadAllTimelines()
    }
}

struct LanguageLabRoot: View {
    @State private var state = LanguageState()

    var body: some View {
        NavigationStack {
            LanguageLab(state: state)
        }
        .environment(\.locale, state.language.locale)
        .environment(\.layoutDirection, state.language.layoutDirection)
        .id(state.generation)
    }
}

struct LanguageLab: View {
    let state: LanguageState
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var showAlert = false
    @State private var showDialog = false
    @State private var date = IsraelTime.calendar.date(bySettingHour: 15, minute: 5, second: 0, of: .now) ?? .now
    @State private var locationManager: CLLocationManager?

    private var language: AppLanguage { state.language }
    private var languageBundle: Bundle { LanguageBundle.bundle(for: language) }

    var body: some View {
        List {
            Section {
                Picker("Language", selection: Binding(get: { language }, set: { state.switchTo($0) })) {
                    Text("English").tag(AppLanguage.english)
                    Text("עברית").tag(AppLanguage.hebrew)
                }
                .pickerStyle(.segmented)
                row("app language / direction", "\(language.rawValue) / \(layoutDirection == .rightToLeft ? "RTL" : "LTR")")
            }

            Section("1. Strings: plan.title") {
                row("Localized.string (Bundle.module)", Localized.string("plan.title"))
                HStack {
                    caption("Text(LocalizedStringKey, bundle:)")
                    Spacer()
                    Text(LocalizedStringKey("plan.title"), tableName: "Localizable", bundle: Localized.bundle)
                }
                row(
                    "String(localized:bundle:locale:)",
                    String(
                        localized: String.LocalizationValue("plan.title"), table: "Localizable", bundle: Localized.bundle,
                        locale: language.locale))
                row("LocalizedStringResource(locale:)", resourceString("plan.title"))
                row(".lproj bundle: Localized.string", L("plan.title", language))
                row(".lproj bundle: plural", Localized.plural("voucher.forPassengers", count: 2, bundle: languageBundle))
                row("Bundle.module: plural", Localized.plural("voucher.forPassengers", count: 2))
                row(
                    ".lproj bundle: interpolated",
                    Localized.string("plan.rideTo", MockData.name(680, language), bundle: languageBundle))
            }

            Section("3. Station 3700") {
                row("name(in: AppLanguage(locale: .current))", MockData.name(3700, AppLanguage(locale: .current)))
                row("name(in: app language)", MockData.name(3700, language))
            }

            Section("4. Clock (15:05 Israel time)") {
                row("Locale.current", Locale.current.identifier)
                row("Locale.preferredLanguages[0]", Locale.preferredLanguages.first ?? "—")
                row("Bundle.main.preferredLocalizations[0]", Bundle.main.preferredLocalizations.first ?? "—")
                row("UserDefaults AppleLanguages[0]", UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? "—")
                row("device 24-hour", String(describing: ClockFormat.deviceUses24HourClock()))
                row("ClockFormat rule → 12-hour", String(language.uses12HourClock))
                row("ClockFormat.time", ClockFormat.time(date, use12Hour: language.uses12HourClock))
                HStack {
                    caption("Text(date, format:) (env locale)")
                    Spacer()
                    Text(date, format: .dateTime.weekday(.wide).hour().minute())
                }
            }

            Section("5. System UI") {
                Button("Alert with system Cancel") { showAlert = true }
                Button("Confirmation dialog") { showDialog = true }
                ShareLink(item: URL(string: "https://better-rail.co.il")!) { Text("Share sheet") }
                DatePicker("DatePicker", selection: $date)
                Button("Location permission prompt") {
                    let manager = CLLocationManager()
                    locationManager = manager
                    manager.requestWhenInUseAuthorization()
                }
                NavigationLink("Pushed screen (back button)") { PushedLabPage(language: language, searchable: false) }
                NavigationLink("Pushed screen (search)") { PushedLabPage(language: language, searchable: true) }
            }
        }
        .navigationTitle(L("settings.language", language))
        .toolbar { EditButton() }
        .alert(L("common.areYouSure", language), isPresented: $showAlert) {
            Button(role: .cancel) {}
            Button(L("common.ok", language)) {}
        }
        .confirmationDialog(L("common.areYouSure", language), isPresented: $showDialog, titleVisibility: .visible) {
            Button(L("common.delete", language), role: .destructive) {}
            Button(role: .cancel) {}
        }
        .onAppear {
            print("[spike] LanguageLab appeared: \(language.rawValue) \(layoutDirection == .rightToLeft ? "RTL" : "LTR")")
        }
    }

    private func resourceString(_ key: String) -> String {
        var resource = LocalizedStringResource(
            String.LocalizationValue(key), table: "Localizable", bundle: .atURL(Localized.bundle.bundleURL))
        resource.locale = language.locale
        return String(localized: resource)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            caption(title)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary)
    }
}

/// A pushed page: the system back button and the search field's system strings.
struct PushedLabPage: View {
    let language: AppLanguage
    let searchable: Bool
    @State private var query = ""

    var body: some View {
        if searchable {
            list.searchable(text: $query)
        } else {
            list
        }
    }

    private var list: some View {
        List {
            Text(L("plan.selectStation", language))
            Text(MockData.name(4600, language))
            Text(MockData.name(8600, language))
        }
        .navigationTitle(L("plan.selectStation", language))
    }
}
