import Foundation

/// `arrival-alarm.json` in the App Group (`ArrivalAlarmStore` in `targets/notification-service/ArrivalAlarm.swift`), read
/// and saved under `arrival-alarm.lock`, a `flock` the app and the notification service extension share.
public struct ArrivalAlarmStore: Sendable {
    public enum StoreError: Error, Sendable {
        case unavailable
        /// The stored record can't be decoded
        case unreadable
    }

    public static let appGroup = "group.il.co.better-rail"
    /// Where builds before the store moved to a file kept the alarm, in the App Group's defaults
    public static let legacyKey = "arrivalAlarm"
    public static let fileName = "arrival-alarm.json"
    public static let lockName = "arrival-alarm.lock"

    /// Nil when the container isn't available
    public var directory: URL?
    /// The defaults suite holding `legacyKey`
    public var legacySuiteName: String

    public init(directory: URL?, legacySuiteName: String = Self.appGroup) {
        self.directory = directory
        self.legacySuiteName = legacySuiteName
    }

    /// The App Group container, shared by the app, the extension and the widget
    public static var appGroupStore: ArrivalAlarmStore {
        ArrivalAlarmStore(directory: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup))
    }

    public func load() -> ArrivalAlarmState? {
        try? update { $0.state }
    }

    /// Reads the record, lets `body` change it, and saves it, while no other process or task can.
    /// Keep `body` short and off AlarmKit: an app suspended while holding a lock in the app group is killed.
    /// Throws when the record can't be read rather than starting an empty one, which would make every alarm look
    /// unreferenced. `replacingUnreadable` starts one anyway, for a change that replaces the whole alarm.
    public func update<T>(replacingUnreadable: Bool = false, _ body: (inout ArrivalAlarmRecord) throws -> T) throws -> T {
        guard let directory else { throw StoreError.unavailable }
        let file = directory.appendingPathComponent(Self.fileName)

        // flock is held by this open file, so even two tasks in the same process wait for each other.
        let lock = open(directory.appendingPathComponent(Self.lockName).path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw StoreError.unavailable }
        defer { close(lock) }
        while flock(lock, LOCK_EX) != 0 {
            guard errno == EINTR else { throw StoreError.unavailable }
        }

        var record = ArrivalAlarmRecord()
        var migrated = false
        if FileManager.default.fileExists(atPath: file.path) {
            // A file that exists but can't be read, like one still protected before the first unlock, isn't an empty one.
            let stored = try Data(contentsOf: file)
            if let decoded = try? JSONDecoder().decode(ArrivalAlarmRecord.self, from: stored) {
                record = decoded
            } else if !replacingUnreadable {
                throw StoreError.unreadable
            }
        } else if let legacy = UserDefaults(suiteName: legacySuiteName)?.data(forKey: Self.legacyKey) {
            record.state = try? JSONDecoder().decode(ArrivalAlarmState.self, from: legacy)
            migrated = true
        }

        let original = record
        let result = try body(&record)

        if record != original || migrated {
            let data = try JSONEncoder().encode(record)
            // The extension runs while the phone is locked.
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if migrated {
            UserDefaults(suiteName: legacySuiteName)?.removeObject(forKey: Self.legacyKey)
        }
        return result
    }

    /// When the saved alarm rings next, or nil when there's none or every stop already rang (`SavedArrivalAlarm` in the
    /// widget). Only one ride runs at a time, and the alarm of an earlier one already rang, so there's no ride to match.
    public func nextFireDate(after now: Date) -> Date? {
        guard let directory,
            // Written atomically, so it reads whole without the store's lock, which a view shouldn't wait on.
            let data = try? Data(contentsOf: directory.appendingPathComponent(Self.fileName)),
            let record = try? JSONDecoder().decode(SavedRecord.self, from: data)
        else { return nil }

        return record.state?.stops.map(\.fireDate).filter { $0 > now }.min()
    }

    /// Only what the widget reads, so it decodes even a record this build can't fully read
    private struct SavedRecord: Decodable {
        struct State: Decodable { let stops: [Stop] }
        struct Stop: Decodable { let fireDate: Date }
        let state: State?
    }
}
