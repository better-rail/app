import BetterRailKit
import Foundation
@_spi(PostHogInternal) import PostHog

/// posthog-ios with RN's settings (`services/analytics`): the EU host, no `$feature_flag_called` events, app lifecycle
/// events on (posthog-react-native's default), and no touch autocapture, screens, session replay, surveys or push
/// tracking. Opted out, it captures nothing (no events, `$set`s or integrations) but still loads remote config and
/// flags, as posthog-react-native. The project key is the `POSTHOG_API_KEY` build setting (RN's
/// `EXPO_PUBLIC_POSTHOG_API_KEY`).
final class PostHogAnalytics: AnalyticsClient {
    static let host = "https://eu.i.posthog.com"

    var onFeatureFlags: (@MainActor (FeatureFlagSnapshot) -> Void)?
    private let apiKey: String?
    private var started = false
    private var flags = FeatureFlagSnapshot()
    private var subscription: PostHogFeatureFlagsSubscription?

    init(apiKey: String? = Bundle.main.object(forInfoDictionaryKey: "BetterRailPostHogKey") as? String) {
        self.apiKey = apiKey.flatMap { $0.isEmpty ? nil : $0 }
    }

    func start(distinctId: String?, optedOut: Bool) -> Bool {
        guard !started else { return true }
        guard let apiKey else { return false }
        let config = PostHogConfig(projectToken: apiKey, host: Self.host)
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
        if let distinctId, !distinctId.isEmpty { config.bootstrap = PostHogBootstrapConfig(anonymousId: distinctId) }
        // The Privacy switch is the consent store: an opt-out posthog-ios saved on an earlier launch mustn't outrank it,
        // or its integrations could capture before `optOut()` runs
        config.persistOptOut = false
        config.optOut = optedOut
        PostHogSDK.shared.setup(config)
        started = true
        subscription = PostHogSDK.shared.onFeatureFlags { [weak self] loaded in
            MainActor.assumeIsolated { self?.flagsLoaded(errorsLoading: loaded.errorsLoading) }
        }
        return true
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
        if optedOut { PostHogSDK.shared.optOut() } else { PostHogSDK.shared.optIn() }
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
            if result.enabled, let payload = result.payload, let json = Self.json(payload) {
                payloads[result.key] = json
            }
        }
        let snapshot = FeatureFlagSnapshot(loaded: true, values: values, payloads: payloads)
        guard snapshot != flags else { return }
        flags = snapshot
        onFeatureFlags?(snapshot)
    }

    /// The payload's JSON text, as `FeatureFlagSnapshot` keeps it
    private static func json(_ payload: Any) -> String? {
        guard JSONSerialization.isValidJSONObject([payload]),
            let data = try? JSONSerialization.data(withJSONObject: payload, options: .fragmentsAllowed)
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
