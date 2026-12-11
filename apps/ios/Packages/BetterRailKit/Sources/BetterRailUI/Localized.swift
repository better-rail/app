import Foundation

/// Looks up the generated `Localizable.xcstrings` (this package's resource, so extensions resolve it too) by its RN key
/// path ("plan.leaveAt").
public enum Localized {
    /// The bundle holding the compiled catalog
    public static var bundle: Bundle { .module }

    /// A plain or interpolated string. Arguments go in the English string's placeholder order (`%{name}` became `%1$@`)
    /// and are passed as text, so numbers are safe: `string("routeDetails.carsCount", 3)`.
    public static func string(
        _ key: String, _ arguments: any CustomStringConvertible..., bundle: Bundle = Localized.bundle, locale: Locale = .current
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
    public static func plural(_ key: String, count: Int, bundle: Bundle = Localized.bundle, locale: Locale = .current) -> String {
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
