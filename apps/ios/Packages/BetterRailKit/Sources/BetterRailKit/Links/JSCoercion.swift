import Foundation

/// JavaScript's `Number(value)`, for payloads and links the RN app read that way. Non-numbers are NaN.
enum JSCoercion {
    static func number(_ text: some StringProtocol) -> Double {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Number("") is 0
        if trimmed.isEmpty { return 0 }
        return Double(trimmed) ?? .nan
    }

    static func number(fromAny value: Any?) -> Double {
        switch value {
        case nil: .nan
        case is NSNull: 0
        case let text as String: number(text)
        // Bools bridge to NSNumber too, as Number(true) is 1
        case let number as NSNumber: number.doubleValue
        default: .nan
        }
    }

    /// A link as `new URL()` reads it: characters a URL can't hold (spaces, Hebrew) are escaped, existing escapes kept.
    /// (`URL(string:)` would escape every "%" once it finds one invalid character.)
    static func url(_ text: String) -> URL? {
        let valid = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%"
        )
        return text.addingPercentEncoding(withAllowedCharacters: valid).flatMap {
            URL(string: $0, encodingInvalidCharacters: false)
        }
    }

    /// `form-urlencoded` decoding as `URLSearchParams` does it: "+" is a space, a bad escape stays as written.
    static func formDecode(_ text: some StringProtocol) -> String {
        let spaced = text.replacingOccurrences(of: "+", with: " ")
        return spaced.removingPercentEncoding ?? spaced
    }

    /// `URLSearchParams` serialization of one value.
    static func formEncode(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789*-._ ")
        let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
        return encoded.replacingOccurrences(of: " ", with: "+")
    }

    /// A query's values by name, decoded as `URLSearchParams.get` reads them: the first of a repeated name.
    static func firstQueryValues(of url: URL) -> [String: String] {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery else {
            return [:]
        }
        var values: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = formDecode(parts[0])
            if values[name] == nil { values[name] = parts.count > 1 ? formDecode(parts[1]) : "" }
        }
        return values
    }
}
