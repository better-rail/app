import Foundation

/// The App Group every target shares: `group.il.co.better-rail` in the shipping app. A target names it in its Info.plist
/// (`BetterRailAppGroup`, from the `APP_GROUP_IDENTIFIER` build setting), so a side-by-side build gets its own group
/// instead of the installed app's data.
public enum AppGroup {
    public static let infoKey = "BetterRailAppGroup"
    public static let shipping = "group.il.co.better-rail"

    public static let identifier: String = {
        guard let name = Bundle.main.object(forInfoDictionaryKey: infoKey) as? String, !name.isEmpty else { return shipping }
        return name
    }()

    /// Nil when the entitlement is missing
    public static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    public static var defaults: UserDefaults? { UserDefaults(suiteName: identifier) }
}

/// A store file: its payload, the schema version it was written with, and whether the rider changed it in this app
/// (a legacy import must not overwrite such a store).
public struct StoreEnvelope<Payload: Codable>: Codable {
    public var schemaVersion: Int
    public var nativeEdited: Bool
    public var payload: Payload

    public init(schemaVersion: Int, nativeEdited: Bool, payload: Payload) {
        self.schemaVersion = schemaVersion
        self.nativeEdited = nativeEdited
        self.payload = payload
    }
}

public enum StoreError: Error, Sendable, Equatable {
    /// The file exists but can't be decoded, or a newer build wrote it. It's kept as is until an explicit reset.
    case unreadable
    /// The file can't be read right now (protected data before the first unlock, no App Group): load again later
    case unavailable
    case notLoaded
    /// "Delete all data" is erasing the store
    case resetting
    /// "Delete all data" ran in this process, so a pending import can't bring the data back
    case importClosed
}

/// What a legacy import did to a store
public enum ImportOutcome: Sendable, Equatable {
    case imported
    /// The rider changed the store natively; the import only added what the store never had
    case merged
    /// The rider changed the store natively and the import had nothing to add
    case keptNative
}

/// The current schema version of a file, and how to read the versions before it.
public struct StoreSchema<Payload: Codable & Sendable>: Sendable {
    public let version: Int
    /// Decodes a file an older build wrote (its whole contents, envelope included) by the version it was written with
    public let migrate: @Sendable (_ fromVersion: Int, _ data: Data) throws -> Payload

    public init(
        version: Int,
        migrate: @escaping @Sendable (Int, Data) throws -> Payload = { _, _ in throw StoreError.unreadable }
    ) {
        self.version = version
        self.migrate = migrate
    }
}

public enum StoredContents<Payload: Sendable>: Sendable {
    case missing
    case stored(Payload, nativeEdited: Bool)
}

/// One Codable file, read and written off the main actor, one operation at a time. Writes are atomic (a temporary
/// file renamed over the old one), so a crash leaves the old file or the new one, never a torn one.
public actor VersionedFile<Payload: Codable & Sendable> {
    /// Nil when the container isn't available
    public nonisolated let url: URL?
    private let schema: StoreSchema<Payload>

    public init(directory: URL?, name: String, schema: StoreSchema<Payload>) {
        self.url = directory?.appending(path: name)
        self.schema = schema
    }

    private struct Header: Decodable {
        var schemaVersion: Int
        var nativeEdited: Bool?
    }

    public func read() throws -> StoredContents<Payload> {
        guard let url else { throw StoreError.unavailable }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            // Exists but can't be opened, e.g. still protected: not the same as empty
            throw StoreError.unavailable
        }

        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw StoreError.unreadable }
        let payload: Payload
        if header.schemaVersion == schema.version {
            guard let envelope = try? decoder.decode(StoreEnvelope<Payload>.self, from: data) else {
                throw StoreError.unreadable
            }
            payload = envelope.payload
        } else if header.schemaVersion < schema.version,
            let migrated = try? schema.migrate(header.schemaVersion, data)
        {
            payload = migrated
        } else {
            // A newer build's file (a rollback) is left for that build
            throw StoreError.unreadable
        }
        return .stored(payload, nativeEdited: header.nativeEdited ?? false)
    }

    public func write(_ payload: Payload, nativeEdited: Bool) throws {
        guard let url else { throw StoreError.unavailable }
        let envelope = StoreEnvelope(schemaVersion: schema.version, nativeEdited: nativeEdited, payload: payload)
        let data = try JSONEncoder().encode(envelope)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Extensions and background launches read it while the phone is locked
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func remove() throws {
        guard let url else { throw StoreError.unavailable }
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {}
    }
}
