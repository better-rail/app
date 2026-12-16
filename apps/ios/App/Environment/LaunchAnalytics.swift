import BetterRailKit
import BetterRailUI
import Foundation
import UIKit
import WidgetKit

/// The person properties RN sets at launch: the language, device locale, API, font scale, appearance and placed
/// widgets (`_layout.tsx`, `i18n.ts`, `theme/index.ts`, `rail-api.ts`, `setup-root-store.ts`, `widget-helpers.ts`).
@MainActor
enum LaunchAnalytics {
    /// Sets the launch properties, then sends what changed (`trackInstalledWidgets().finally(identifyPosthogUser)`)
    static func send(telemetry: Telemetry, settings: AppSettings, language: AppLanguage) async {
        telemetry.setUserProperties([
            "user_locale": language.rawValue,
            "device_locale": deviceLocale,
            "rail_api": "server",
            "font_scale": fontScale(UIApplication.shared.preferredContentSizeCategory),
        ])
        telemetry.setTag(language.rawValue, key: "user_locale")
        if let families = await installedWidgetFamilies() {
            telemetry.setUserProperties(WidgetHelpers.installedWidgetProperties(families: families))
        }
        telemetry.identify()
        syncAppearance(telemetry: telemetry, settings: settings)
    }

    /// `applyColorScheme` and `applyTheme`: the scheme in use, the rider's preference and the accent theme
    static func syncAppearance(telemetry: Telemetry, settings: AppSettings) {
        let scheme: String =
            switch settings.colorScheme {
            case .automatic: systemColorScheme
            case .light: "light"
            case .dark: "dark"
            }
        telemetry.syncUserProperties([
            "color_scheme": scheme, "color_scheme_preference": settings.colorScheme.rawValue,
            "accent_theme": settings.accentTheme.rawValue,
        ])
    }

    /// `RNBetterRail.getInstalledWidgets`: each placed widget's family, by RN's names; nil when the lookup fails
    static func installedWidgetFamilies() async -> [String]? {
        guard let widgets = try? await WidgetCenter.shared.currentConfigurations() else { return nil }
        return widgets.map { widget in
            switch widget.family {
            case .systemSmall: "small"
            case .systemMedium: "medium"
            case .systemLarge: "large"
            case .accessoryCircular: "accessoryCircular"
            case .accessoryInline: "accessoryInline"
            case .accessoryRectangular: "accessoryRectangular"
            default:
                if #available(iOS 27.0, *), widget.family == .systemExtraLargePortrait {
                    "extraLargePortrait"
                } else {
                    "unknown"
                }
            }
        }
    }

    /// expo-localization's first locale's language code
    private static var deviceLocale: String {
        Locale.preferredLanguages.first.flatMap { Locale(identifier: $0).language.languageCode?.identifier } ?? "en"
    }

    private static var systemColorScheme: String {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        return switch scene?.screen.traitCollection.userInterfaceStyle {
        case .dark: "dark"
        case .light: "light"
        default: "unspecified"
        }
    }

    /// `PixelRatio.getFontScale()` as JS prints it: RN's multiplier for each content size category
    static func fontScale(_ category: UIContentSizeCategory) -> String {
        let scales: [UIContentSizeCategory: String] = [
            .extraSmall: "0.823", .small: "0.882", .medium: "0.941", .large: "1", .extraLarge: "1.118",
            .extraExtraLarge: "1.235", .extraExtraExtraLarge: "1.353", .accessibilityMedium: "1.786",
            .accessibilityLarge: "2.143", .accessibilityExtraLarge: "2.643", .accessibilityExtraExtraLarge: "3.143",
            .accessibilityExtraExtraExtraLarge: "3.571",
        ]
        return scales[category] ?? "1"
    }
}
