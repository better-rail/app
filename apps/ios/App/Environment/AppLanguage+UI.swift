import BetterRailKit
import Foundation
import SwiftUI

extension AppLanguage {
    /// The language this process launched in (`AppleLanguages` at launch, through the main bundle's localizations)
    static var launched: AppLanguage { AppLanguage(languageCode: Bundle.main.preferredLocalizations.first) }

    /// The language with the device's region, for formatting
    var locale: Locale {
        Locale(languageCode: Locale.LanguageCode(rawValue), languageRegion: Locale.current.region)
    }

    var layoutDirection: LayoutDirection { isRightToLeft ? .rightToLeft : .leftToRight }

    /// `resolveUse12HourClock`. The device language is `Locale.preferredLanguages`, which follows the app's own
    /// `AppleLanguages`, as RN reads it after its restart.
    var uses12HourClock: Bool {
        ClockFormat.uses12HourClock(
            appLanguage: self, deviceLanguageCode: Locale.preferredLanguages.first,
            deviceUses24HourClock: ClockFormat.deviceUses24HourClock())
    }
}
