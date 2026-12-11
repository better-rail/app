import Foundation

/// Keeps the app running while work is in flight (`BackgroundTask` in `RNBetterRail.swift`).
public protocol BackgroundExecution: Sendable {
    func run<T: Sendable>(_ name: String, _ work: @Sendable () async -> T) async -> T
}

/// Runs the work as is: for tests and for processes that can't hold a background task.
public struct ForegroundExecution: BackgroundExecution {
    public init() {}

    public func run<T: Sendable>(_ name: String, _ work: @Sendable () async -> T) async -> T {
        await work()
    }
}

#if os(iOS) && canImport(UIKit)
import UIKit

/// A UIKit background task around the work, ended when it finishes or when iOS's time runs out.
@available(iOSApplicationExtension, unavailable)
public struct UIKitBackgroundExecution: BackgroundExecution {
    public init() {}

    public func run<T: Sendable>(_ name: String, _ work: @Sendable () async -> T) async -> T {
        let task = await BackgroundTask(name: name)
        let result = await work()
        await task.end()
        return result
    }
}

@available(iOSApplicationExtension, unavailable)
@MainActor
private final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    /// Safe to call more than once.
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif
