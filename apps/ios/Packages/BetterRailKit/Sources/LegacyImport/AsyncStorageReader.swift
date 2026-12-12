import CryptoKit
import Foundation

/// The AsyncStorage values the import reads, by key. Values are as stored: JSON text (`appLanguage` is `"he"` with the
/// quotes).
public struct AsyncStorageValues: Sendable, Equatable {
    public var values: [String: String]
    /// Keys listed in the manifest whose own file couldn't be read, with the reason
    public var unreadableKeys: [String: String]

    public init(values: [String: String] = [:], unreadableKeys: [String: String] = [:]) {
        self.values = values
        self.unreadableKeys = unreadableKeys
    }

    func read(_ key: String) -> LegacyRead<String> {
        if let value = values[key] { return .present(value) }
        if let reason = unreadableKeys[key] { return .unreadable(reason: reason) }
        return .absent
    }
}

/// Reads the RN app's AsyncStorage files (`RNCAsyncStorage.mm`, 2.x) without changing them.
///
/// Small values sit in `manifest.json`; a `null` there means the value is in a sibling file named with the lowercase MD5
/// of the key. The store lives in `Application Support/<bundle id>/RCTAsyncLocalStorage_V1`; installs from before
/// AsyncStorage 1.2.2 that never ran a newer build still have it in `Documents`.
public struct AsyncStorageReader: Sendable {
    /// Every key the import reads
    public static let importedKeys: Set<String> = [
        "root", "appLanguage", "telemetry_disabled", "appInstallDate", "lastInAppReview", "device_last_sync",
        "posthog_user_properties", "posthog_user_properties_sent", "seenLiveAnnouncement", ".posthog-rn.json",
    ]

    static let directoryName = "RCTAsyncLocalStorage_V1"
    // Older layouts AsyncStorage migrates from, all in Documents
    static let legacyDirectoryNames = ["RCTAsyncLocalStorage_V1", "RNCAsyncLocalStorage_V1", "RCTAsyncLocalStorage"]

    public var applicationSupportDirectory: URL
    public var documentsDirectory: URL
    /// The RN app's; AsyncStorage keys its folder by `Bundle.main.bundleIdentifier`
    public var bundleIdentifier: String

    public init(applicationSupportDirectory: URL, documentsDirectory: URL, bundleIdentifier: String = "il.co.better-rail") {
        self.applicationSupportDirectory = applicationSupportDirectory
        self.documentsDirectory = documentsDirectory
        self.bundleIdentifier = bundleIdentifier
    }

    /// The app container's own folders
    public static func live(bundleIdentifier: String = "il.co.better-rail") -> AsyncStorageReader {
        AsyncStorageReader(
            applicationSupportDirectory: URL.applicationSupportDirectory,
            documentsDirectory: URL.documentsDirectory,
            bundleIdentifier: bundleIdentifier
        )
    }

    /// The folder AsyncStorage would open; absent when the RN app never wrote one. A path that can't be inspected is
    /// locked or unreadable, never missing: that could pick the stale Documents copy or read the store as empty.
    public func storageDirectory() -> LegacyRead<URL> {
        let current = applicationSupportDirectory.appending(path: bundleIdentifier, directoryHint: .isDirectory)
            .appending(path: Self.directoryName, directoryHint: .isDirectory)
        // AsyncStorage migrates from Documents only while this path doesn't exist, and leaves the old copy behind
        switch Self.info(current) {
        case .present(let info) where info.isDirectory: return .present(current)
        case .present: return .unreadable(reason: "\(Self.directoryName) isn't a folder")
        case .locked: return .locked
        case .unreadable(let reason): return .unreadable(reason: reason)
        case .absent: break
        }
        var newest: (url: URL, date: Date)?
        for name in Self.legacyDirectoryNames {
            let candidate = documentsDirectory.appending(path: name, directoryHint: .isDirectory)
            switch Self.info(candidate) {
            case .present(let info) where info.isDirectory: break
            case .present, .absent: continue
            case .locked: return .locked
            case .unreadable(let reason): return .unreadable(reason: reason)
            }
            // As AsyncStorage's migration does, the most recently written manifest wins
            let date: Date
            switch Self.info(candidate.appending(path: "manifest.json")) {
            case .present(let info): date = info.modified ?? .distantPast
            case .absent: date = .distantPast
            case .locked: return .locked
            case .unreadable(let reason): return .unreadable(reason: reason)
            }
            if newest.map({ date > $0.date }) ?? true { newest = (candidate, date) }
        }
        return newest.map { .present($0.url) } ?? .absent
    }

    public func read(keys: Set<String> = importedKeys) -> LegacyRead<AsyncStorageValues> {
        let directory: URL
        switch storageDirectory() {
        case .present(let url): directory = url
        case .absent: return .absent
        case .locked: return .locked
        case .unreadable(let reason): return .unreadable(reason: reason)
        }
        let manifestText: String
        switch readText(directory.appending(path: "manifest.json")) {
        case .present(let text): manifestText = text
        // A folder without a manifest is an empty store
        case .absent: return .absent
        case .locked: return .locked
        case .unreadable(let reason): return .unreadable(reason: "manifest: \(reason)")
        }
        guard let data = manifestText.data(using: .utf8),
            let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return .unreadable(reason: "manifest: not a JSON object") }

        var values = AsyncStorageValues()
        for key in keys {
            guard let entry = manifest[key] else { continue }
            if let inline = entry as? String {
                values.values[key] = inline
                continue
            }
            guard entry is NSNull else {
                values.unreadableKeys[key] = "manifest entry isn't a string"
                continue
            }
            switch readText(directory.appending(path: Self.fileName(forKey: key))) {
            case .present(let text): values.values[key] = text
            // The manifest says the value is there: a missing file is a damaged store, not an empty one
            case .absent: values.unreadableKeys[key] = "value file missing"
            case .locked: return .locked
            case .unreadable(let reason): values.unreadableKeys[key] = reason
            }
        }
        return .present(values)
    }

    /// The file a large value lives in: the lowercase MD5 of its key
    static func fileName(forKey key: String) -> String {
        Insecure.MD5.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func readText(_ url: URL) -> LegacyRead<String> {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            if Self.isProtectedDataError(error) { return .locked }
            if Self.isMissingFileError(error) { return .absent }
            return .unreadable(reason: (error as NSError).localizedDescription)
        }
        // AsyncStorage only accepts UTF-8 files
        guard let text = String(data: data, encoding: .utf8) else { return .unreadable(reason: "not UTF-8") }
        return .present(text)
    }

    /// A data-protected file read before first unlock fails with a permission error, never as missing.
    static func isProtectedDataError(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError { return true }
        if error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES)) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? any Error { return isProtectedDataError(underlying) }
        return false
    }

    private static func isMissingFileError(_ error: any Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSCocoaErrorDomain
            && (error.code == NSFileReadNoSuchFileError || error.code == NSFileNoSuchFileError))
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
    }

    private struct FileInfo: Sendable {
        var isDirectory: Bool
        var modified: Date?
    }

    /// Throwing, unlike `fileExists`, so a path that can't be inspected isn't taken for a missing one
    private static func info(_ url: URL) -> LegacyRead<FileInfo> {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
            return .present(
                FileInfo(
                    isDirectory: attributes[.type] as? FileAttributeType == .typeDirectory,
                    modified: attributes[.modificationDate] as? Date
                )
            )
        } catch {
            if isProtectedDataError(error) { return .locked }
            if isMissingFileError(error) { return .absent }
            return .unreadable(reason: (error as NSError).localizedDescription)
        }
    }
}
