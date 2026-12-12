#if DEBUG
import ActivityKit
import BetterRailActivity
import Foundation

/// A Live Activity on a sample ride, for checking the widget's views. It asks for no push token, so no ride reaches the
/// server; it ends with the app's other activities or from the lock screen.
enum DebugLiveActivity {
    static func start() {
        let route = ActivityRoute.sample()
        guard let state = try? route.currentState() else { return }
        _ = try? Activity.request(
            attributes: BetterRailActivityAttributes(activityStartDate: .now, route: route),
            content: ActivityContent(state: state, staleDate: nil), pushType: nil)
    }
}
#endif
