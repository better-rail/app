import Foundation

/// The `/flags?v=2` request that loads an opted-out rider's flags without posthog-ios, whose setup would also start its
/// persistent upload queues and send cached person properties. Shaped like posthog-ios 4.5.5's `PostHogApi.flags`,
/// carrying only what posthog-react-native's request carries (`@posthog/core` `_flagsAsync`).
public enum PostHogFlagsRequest {
    public struct Identity: Sendable, Hashable {
        public var distinctId: String
        public var anonymousId: String
        public var deviceId: String

        public init(distinctId: String, anonymousId: String, deviceId: String) {
            self.distinctId = distinctId
            self.anonymousId = anonymousId
            self.deviceId = deviceId
        }
    }

    /// The only person properties sent: posthog-react-native's `_setDefaultPersonPropertiesForFlags` keys (app version,
    /// build and bundle id, OS name and version, device type) and the SDK's `$lib`/`$lib_version`. Nothing the app
    /// `$set`s (stations, theme, language, …) and none of the SDK's cached `$set`s leave the device.
    public static let allowedPersonProperties: Set<String> = [
        "$app_version", "$app_build", "$app_namespace", "$os_name", "$os_version", "$device_type", "$lib",
        "$lib_version",
    ]

    /// The JSON body: the project key, the distinct id with `$anon_distinct_id` and `$device_id` as RN sends them, no
    /// groups, and the allowed person properties
    public static func body(projectToken: String, identity: Identity, personProperties: [String: String]) -> Data {
        var body: [String: Any] = [
            "api_key": projectToken,
            "distinct_id": identity.distinctId,
            "$anon_distinct_id": identity.anonymousId,
            "$device_id": identity.deviceId,
            "groups": [String: String](),
        ]
        let allowed = personProperties.filter { allowedPersonProperties.contains($0.key) }
        if !allowed.isEmpty { body["person_properties"] = allowed }
        return (try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)) ?? Data()
    }

    public static func urlRequest(host: URL, body: Data, userAgent: String) -> URLRequest {
        var components = URLComponents(url: host.appendingPathComponent("flags"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "v", value: "2")]
        var request = URLRequest(url: components?.url ?? host, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = body
        return request
    }

    /// The flags a response brings, as posthog-ios caches them (`normalizeResponse`): a failed flag is skipped, a
    /// response with `errorsWhileComputingFlags` merges over `previous`, and only a flag that's on carries its payload.
    /// Nil when it brought nothing to use (no flags, quota limited), so the last known flags stay.
    public static func snapshot(from data: Data, previous: FeatureFlagSnapshot) -> FeatureFlagSnapshot? {
        guard let response = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let quota = response["quotaLimited"] as? [String], quota.contains("feature_flags") { return nil }
        guard let flags = response["flags"] as? [String: Any] else { return nil }
        var values: [String: FeatureFlagValue] = [:]
        var payloads: [String: String] = [:]
        for (key, entry) in flags {
            guard let flag = entry as? [String: Any], flag["failed"] as? Bool != true else { continue }
            let value: FeatureFlagValue
            if let variant = flag["variant"] as? String {
                value = .variant(variant)
            } else if let enabled = flag["enabled"] as? Bool {
                value = .bool(enabled)
            } else {
                continue
            }
            values[key] = value
            if isOn(value), let payload = (flag["metadata"] as? [String: Any])?["payload"],
                let json = payloadJSON(payload)
            {
                payloads[key] = json
            }
        }
        guard response["errorsWhileComputingFlags"] as? Bool == true else {
            return FeatureFlagSnapshot(loaded: true, values: values, payloads: payloads)
        }
        let merged = previous.values.merging(values) { _, new in new }
        let mergedPayloads = previous.payloads.merging(payloads) { _, new in new }.filter { key, _ in
            merged[key].map(isOn) ?? false
        }
        return FeatureFlagSnapshot(loaded: true, values: merged, payloads: mergedPayloads)
    }

    /// A payload's JSON text, as `FeatureFlagSnapshot` keeps it. The server sends a payload as JSON text, which
    /// posthog-ios decodes (`decodePayload`): text that isn't JSON has no payload.
    public static func payloadJSON(_ payload: Any) -> String? {
        var value = payload
        if let text = payload as? String {
            guard let decoded = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
            else { return nil }
            value = decoded
        }
        return encode(value)
    }

    /// A decoded payload's JSON text
    public static func encode(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject([value]),
            let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func isOn(_ value: FeatureFlagValue) -> Bool {
        switch value {
        case .bool(let enabled): enabled
        case .variant(let variant): !variant.isEmpty
        }
    }
}
