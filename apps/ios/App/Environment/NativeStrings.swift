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

    private static var bundle: Bundle {
        guard let language = Localized.language,
            let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"), let bundle = Bundle(path: path)
        else { return .main }
        return bundle
    }
}
