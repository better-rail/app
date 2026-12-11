import BetterRailKit
import BetterRailUI
import Foundation
import SwiftUI

/// Resolves strings through the app language's `.lproj` inside BetterRailUI's bundle. `Bundle.localizedString` picks
/// its localization once per process, from `AppleLanguages` at launch; a language bundle doesn't depend on it.
enum LanguageBundle {
    static func bundle(for language: AppLanguage, in base: Bundle = Localized.bundle) -> Bundle {
        guard let path = base.path(forResource: language.rawValue, ofType: "lproj"), let bundle = Bundle(path: path) else {
            return base
        }
        return bundle
    }
}

extension AppLanguage {
    /// The language with the device's region, for formatting
    var locale: Locale {
        Locale(languageCode: Locale.LanguageCode(rawValue), languageRegion: Locale.autoupdatingCurrent.region)
    }

    var layoutDirection: LayoutDirection { isRightToLeft ? .rightToLeft : .leftToRight }

    /// The language this process launched in (the main bundle's first localization)
    static var launched: AppLanguage { AppLanguage(languageCode: Bundle.main.preferredLocalizations.first) }

    /// Whether times use AM/PM (`ClockFormat`'s English-only rule). RN's "device language" is expo-localization's
    /// first locale, i.e. `Locale.preferredLanguages`, which follows the app's own `AppleLanguages` (live, as the
    /// spike shows), so it matches what RN reads after its restart.
    var uses12HourClock: Bool {
        ClockFormat.uses12HourClock(
            appLanguage: self, deviceLanguageCode: Locale.preferredLanguages.first,
            deviceUses24HourClock: ClockFormat.deviceUses24HourClock())
    }
}

/// A string in the given language.
func L(_ key: String, _ language: AppLanguage) -> String {
    Localized.string(key, bundle: LanguageBundle.bundle(for: language))
}
