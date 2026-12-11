import SwiftUI
import UIKit

/// UIKit lifecycle, so the root controller can opt out of the iPhone Duo's vertical bar (iOS 27.1): on BR-Test's cover
/// panel it moves the status bar and every navigation bar item into a trailing strip, and the headers wouldn't show.
/// SwiftUI has no modifier for `preferredVerticalBarBehavior`.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        if #available(iOS 27.1, *) { Self.disableVerticalBarEverywhere() }
        return true
    }

    /// Sheets, alerts and pushes are separate controllers that would bring the vertical bar back; the spike turns it
    /// off on every `UIViewController` (a subclass that overrides the property still wins).
    @available(iOS 27.1, *)
    private static func disableVerticalBarEverywhere() {
        let behavior = #selector(getter: UIViewController.preferredVerticalBarBehavior)
        let child = #selector(getter: UIViewController.childForPreferredVerticalBarBehavior)
        guard let behaviorMethod = class_getInstanceMethod(UIViewController.self, behavior),
            let childMethod = class_getInstanceMethod(UIViewController.self, child)
        else { return }
        let disabled: @convention(block) (AnyObject) -> Int = { _ in UIVerticalBarBehavior.disabled.rawValue }
        let noChild: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
        let disabledIMP = imp_implementationWithBlock(disabled)
        let noChildIMP = imp_implementationWithBlock(noChild)
        // The base class and every subclass that overrides either getter (navigation and presentation controllers)
        var count: UInt32 = 0
        guard let classes = objc_copyClassList(&count) else { return }
        // Read the list as raw pointers: subscripting it casts each entry, which traps on non-NSObject root classes
        let raw = UnsafeRawPointer(classes).assumingMemoryBound(to: UnsafeRawPointer.self)
        for index in 0..<Int(count) {
            let cls: AnyClass = unsafeBitCast(raw[index], to: AnyClass.self)
            guard ObjectIdentifier(cls) == ObjectIdentifier(UIViewController.self) || class_getSuperclass(cls).map({ isSubclass($0, of: UIViewController.self) }) == true
            else { continue }
            if implementsDirectly(cls, behavior) || ObjectIdentifier(cls) == ObjectIdentifier(UIViewController.self) {
                class_replaceMethod(cls, behavior, disabledIMP, method_getTypeEncoding(behaviorMethod))
            }
            if implementsDirectly(cls, child) || ObjectIdentifier(cls) == ObjectIdentifier(UIViewController.self) {
                class_replaceMethod(cls, child, noChildIMP, method_getTypeEncoding(childMethod))
            }
        }
    }

    private static func isSubclass(_ cls: AnyClass, of base: AnyClass) -> Bool {
        var current: AnyClass? = cls
        while let candidate = current {
            if ObjectIdentifier(candidate) == ObjectIdentifier(base) { return true }
            current = class_getSuperclass(candidate)
        }
        return false
    }

    private static func implementsDirectly(_ cls: AnyClass, _ selector: Selector) -> Bool {
        var count: UInt32 = 0
        guard let methods = class_copyMethodList(cls, &count) else { return false }
        defer { free(methods) }
        return (0..<Int(count)).contains { method_getName(methods[$0]) == selector }
    }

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
