import Foundation

/// Typed reads over `JSONSerialization` output, strict about JSON types: a JSON `true` isn't the number 1.
enum LegacyJSON {
    struct Failure: Error {
        var reason: String
        init(_ reason: String) { self.reason = reason }
    }

    static func parse(_ text: String) -> Any? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// A plain AsyncStorage value is JSON (`"he"` with quotes); anything else is read as the raw text, as on Android.
    static func plain(_ text: String) -> Any {
        parse(text) ?? text
    }

    static func isNull(_ value: Any?) -> Bool {
        value == nil || value is NSNull
    }

    static func bool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    /// A whole number only
    static func int(_ value: Any?) -> Int? {
        number(value).flatMap { Int(exactly: $0) }
    }

    static func string(_ value: Any?) -> String? {
        value as? String
    }

    static func object(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    /// RN keeps station ids as strings ("3700"); older snapshots may hold numbers
    static func stationId(_ value: Any?) -> Int? {
        if let text = string(value) { return Int(text) }
        return int(value)
    }

    /// A list where losing entries loses the rider's data: absent or null is empty, any other non-list fails the store.
    static func strictArray(_ value: Any?, _ field: String) throws(Failure) -> [Any] {
        if isNull(value) { return [] }
        guard let array = value as? [Any] else { throw Failure("\(field) isn't a list") }
        return array
    }

    /// `new Date().toISOString()`
    static func isoDate(_ value: Any?) -> Date? {
        guard let text = string(value) else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
