import BetterRailKit
import Foundation
@preconcurrency @_spi(PostHogInternal) import PostHog
import UIKit

/// posthog-ios with RN's settings (`services/analytics`): the EU host, no `$feature_flag_called` events, app lifecycle
/// events on (posthog-react-native's default), and no touch autocapture, screens, session replay, surveys or push
/// tracking. The project key is the `POSTHOG_API_KEY` build setting (RN's `EXPO_PUBLIC_POSTHOG_API_KEY`).
///
/// Opted out, the SDK doesn't run: its persistent queues would upload what was queued before the opt-out, and its flag
/// requests carry cached `$set`s. Its pending queues and person properties are discarded, and flags load through
/// `PostHogFlagsRequest` as the same person, as posthog-react-native still loads them opted out.
final class PostHogAnalytics: AnalyticsClient {
    static let host = URL(string: "https://eu.i.posthog.com")!

    var onFeatureFlags: (@MainActor (FeatureFlagSnapshot) -> Void)?
    private let apiKey: String?
    private var started = false
    private var sdkRunning = false
    private var bootstrapId: String?
    private var flags = FeatureFlagSnapshot()
    private var subscription: PostHogFeatureFlagsSubscription?
    private var flagsRequest: Task<Void, Never>?
    private var activeObserver: (any NSObjectProtocol)?

    init(apiKey: String? = Bundle.main.object(forInfoDictionaryKey: "BetterRailPostHogKey") as? String) {
        self.apiKey = apiKey.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var disk: PostHogDiskStore? {
        apiKey.flatMap { PostHogDiskStore(projectToken: $0, bundleId: Bundle.main.bundleIdentifier) }
    }

    func start(distinctId: String?, optedOut: Bool) -> Bool {
        guard !started else { return true }
        guard apiKey != nil else { return false }
        started = true
        bootstrapId = distinctId
        if optedOut { stopCapturing() } else { startSDK() }
        // A flags load that failed offline runs again when the app comes back, as posthog-ios retries its config
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.sdkRunning, !self.flags.loaded else { return }
                self.loadFlagsOnly()
            }
        }
        return true
    }

    private func startSDK() {
        guard let apiKey, !sdkRunning else { return }
        flagsRequest?.cancel()
        flagsRequest = nil
        let config = PostHogConfig(projectToken: apiKey, host: Self.host.absoluteString)
        config.sendFeatureFlagEvent = false
        config.captureScreenViews = false
        config.captureElementInteractions = false
        config.sessionReplay = false
        config.surveys = false
        config.capturePushNotificationSubscriptions = false
        config.capturePushNotificationOpened = false
        // Nothing here needs it, and it would wrap the app's notification delegate
        config.enableSwizzling = false
        // The RN app's anonymous id, so the person carries over; ignored once posthog-ios has its own
        if let bootstrapId, !bootstrapId.isEmpty { config.bootstrap = PostHogBootstrapConfig(anonymousId: bootstrapId) }
        // The Privacy switch is the consent store, and the SDK only runs opted in
        config.persistOptOut = false
        config.optOut = false
        PostHogSDK.shared.setup(config)
        sdkRunning = true
        subscription?.unsubscribe()
        subscription = PostHogSDK.shared.onFeatureFlags { [weak self] loaded in
            MainActor.assumeIsolated { self?.flagsLoaded(errorsLoading: loaded.errorsLoading) }
        }
    }

    /// Stops the SDK if it runs, after dropping what it had pending so `close()`'s flush finds nothing, and loads flags
    /// without it if none loaded yet
    private func stopCapturing() {
        if sdkRunning {
            PostHogSDK.shared.optOut()
            subscription?.unsubscribe()
            subscription = nil
        }
        disk?.discardPendingAnalytics()
        if sdkRunning {
            PostHogSDK.shared.close()
            sdkRunning = false
        }
        if !flags.loaded { loadFlagsOnly() }
    }

    private func loadFlagsOnly() {
        guard let apiKey, let disk, !sdkRunning, flagsRequest == nil else { return }
        let body = PostHogFlagsRequest.body(
            projectToken: apiKey, identity: disk.identity(bootstrapId: bootstrapId),
            personProperties: Self.defaultPersonProperties)
        let request = PostHogFlagsRequest.urlRequest(
            host: Self.host, body: body, userAgent: "\(postHogSdkName)/\(postHogVersion)")
        flagsRequest = Task { [weak self] in
            let response = try? await URLSession.shared.data(for: request)
            guard let self, !Task.isCancelled else { return }
            flagsRequest = nil
            guard !sdkRunning, let (data, urlResponse) = response,
                let status = (urlResponse as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
                let snapshot = PostHogFlagsRequest.snapshot(from: data, previous: flags)
            else { return }
            publish(snapshot)
        }
    }

    /// The properties posthog-react-native sends with its flag requests (`_setDefaultPersonPropertiesForFlags`), with
    /// posthog-ios's values (`PostHogContext`)
    private static var defaultPersonProperties: [String: String] {
        let info = Bundle.main.infoDictionary
        let device = UIDevice.current
        var properties = [
            "$os_name": device.systemName, "$os_version": device.systemVersion, "$lib": postHogSdkName,
            "$lib_version": postHogVersion,
        ]
        properties["$app_version"] = info?["CFBundleShortVersionString"] as? String
        properties["$app_build"] = info?["CFBundleVersion"] as? String
        properties["$app_namespace"] = Bundle.main.bundleIdentifier
        switch device.userInterfaceIdiom {
        case .phone: properties["$device_type"] = "Mobile"
        case .pad: properties["$device_type"] = "Tablet"
        default: break
        }
        return properties
    }

    func capture(_ event: String, properties: [String: any Sendable]) {
        let values: [String: Any]? = properties.isEmpty ? nil : properties.mapValues { $0 as Any }
        PostHogSDK.shared.capture(event, properties: values)
    }

    /// `trackPurchase`: `tip_purchased` with the product as RN sends it
    func trackPurchase(_ product: TipProduct) {
        let item: [String: any Sendable] = [
            "item_name": product.title, "item_id": product.id, "price": product.price, "quantity": 1,
        ]
        capture(
            "tip_purchased",
            properties: [
                "value": product.price, "currency": product.currency, "tax": 15,
                "items": [item],
            ])
    }

    func setPersonProperties(_ properties: [String: String]) {
        PostHogSDK.shared.setPersonProperties(userPropertiesToSet: properties)
    }

    func setOptedOut(_ optedOut: Bool) {
        guard started else { return }
        if optedOut { stopCapturing() } else { startSDK() }
    }

    func reset() {
        PostHogSDK.shared.reset()
    }

    /// A failed load that brought nothing keeps what was known, so a launch offline doesn't read as "every flag off";
    /// a load that answered replaces it, and a flag it lacks reads `false` from then on.
    private func flagsLoaded(errorsLoading: Bool) {
        let results = PostHogSDK.shared.getAllFeatureFlags() ?? []
        if errorsLoading, results.isEmpty { return }
        var values: [String: FeatureFlagValue] = [:]
        var payloads: [String: String] = [:]
        for result in results {
            values[result.key] = result.variant.map(FeatureFlagValue.variant) ?? .bool(result.enabled)
            // Only a flag that's on carries its payload, as `useFeatureFlagWithPayload`
            if result.enabled, let payload = result.payload, let json = PostHogFlagsRequest.encode(payload) {
                payloads[result.key] = json
            }
        }
        publish(FeatureFlagSnapshot(loaded: true, values: values, payloads: payloads))
    }

    private func publish(_ snapshot: FeatureFlagSnapshot) {
        guard snapshot != flags else { return }
        flags = snapshot
        onFeatureFlags?(snapshot)
    }
}
