import AppIntents
import BetterRailKit
import TipKit
import UIKit
import UserNotifications

/// APNs, background pushes, notification taps and cold-launch quick actions, which SwiftUI's lifecycle doesn't deliver.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let environment = AppEnvironment.live()

    override init() {
        super.init()
        // Before any intent runs: Siri can launch the app just to perform one
        let environment = environment
        AppDependencyManager.shared.add(dependency: environment)
    }

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // First: a push-started activity's update token can arrive before any screen or the import
        environment.liveActivities.monitorLiveActivities()
        // Before launch returns, so a tap that launched the app is delivered
        UNUserNotificationCenter.current().delegate = self
        environment.launch()
        try? Tips.configure()
        return true
    }

    // MARK: Scenes

    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let item = options.shortcutItem {
            environment.receive(.shortcut(userInfo: item.userInfo.map { $0 as [String: Any] }))
        }
        // Info.plist's "Default Configuration", which RN declares too: UIKit saves the session by that name, so an RN
        // build installed over this one resolves it to RN's own scene delegate (apps/ios/QA/upgrade.md, B1)
        let configuration = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        // SwiftUI asks for this delegate on restored sessions too; the plist's SwiftUI one would recurse
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    // MARK: APNs

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        environment.pushTokens.didRegister(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        environment.pushTokens.didFail(error)
    }

    /// `content-available` pushes: the arrival-alarm fallback
    func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]
    ) async -> UIBackgroundFetchResult {
        await environment.handleBackgroundPush(ArrivalAlarmPush(userInfo: userInfo))
    }

    // MARK: Notifications

    // Completion handlers, not the `async` forms: those can call UIKit's handler off the main thread, and after a tap
    // that handler updates the app's snapshot, which crashes anywhere but on the main thread

    /// Only recurring ride reminders and station alerts show while the app is open (`shouldPresentNotification`,
    /// `shouldPresentAlert`)
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let payload = notification.request.content.userInfo
        let presents =
            RecurringRideReminder.shouldPresent(payload: payload) || StationAlertPush.shouldPresent(payload: payload)
        Task { @MainActor in
            completionHandler(presents ? [.banner, .list, .sound] : [])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let link = AppLink.notification(userInfo: response.notification.request.content.userInfo)
        Task { @MainActor in
            if let link { environment.receive(link) }
            completionHandler()
        }
    }
}

/// Quick actions tapped while the app runs. SwiftUI puts this delegate in the environment, where the root view hands
/// it the link handler.
final class SceneDelegate: NSObject, UIWindowSceneDelegate, ObservableObject {
    var onLink: (@MainActor (AppLink) -> Void)?

    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem
    ) async -> Bool {
        onLink?(.shortcut(userInfo: shortcutItem.userInfo.map { $0 as [String: Any] }))
        return true
    }
}
