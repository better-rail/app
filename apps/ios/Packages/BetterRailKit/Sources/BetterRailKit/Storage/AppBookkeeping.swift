import Foundation

/// RN's loose bookkeeping keys that no other store owns, in the App Group's defaults under RN's names:
/// `device_last_sync` (`device-sync.ts`), `posthog_user_properties[_sent]` (`posthog-user-properties.ts`),
/// `seenLiveAnnouncement`, and the RN app's PostHog identity (`.posthog-rn.json`) to seed posthog-ios with.
public struct AppBookkeeping: LastSyncStore, @unchecked Sendable {
    public enum Key {
        public static let deviceLastSync = "device_last_sync"
        public static let posthogUserProperties = "posthog_user_properties"
        public static let posthogUserPropertiesSent = "posthog_user_properties_sent"
        public static let seenLiveAnnouncement = "seenLiveAnnouncement"
        public static let legacyPostHogDistinctId = "legacyPostHogDistinctId"
        public static let legacyPostHogOptedOut = "legacyPostHogOptedOut"

        static let all = [
            deviceLastSync, posthogUserProperties, posthogUserPropertiesSent, seenLiveAnnouncement,
            legacyPostHogDistinctId, legacyPostHogOptedOut,
        ]
    }

    // UserDefaults is thread-safe
    private let defaults: UserDefaults

    /// - Parameter defaults: the App Group's suite (`AppGroup.defaults`)
    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public static func appGroup() -> AppBookkeeping? { AppGroup.defaults.map(AppBookkeeping.init) }

    // MARK: Device sync

    public func load() async -> String? { deviceLastSync }

    public func save(_ hash: String?) async {
        set(hash, Key.deviceLastSync)
    }

    public var deviceLastSync: String? { defaults.string(forKey: Key.deviceLastSync) }

    // MARK: Analytics

    public var posthogUserProperties: [String: String]? {
        defaults.dictionary(forKey: Key.posthogUserProperties) as? [String: String]
    }

    public var posthogUserPropertiesSent: [String: String]? {
        defaults.dictionary(forKey: Key.posthogUserPropertiesSent) as? [String: String]
    }

    public func setPosthogUserProperties(_ properties: [String: String]?, sent: [String: String]?) {
        set(properties, Key.posthogUserProperties)
        set(sent, Key.posthogUserPropertiesSent)
    }

    /// The RN app's PostHog `distinct_id`, so posthog-ios keeps the same person
    public var legacyPostHogDistinctId: String? { defaults.string(forKey: Key.legacyPostHogDistinctId) }
    /// The RN app's PostHog opt-out; nil when it had none
    public var legacyPostHogOptedOut: Bool? { defaults.object(forKey: Key.legacyPostHogOptedOut) as? Bool }

    public var seenLiveAnnouncement: Date? { defaults.object(forKey: Key.seenLiveAnnouncement) as? Date }

    // MARK: Legacy import

    /// RN's loose keys; a value the app already wrote natively stays.
    public func importLegacy(
        deviceLastSync: String?, posthogUserProperties: [String: String]?, posthogUserPropertiesSent: [String: String]?,
        seenLiveAnnouncement: Date?
    ) {
        fill(deviceLastSync, Key.deviceLastSync)
        fill(posthogUserProperties, Key.posthogUserProperties)
        fill(posthogUserPropertiesSent, Key.posthogUserPropertiesSent)
        fill(seenLiveAnnouncement, Key.seenLiveAnnouncement)
    }

    /// `.posthog-rn.json`'s identity and opt-out
    public func importLegacyPostHog(distinctId: String?, optedOut: Bool) {
        fill(distinctId, Key.legacyPostHogDistinctId)
        fill(optedOut, Key.legacyPostHogOptedOut)
    }

    /// "Delete all data": all of it goes, as Android's `DataReset` drops these flags
    public func reset() {
        for key in Key.all { defaults.removeObject(forKey: key) }
    }

    private func fill(_ value: Any?, _ key: String) {
        guard let value, defaults.object(forKey: key) == nil else { return }
        defaults.set(value, forKey: key)
    }

    private func set(_ value: Any?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
