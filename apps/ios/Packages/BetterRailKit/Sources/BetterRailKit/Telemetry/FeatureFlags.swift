import Foundation

/// A flag's evaluation: on/off, or a multivariate flag's variant.
public enum FeatureFlagValue: Sendable, Hashable {
    case bool(Bool)
    case variant(String)
}

/// The flags PostHog sent last, as posthog-react-native's hooks read them. Before any arrive, every flag is unknown
/// (nil), which is not `false`; once a non-empty map loads, a flag it lacks reads `false`.
public struct FeatureFlagSnapshot: Sendable, Hashable {
    public static let jerusalemVouchers = "jerusalem-vouchers"
    public static let forceAppUpdate = "force-app-update"
    public static let showTrainInfoPrompt = "show-train-info-prompt"

    public var loaded: Bool
    public var values: [String: FeatureFlagValue]
    /// Each payload's JSON text, as PostHog stores it
    public var payloads: [String: String]

    public init(loaded: Bool = false, values: [String: FeatureFlagValue] = [:], payloads: [String: String] = [:]) {
        self.loaded = loaded
        self.values = values
        self.payloads = payloads
    }

    /// `getFeatureFlag`: nil until flags load, then `false` for a missing flag. An empty map reads as not loaded, as
    /// the SDK returns undefined for it.
    public func value(_ key: String) -> FeatureFlagValue? {
        loaded && !values.isEmpty ? values[key] ?? .bool(false) : nil
    }

    /// `useVouchersEnabled`: the Jerusalem vouchers kill switch is on unless the flag explicitly evaluates to false.
    public var vouchersEnabled: Bool { value(Self.jerusalemVouchers) != .bool(false) }

    /// `useForceUpdate`: the `force-app-update` payload is the lowest version that may run.
    public func isUpdateRequired(appVersion: String) -> Bool {
        guard let minimum = Self.stringPayload(json: payloads[Self.forceAppUpdate]), !minimum.isEmpty else {
            return false
        }
        return Self.isVersionBelow(appVersion, minimum)
    }

    /// posthog-react-native's payload parsing, for a payload the app wants as a string: a JSON string, or text that
    /// isn't JSON at all; nil for other JSON values.
    static func stringPayload(json: String?) -> String? {
        guard let json else { return nil }
        guard let value = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed) else {
            return json
        }
        return value as? String
    }

    /// `isVersionBelow`: dotted parts compared as `Number()`s, a missing part as 0; a part that isn't a number never
    /// decides (NaN compares false both ways).
    static func isVersionBelow(_ current: String, _ minimum: String) -> Bool {
        let currentParts = current.split(separator: ".", omittingEmptySubsequences: false).map(JSCoercion.number)
        let minimumParts = minimum.split(separator: ".", omittingEmptySubsequences: false).map(JSCoercion.number)
        for index in 0..<max(currentParts.count, minimumParts.count) {
            let c = index < currentParts.count ? currentParts[index] : 0
            let m = index < minimumParts.count ? minimumParts[index] : 0
            if c < m { return true }
            if c > m { return false }
        }
        return false
    }
}
