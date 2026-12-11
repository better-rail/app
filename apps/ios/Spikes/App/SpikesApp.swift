import SwiftUI
import UIKit

/// UIKit lifecycle, so the root controller can opt out of the iPhone Duo's vertical bar (iOS 27.1): on BR-Test's cover
/// panel it moves the status bar and every navigation bar item into a trailing strip, and the headers wouldn't show.
/// SwiftUI has no modifier for `preferredVerticalBarBehavior`.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let host = HorizontalBarsHostingController(rootView: SpikeRoot())
        StatusBar.host = host
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
    }
}

final class HorizontalBarsHostingController: UIHostingController<SpikeRoot> {
    @available(iOS 27.1, *)
    override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .disabled }

    override var preferredStatusBarStyle: UIStatusBarStyle { StatusBar.light ? .lightContent : .default }
}

/// Light status bar text over the route header's photo, as RN's `statusBar="light-content"`.
@MainActor
enum StatusBar {
    static weak var host: UIViewController?
    static var light = false {
        didSet { host?.setNeedsStatusBarAppearanceUpdate() }
    }
}

struct SpikeRoot: View {
    var body: some View {
        if SpikeConfig.spike == "language" {
            LanguageLabRoot()
        } else {
            HeadersRoot()
        }
    }
}

/// Launch arguments (`-spike headers -screen routeList -headerStyle B -theme telAviv -scheme dark -scrolled YES`).
enum SpikeConfig {
    private static var defaults: UserDefaults { .standard }

    static var spike: String { defaults.string(forKey: "spike") ?? "headers" }
    static var screen: MockScreen { MockScreen(rawValue: defaults.string(forKey: "screen") ?? "") ?? .planner }
    static var headerStyle: HeaderStyle { defaults.string(forKey: "headerStyle") == "B" ? .glass : .opaque }
    static var themeId: String { defaults.string(forKey: "theme") ?? "default" }
    static var scrolled: Bool { defaults.bool(forKey: "scrolled") }
    static var colorScheme: ColorScheme? {
        switch defaults.string(forKey: "scheme") {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }
}
