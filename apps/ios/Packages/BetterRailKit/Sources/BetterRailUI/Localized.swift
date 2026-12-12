import BetterRailKit
import Foundation
import Synchronization

/// Looks up the generated `Localizable.xcstrings` (this package's resource, so extensions resolve it too) by its RN key
/// path ("plan.leaveAt").
///
/// Lookups follow `language`, which the app sets from its own state: `Bundle.localizedString` fixes its localization
/// once per process, so an in-app language switch reads the language's `.lproj` bundle instead.
public enum Localized {
    private static let current = Mutex<AppLanguage?>(nil)

    /// The app's language; nil follows the language the process launched in
    public static var language: AppLanguage? {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }

    /// The bundle lookups read: the language's `.lproj` inside the package's bundle
    public static var bundle: Bundle { language.map(bundle(for:)) ?? .module }

    /// For formatting: the language with the device's region
    public static var locale: Locale {
        guard let language else { return .current }
        return Locale(languageCode: Locale.LanguageCode(language.rawValue), languageRegion: Locale.current.region)
    }

    public static func bundle(for language: AppLanguage) -> Bundle {
        // Every string reads it, so the path lookup runs once per language
        if let bundle = bundles.withLock({ $0[language] }) { return bundle }
        let bundle = Bundle.module.path(forResource: language.rawValue, ofType: "lproj").flatMap(Bundle.init(path:))
            ?? .module
        bundles.withLock { $0[language] = bundle }
        return bundle
    }

    private static let bundles = Mutex<[AppLanguage: Bundle]>([:])

    /// A plain or interpolated string. Arguments go in the English string's placeholder order (`%{name}` became `%1$@`)
    /// and are passed as text, so numbers are safe: `string("routeDetails.carsCount", 3)`.
    public static func string(
        _ key: String, _ arguments: any CustomStringConvertible..., bundle: Bundle = Localized.bundle,
        locale: Locale = Localized.locale
    ) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
        guard format.contains("%") else { return format }
        var texts = arguments.map { String(describing: $0) }
        // A missing argument would make %@ read garbage; show it empty instead
        let needed = placeholderCount(in: format)
        if texts.count < needed { texts += Array(repeating: "", count: needed - texts.count) }
        return String(format: format, locale: locale, arguments: texts.map { $0 as NSString })
    }

    /// A plural entry (`one`/`other` in the RN files); its only placeholder is the count (`%1$lld`).
    public static func plural(_ key: String, count: Int, bundle: Bundle = Localized.bundle, locale: Locale = Localized.locale)
        -> String
    {
        let format = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
        return String(format: format, locale: locale, arguments: [count])
    }

    private static func placeholderCount(in format: String) -> Int {
        var highest = 0
        var sequential = 0
        for match in format.matches(of: /%(?:(\d+)\$)?@/) {
            if let position = match.output.1.flatMap({ Int($0) }) {
                highest = max(highest, position)
            } else {
                sequential += 1
            }
        }
        return max(highest, sequential)
    }
}
