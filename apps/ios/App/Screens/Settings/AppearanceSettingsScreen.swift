import BetterRailKit
import BetterRailUI
import SwiftUI
import UIKit

/// `settings-ui-screen.tsx`: the route card preview with the train info switch, the theme picker, background pattern
/// and color scheme, and the hour scrubber. The page previews the theme's background behind it.
struct AppearanceSettingsScreen: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let settings = environment.settings.settings
        AppearanceSettingsContent(
            showRouteCardHeader: binding(settings.showRouteCardHeader, set: setRouteCardHeader),
            accentTheme: binding(settings.accentTheme, set: setAccentTheme),
            showThemeBackground: binding(settings.showThemeBackground, set: setThemeBackground),
            colorScheme: binding(settings.colorScheme, set: setColorScheme),
            showHourIndex: binding(settings.showHourIndex, set: setHourIndex)
        )
        .legacyOpaqueNavigationBar(title: Localized.string("settings.uiSettings"))
    }

    private func binding<T>(_ value: T, set: @escaping @MainActor (T) -> Void) -> Binding<T> {
        Binding(get: { value }, set: set)
    }

    private var telemetry: Telemetry { environment.telemetry }

    private func update(_ body: (inout AppSettings) -> Void) {
        try? environment.settings.update(body)
    }

    private func setRouteCardHeader(_ show: Bool) {
        telemetry.track(show ? "route_card_header_enabled" : "route_card_header_disabled", ["source": "settings"])
        telemetry.setUserProperty("route_card_header_enabled", show ? "true" : "false")
        withAnimation(.easeInOut(duration: 0.3)) { update { $0.showRouteCardHeader = show } }
    }

    private func setHourIndex(_ show: Bool) {
        telemetry.track(show ? "hour_index_enabled" : "hour_index_disabled", ["source": "settings"])
        telemetry.setUserProperty("hour_index_enabled", show ? "true" : "false")
        update { $0.showHourIndex = show }
    }

    private func setColorScheme(_ preference: ColorSchemePreference) {
        let previous = environment.settings.settings.colorScheme
        guard preference != previous else { return }
        update { $0.colorScheme = preference }
        // The system's appearance, not the app's override (RN's Appearance.getColorScheme)
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        let system = scene?.screen.traitCollection.userInterfaceStyle
        telemetry.track(
            "color_scheme_changed",
            [
                "source": "settings", "previous_preference": previous.rawValue,
                "color_scheme_preference": preference.rawValue,
                "color_scheme": system == .dark ? "dark" : system == .light ? "light" : "unspecified",
            ])
    }

    private func setAccentTheme(_ accent: AccentTheme) {
        let previous = environment.settings.settings.accentTheme
        guard accent != previous else { return }
        update { $0.accentTheme = accent }
        telemetry.track(
            "accent_theme_changed", ["source": "settings", "previous_theme": previous.rawValue, "accent_theme": accent.rawValue])
        telemetry.setUserProperty("accent_theme", accent.rawValue)
    }

    private func setThemeBackground(_ show: Bool) {
        telemetry.track(
            show ? "theme_background_enabled" : "theme_background_disabled",
            ["source": "settings", "accent_theme": environment.settings.settings.accentTheme.rawValue])
        telemetry.setUserProperty("theme_background_enabled", show ? "true" : "false")
        update { $0.showThemeBackground = show }
    }
}

struct AppearanceSettingsContent: View {
    @Binding var showRouteCardHeader: Bool
    @Binding var accentTheme: AccentTheme
    @Binding var showThemeBackground: Bool
    @Binding var colorScheme: ColorSchemePreference
    @Binding var showHourIndex: Bool

    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        SettingsPage(showsThemeBackground: showThemeBackground) {
            SettingsGroupTitle(text: Localized.string("settings.routeCard"))
            SettingsGroup {
                RouteCardPreview(showTrainInfo: showRouteCardHeader)
                SettingToggleRow(
                    title: Localized.string("settings.showRouteCardHeader"), identifier: "settings-show-train-info",
                    isOn: $showRouteCardHeader)
            }

            SettingsGroupTitle(text: Localized.string("settings.accentTheme"))
            SettingsGroup {
                AccentThemePicker(selection: $accentTheme)
                SettingToggleRow(
                    title: Localized.string("settings.themeBackground"), identifier: "settings-show-theme-background",
                    isOn: $showThemeBackground)
                // The public themes have no alternate time font, so RN's time font picker never shows
                SettingsRowSeparator()
                SettingsMenuPickerRow(
                    label: Localized.string("settings.colorScheme"), selection: $colorScheme,
                    options: [
                        (.automatic, Localized.string("settings.colorSchemeAutomatic")),
                        (.light, Localized.string("settings.colorSchemeLight")),
                        (.dark, Localized.string("settings.colorSchemeDark")),
                    ],
                    identifier: "color-scheme-picker")
            }

            SettingsGroupTitle(text: Localized.string("settings.routeList"))
            SettingsGroup {
                SettingToggleRow(
                    title: Localized.string("settings.showHourIndex"), isFirst: true,
                    identifier: "settings-show-hour-index", isOn: $showHourIndex)
            }
        }
    }
}

/// `RouteCardPreview` in its clipped frame, which grows by the train info header over 300 ms
private struct RouteCardPreview: View {
    let showTrainInfo: Bool

    @Environment(\.appTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // RN's RouteCardHeight / RouteCardHeightWithHeader, taller once the font scale passes 1.1
        let tall = Typography.fontScale(dynamicTypeSize) > 1.1
        let cardHeight: CGFloat = (showTrainInfo ? 95 : 75) + (tall ? 10 : 0)
        RouteCard(route: Self.route(), showTrainInfo: showTrainInfo, cardBackground: theme.colors.background)
            .padding(Spacing[3])
            .frame(height: cardHeight + Spacing[3] * 2, alignment: .top)
            .clipped()
            .accessibilityElement(children: .combine)
    }

    /// Leaves now, 26 minutes, train 364 from platform 3 (built per render, so the duration follows the language)
    private static func route() -> RouteItem {
        let now = Date.now
        let arrival = now.addingTimeInterval(26 * 60)
        let train = Train(
            trainNumber: 364, originStationId: 1, destinationStationId: 2, departureTime: now, departureTimeString: "",
            arrivalTime: arrival, arrivalTimeString: "", originPlatform: 3, destinationPlatform: 2)
        return RouteItem(
            departureTime: now, departureTimeString: "", arrivalTime: arrival, arrivalTimeString: "", trains: [train])
    }
}

extension AccentTheme {
    /// The theme's name in the picker
    var labelKey: String {
        switch self {
        case .default: "settings.accentThemeDefault"
        case .telAviv: "settings.accentThemeTelAviv"
        case .jerusalem: "settings.accentThemeJerusalem"
        case .haifa: "settings.accentThemeHaifa"
        }
    }
}

/// `accent-theme-picker.tsx`: the public themes as a row of swatches, the selected one ringed in its own primary color.
private struct AccentThemePicker: View {
    @Binding var selection: AccentTheme

    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(AccentTheme.allCases, id: \.self) { accent in
                option(accent)
            }
        }
        .padding(.top, Spacing[3])
        .padding(.bottom, Spacing[2])
        .padding(.horizontal, Spacing[2])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("accent-theme-picker")
    }

    private func option(_ accent: AccentTheme) -> some View {
        let selected = accent == selection
        let label = Localized.string(accent.labelKey)
        return Button { selection = accent } label: {
            VStack(spacing: Spacing[2]) {
                // A 2.5pt ring 3pt off the swatch
                ThemeSwatch(accent: accent)
                    .padding(5.5)
                    .overlay {
                        Circle().strokeBorder(
                            selected ? AppTheme(accent: accent).colors.primary : theme.colors.transparent, lineWidth: 2.5)
                    }
                Text(label)
                    .font(theme.labelFont(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? theme.colors.text : theme.colors.label)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.unstyled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("accent-theme-\(accent.rawValue)")
    }
}

/// The illustrated swatch, or the theme's two accents split diagonally where it has none
private struct ThemeSwatch: View {
    let accent: AccentTheme

    @Environment(\.appTheme) private var theme
    @Environment(\.displayScale) private var displayScale

    private let size: CGFloat = 44

    var body: some View {
        Group {
            if let image = ThemeArt.swatch(accent) {
                Image(uiImage: image)
                    .resizable()
                    .overlay { Circle().strokeBorder(theme.colors.separator, lineWidth: 1 / displayScale) }
            } else {
                let colors = AppTheme(accent: accent).colors
                HStack(spacing: 0) {
                    colors.primary.color
                    colors.secondary.color
                }
                .rotationEffect(.degrees(-45))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}

#Preview("Appearance") {
    @Previewable @State var header = false
    @Previewable @State var accent = AccentTheme.default
    @Previewable @State var background = true
    @Previewable @State var scheme = ColorSchemePreference.automatic
    @Previewable @State var hourIndex = false
    NavigationStack {
        AppearanceSettingsContent(
            showRouteCardHeader: $header, accentTheme: $accent, showThemeBackground: $background, colorScheme: $scheme,
            showHourIndex: $hourIndex
        )
        .legacyOpaqueNavigationBar(title: "Appearance")
    }
    .appLanguage(.hebrew)
    .appTheme(accent, colorScheme: scheme)
}
