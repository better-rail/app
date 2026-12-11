import Foundation

/// Where the RN app kept its AsyncStorage: `Library/Application Support/<bundle id>/RCTAsyncLocalStorage_V1/`, and
/// before v2 `Documents/R*AsyncLocalStorage*`.
public struct LegacyStorageLocation: Sendable {
    public var applicationSupport: URL
    public var documents: URL
    public var bundleIdentifier: String

    public init(applicationSupport: URL, documents: URL, bundleIdentifier: String = "il.co.better-rail") {
        self.applicationSupport = applicationSupport
        self.documents = documents
        self.bundleIdentifier = bundleIdentifier
    }

    public static var app: LegacyStorageLocation {
        LegacyStorageLocation(applicationSupport: .applicationSupportDirectory, documents: .documentsDirectory)
    }

    public var asyncStorageDirectory: URL {
        applicationSupport.appending(path: bundleIdentifier).appending(path: "RCTAsyncLocalStorage_V1")
    }

    /// Every RN storage folder that exists
    public func existingDirectories() -> [URL] {
        let fileManager = FileManager.default
        let preV2 = ((try? fileManager.contentsOfDirectory(atPath: documents.path)) ?? [])
            .filter { $0.hasPrefix("R") && $0.contains("AsyncLocalStorage") }
            .map { documents.appending(path: $0) }
        return ([asyncStorageDirectory] + preV2).filter { fileManager.fileExists(atPath: $0.path) }
    }
}

public struct DataResetError: Error, Sendable {
    /// The steps that failed; the reset stays pending for `resumeIfInterrupted()`
    public var failedSteps: [String]
}

/// "Delete all data" (RN's `clearAllData`, Android's `DataReset`): every native store and its file, the settings
/// except the telemetry choice and the language, and the RN app's AsyncStorage, so a delayed import or a rollback to
/// the RN build can't bring the data back. The Keychain device identity stays, as in RN.
///
/// A pending marker is written first and cleared once every step succeeded, so an interrupted reset finishes on the
/// next launch: call `resumeIfInterrupted()` before the legacy import.
@MainActor
public final class DataReset {
    public static let pendingKey = "dataResetPending"

    private let stores: [any PersistentStore]
    private let settings: SettingsStore
    private let defaults: UserDefaults
    private let legacy: LegacyStorageLocation
    private let cancelPendingImport: @MainActor () async -> Void
    private let cleanUp: @MainActor () async throws -> Void

    /// - Parameters:
    ///   - defaults: where the pending marker is kept (the App Group's suite)
    ///   - cancelPendingImport: stops a legacy import in flight and marks it done, so it never runs again
    ///   - cleanUp: the app's own part, run before anything is erased: end the live ride and its alarm (RN's
    ///     `resetRideStore`), reset analytics, sign out of vouchers
    public init(
        stores: [any PersistentStore], settings: SettingsStore, defaults: UserDefaults,
        legacy: LegacyStorageLocation = .app, cancelPendingImport: @escaping @MainActor () async -> Void,
        cleanUp: @escaping @MainActor () async throws -> Void = {}
    ) {
        self.stores = stores
        self.settings = settings
        self.defaults = defaults
        self.legacy = legacy
        self.cancelPendingImport = cancelPendingImport
        self.cleanUp = cleanUp
    }

    public var isPending: Bool { defaults.bool(forKey: Self.pendingKey) }

    public func run() async throws {
        defaults.set(true, forKey: Self.pendingKey)
        // First, so nothing it imports lands after the erase
        await cancelPendingImport()

        var failed: [String] = []
        do { try await cleanUp() } catch { failed.append("cleanUp") }
        for store in stores {
            do { try await store.reset() } catch { failed.append(String(describing: type(of: store))) }
        }
        settings.reset()
        for directory in legacy.existingDirectories() {
            do { try FileManager.default.removeItem(at: directory) } catch { failed.append("legacy") }
        }

        guard failed.isEmpty else { throw DataResetError(failedSteps: failed) }
        defaults.removeObject(forKey: Self.pendingKey)
    }

    /// Finishes a reset the app was killed or failed in the middle of
    public func resumeIfInterrupted() async throws {
        guard isPending else { return }
        try await run()
    }
}
