import Foundation
import Testing

@testable import BetterRailKit

/// The opted-out flags request: only the allowlisted fields leave the device, and posthog-ios's files are discarded
/// without losing the person
struct PostHogFlagsRequestTests {
    let identity = PostHogFlagsRequest.Identity(distinctId: "person", anonymousId: "anon", deviceId: "device")

    @Test func theBodyCarriesOnlyTheIdentityAndAllowlistedProperties() throws {
        let body = PostHogFlagsRequest.body(
            projectToken: "phc_key", identity: identity,
            personProperties: [
                "$app_version": "3.0.0", "$os_version": "27.0", "$lib": "posthog-ios",
                "favorite_station": "3700", "$set": "x", "theme": "jerusalem",
            ])
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(
            Set(json.keys) == [
                "api_key", "distinct_id", "$anon_distinct_id", "$device_id", "groups", "person_properties",
            ])
        #expect(json["api_key"] as? String == "phc_key")
        #expect(json["distinct_id"] as? String == "person")
        #expect(json["$anon_distinct_id"] as? String == "anon")
        #expect(json["$device_id"] as? String == "device")
        #expect((json["groups"] as? [String: Any])?.isEmpty == true)
        #expect(
            json["person_properties"] as? [String: String] == [
                "$app_version": "3.0.0", "$os_version": "27.0", "$lib": "posthog-ios",
            ])
    }

    @Test func noAllowedPropertiesSendsNoPersonProperties() throws {
        let body = PostHogFlagsRequest.body(projectToken: "k", identity: identity, personProperties: ["city": "x"])
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["person_properties"] == nil)
    }

    @Test func aResponseReadsAsPostHogCachesIt() throws {
        let response = """
            {"flags": {
              "jerusalem-vouchers": {"key": "jerusalem-vouchers", "enabled": false,
                                     "metadata": {"payload": "\\"off\\""}},
              "force-app-update": {"key": "force-app-update", "enabled": true,
                                   "metadata": {"payload": "\\"3.0.1\\""}},
              "test": {"key": "test", "enabled": true, "variant": "b"},
              "broken": {"key": "broken", "enabled": true, "failed": true}
            }, "errorsWhileComputingFlags": false}
            """
        let snapshot = try #require(PostHogFlagsRequest.snapshot(from: Data(response.utf8), previous: .init()))
        #expect(
            snapshot.values == [
                "jerusalem-vouchers": .bool(false), "force-app-update": .bool(true), "test": .variant("b"),
            ])
        #expect(snapshot.payloads == ["force-app-update": "\"3.0.1\""])
        #expect(snapshot.isUpdateRequired(appVersion: "3.0.0"))
        #expect(!snapshot.vouchersEnabled)
    }

    @Test func aPartialResponseMergesAndAFailedOneKeepsTheLastFlags() throws {
        let previous = FeatureFlagSnapshot(
            loaded: true, values: ["a": .bool(true), "b": .bool(true)], payloads: ["a": "1", "b": "2"])
        let partial = #"{"flags": {"b": {"enabled": false}}, "errorsWhileComputingFlags": true}"#
        let merged = try #require(PostHogFlagsRequest.snapshot(from: Data(partial.utf8), previous: previous))
        #expect(merged.values == ["a": .bool(true), "b": .bool(false)])
        #expect(merged.payloads == ["a": "1"])

        let quotaLimited = #"{"quotaLimited": ["feature_flags"]}"#
        #expect(PostHogFlagsRequest.snapshot(from: Data(quotaLimited.utf8), previous: previous) == nil)
        #expect(PostHogFlagsRequest.snapshot(from: Data("<html>".utf8), previous: previous) == nil)
    }

    @Test func discardingDropsQueuesAndPersonPropertiesButKeepsTheIdentity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PostHogDiskStore(directory: directory)
        let seeded = store.identity(bootstrapId: "rn-id")
        let queue = directory.appendingPathComponent("posthog.queueFolder.uuid")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        try Data(#"{"event":"route_searched"}"#.utf8).write(to: queue.appendingPathComponent("1"))
        for key in ["posthog.personPropertiesForFlags", "posthog.personPropertiesHash", "posthog.enabledFeatureFlags"] {
            try Data("{}".utf8).write(to: directory.appendingPathComponent(key))
        }

        store.discardPendingAnalytics()

        let left = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        #expect(left == ["posthog.anonymousId", "posthog.deviceId", "posthog.enabledFeatureFlags"])
        #expect(store.identity(bootstrapId: "other") == seeded)
    }

    @Test func theIdentityFollowsPostHogsStorageManager() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PostHogDiskStore(directory: directory)
        // The RN id seeds a first launch; posthog-ios's own files win afterwards
        #expect(
            store.identity(bootstrapId: "rn-id")
                == .init(distinctId: "rn-id", anonymousId: "rn-id", deviceId: "rn-id"))
        try Data(#"{"posthog.distinctId":"identified"}"#.utf8)
            .write(to: directory.appendingPathComponent("posthog.distinctId"))
        #expect(
            store.identity(bootstrapId: nil)
                == .init(distinctId: "identified", anonymousId: "rn-id", deviceId: "rn-id"))

        // No RN id: a new one, kept for the next launch
        let fresh = PostHogDiskStore(directory: directory.appendingPathComponent("fresh"))
        let first = fresh.identity(bootstrapId: " ")
        #expect(!first.anonymousId.isEmpty && first.anonymousId != " ")
        #expect(fresh.identity(bootstrapId: "late") == first)
    }
}
