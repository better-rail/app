import Foundation

/// posthog-ios 4.5.5's files (`PostHogStorage`): one per key in `Application Support/<bundle id>/<project token>/`, a
/// string stored as `{"<key>": value}`. Read while the SDK isn't set up, to load an opted-out rider's flags as the same
/// person and to drop what an opt-out mustn't upload.
public struct PostHogDiskStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public init?(projectToken: String, bundleId: String?) {
        guard let bundleId,
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        directory = support.appendingPathComponent(bundleId).appendingPathComponent(projectToken)
    }

    /// The upload queues (events with their `$set`s, replay, logs, AI) and the person and group properties the SDK
    /// keeps for flag requests and `$set` dedupe. The identity and the cached flags stay, so the person carries over.
    static let pendingAnalyticsKeys = [
        "posthog.queueFolder.uuid", "posthog.queueFolder", "posthog.queue.plist", "posthog.replayFolder.uuid",
        "posthog.replayFolder", "posthog.replayBufferFolder", "posthog.logsFolder", "posthog.aiFolder",
        "posthog.personPropertiesForFlags", "posthog.groupPropertiesForFlags", "posthog.personPropertiesHash",
    ]

    /// Deletes what an opt-out mustn't upload on a later launch. Run it while posthog-ios is stopped, or just before
    /// `close()`, whose flush then finds nothing.
    public func discardPendingAnalytics() {
        for key in Self.pendingAnalyticsKeys {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(key))
        }
    }

    /// The identity posthog-ios would use (`PostHogStorageManager`), seeding its files as its first setup does: the
    /// RN app's id (`bootstrapId`) becomes the anonymous id unless one exists, else a new one; the device id follows.
    public func identity(bootstrapId: String?) -> PostHogFlagsRequest.Identity {
        var anonymousId = string("posthog.anonymousId")
        if anonymousId == nil {
            let usable = bootstrapId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            let bootstrap = usable && bool("posthog.isIdentified") != true ? bootstrapId : nil
            let id = bootstrap ?? UUID().uuidString.lowercased()
            write(id, "posthog.anonymousId")
            anonymousId = id
        }
        let anonymous = anonymousId ?? ""
        let deviceId = string("posthog.deviceId") ?? {
            write(anonymous, "posthog.deviceId")
            return anonymous
        }()
        return PostHogFlagsRequest.Identity(
            distinctId: string("posthog.distinctId") ?? anonymous, anonymousId: anonymous, deviceId: deviceId)
    }

    private func value(_ key: String) -> Any? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(key)),
            let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        else { return nil }
        return (json as? [String: Any])?[key] ?? json
    }

    private func string(_ key: String) -> String? { value(key) as? String }

    private func bool(_ key: String) -> Bool? { value(key) as? Bool }

    private func write(_ string: String, _ key: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: [key: string]) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(key), options: .atomic)
    }
}
