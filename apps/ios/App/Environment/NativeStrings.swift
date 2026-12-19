import BetterRailKit
import BetterRailUI
import Foundation

/// Strings only the native app has, from `App/Resources/Native.xcstrings`: the generator never writes that catalog,
/// which RN's i18n files don't feed. Looked up in the app language's `.lproj`, as `Localized` does, so an in-app
/// language switch applies without a restart.
enum NativeStrings {
    static func string(_ key: String, _ arguments: any CustomStringConvertible...) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: "Native")
        guard !arguments.isEmpty else { return format }
        return String(format: format, locale: Localized.locale, arguments: arguments.map { String(describing: $0) as NSString })
    }

    /// A string with plural forms for `count`, its only argument
    static func plural(_ key: String, _ count: Int) -> String {
        String(format: bundle.localizedString(forKey: key, value: nil, table: "Native"), locale: Localized.locale, count)
    }

    /// Kept left to right inside any text, so right-to-left text doesn't reorder a line number ("60א") or a time
    static func ltr(_ text: String) -> String { "\u{2066}\(text)\u{2069}" }

    private static var bundle: Bundle {
        guard let language = Localized.language,
            let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"), let bundle = Bundle(path: path)
        else { return .main }
        return bundle
    }
}
