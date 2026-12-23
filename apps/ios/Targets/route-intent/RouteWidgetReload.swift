import Foundation
import WidgetKit

/// Extra reloads for the first moments after an app update, when the system may not have read the new build's App
/// Intents yet and so can't load a widget's stored stations. The stored stations are safe, only that reload is lost:
/// the system either fills in the default station (`RouteConfigurationIntent.lostItsStation`), or drops the reload
/// without calling the widget and tries again an hour later.
enum RouteWidgetReload {
    /// WidgetKit waits at least 5 minutes before a timeline's next reload, but does this one right away
    static func now() { once }

    /// Once per process, so a widget that keeps losing its station can't reload in a loop
    private static let once: Void = reload()

    /// Call when the widget extension starts: reloads once per installed build, when the system has had time to read it
    static func afterUpdate() {
        // The path is new with each installed build
        let build = Bundle.main.bundlePath
        guard UserDefaults.standard.string(forKey: "reloadedBuild") != build else { return }
        // Keeps the extension from being suspended during the wait. Runs on a background queue.
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Reload widgets after an update") { expired in
            if !expired { Thread.sleep(forTimeInterval: 3) }
            reload()
            // `reloadTimelines` returns before its message is sent. A reply to the next message means it arrived.
            let replied = DispatchSemaphore(value: 0)
            WidgetCenter.shared.getCurrentConfigurations { _ in
                UserDefaults.standard.set(build, forKey: "reloadedBuild")
                replied.signal()
            }
            if !expired { _ = replied.wait(timeout: .now() + 5) }
        }
    }

    private static func reload() { WidgetCenter.shared.reloadTimelines(ofKind: "BetterRailWidget") }
}
