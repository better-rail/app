import Foundation

/// When the app asks for an App Store review (`store-review-helpers.ts` and its callers).
public enum StoreReview {
    /// The write-review page (settings' "Rate us"); the in-app prompt is the fallback when it can't open
    public static let writeReviewURL = URL(
        string: "https://apps.apple.com/app/better-rail/id1562982976?action=write-review")!

    /// After the widget onboarding, only on a device that was never prompted there. Save `lastInAppReview` once the
    /// prompt was requested.
    public static func shouldPromptAfterWidgetOnboarding(lastInAppReview: Date?) -> Bool {
        lastInAppReview == nil
    }

    /// When a ride starts, with the count before this ride: RN checks `rideCount === 3` before the start increments
    /// it, so the prompt shows on the 4th ride.
    public static func shouldPromptOnRideStart(rideCountBeforeStart: Int) -> Bool {
        rideCountBeforeStart == 3
    }
}
