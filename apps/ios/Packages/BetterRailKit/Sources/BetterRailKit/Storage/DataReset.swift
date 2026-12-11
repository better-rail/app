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

    /// Every RN storage folder that exists. Throws when it can't tell, rather than taking an unreadable folder for none.
    public func existingDirectories() throws -> [URL] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: documents.path)
        } catch where Self.isMissing(error) {
            names = []
        }
        let preV2 = names.filter { $0.hasPrefix("R") && $0.contains("AsyncLocalStorage") }
            .map { documents.appending(path: $0) }
        return try ([asyncStorageDirectory] + preV2).filter { try Self.itemExists(at: $0) }
    }

    /// False only for an item confirmed missing
    static func itemExists(at url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch where isMissing(error) {
            return false
        }
    }

    static func isMissing(_ error: any Error) -> Bool {
        guard let error = error as? CocoaError else { return false }
        return error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile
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
/// A pending marker file is written before anything is erased and removed once every step succeeded, so an interrupted
/// reset finishes on the next launch: call `resumeIfInterrupted()` before the legacy import.
@MainActor
public final class DataReset {
    public static let markerName = "data-reset-pending"

    private let stores: [any PersistentStore]
    private let settings: SettingsStore
    private let bookkeeping: AppBookkeeping?
    private let marker: URL?
    private let legacy: LegacyStorageLocation
    private let cancelPendingImport: @MainActor () async -> Void
    private let didFinish: @MainActor () async throws -> Void
    private let cleanUp: @MainActor () async throws -> Void

    /// - Parameters:
    ///   - directory: where the pending marker is kept (the App Group container)
    ///   - cancelPendingImport: stops a legacy import in flight and marks it done, so it never runs again
    ///   - didFinish: runs once everything was erased, before the marker goes: releases what waited on the import
    ///     (`LegacyImportCoordinator.resetDidFinish`). A failure keeps the reset pending.
    ///   - cleanUp: the app's own part, run before anything is erased: end the live ride and its alarm (RN's
    ///     `resetRideStore`), reset analytics, sign out of vouchers
    public init(
        stores: [any PersistentStore], settings: SettingsStore, bookkeeping: AppBookkeeping? = nil, directory: URL?,
        legacy: LegacyStorageLocation = .app, cancelPendingImport: @escaping @MainActor () async -> Void,
        didFinish: @escaping @MainActor () async throws -> Void = {},
        cleanUp: @escaping @MainActor () async throws -> Void = {}
    ) {
        self.stores = stores
        self.settings = settings
        self.bookkeeping = bookkeeping
        self.marker = directory?.appending(path: Self.markerName)
        self.legacy = legacy
        self.cancelPendingImport = cancelPendingImport
        self.didFinish = didFinish
        self.cleanUp = cleanUp
    }

    /// Throws when the marker can't be checked
    public func isPending() throws -> Bool {
        guard let marker else { throw StoreError.unavailable }
        return try LegacyStorageLocation.itemExists(at: marker)
    }

    public func run() async throws {
        guard let marker else { throw StoreError.unavailable }
        // On disk before anything is erased; a failed write erases nothing
        try Data().write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // First, so nothing it imports lands after the erase
        await cancelPendingImport()

        var failed: [String] = []
        do { try await cleanUp() } catch { failed.append("cleanUp") }
        for store in stores {
            do { try await store.reset() } catch { failed.append(String(describing: type(of: store))) }
        }
        do { try await settings.reset() } catch { failed.append("settings") }
        bookkeeping?.reset()
        do {
            for directory in try legacy.existingDirectories() {
                do {
                    try FileManager.default.removeItem(at: directory)
                } catch {
                    if !LegacyStorageLocation.isMissing(error) { failed.append("legacy") }
                }
            }
        } catch {
            failed.append("legacy")
        }

        if failed.isEmpty {
            do { try await didFinish() } catch { failed.append("didFinish") }
        }
        guard failed.isEmpty else { throw DataResetError(failedSteps: failed) }
        try FileManager.default.removeItem(at: marker)
    }

    /// Finishes a reset the app was killed or failed in the middle of
    public func resumeIfInterrupted() async throws {
        guard try isPending() else { return }
        try await run()
    }
}
