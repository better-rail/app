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
}
