import Foundation

/// Looks up the app's generated `Localizable.xcstrings` by its RN key path ("plan.leaveAt"). Arguments are positional in
/// the English order (`%{name}` became `%1$@`); a plural's count is an `Int` (`%lld`).
public enum Localized {
    public static func string(_ key: String, _ arguments: any CVarArg..., bundle: Bundle = .main) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
        return arguments.isEmpty ? format : String(format: format, locale: .current, arguments: arguments)
    }
}
