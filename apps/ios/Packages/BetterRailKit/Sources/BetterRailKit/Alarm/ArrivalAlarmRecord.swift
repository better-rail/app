import Foundation

// What the device keeps of the arrival alarm (`targets/notification-service/ArrivalAlarm.swift`). The app and the
// notification service extension share it through `arrival-alarm.json` in the App Group, and the Live Activity reads the
// stops' fire dates, so the Codable format must not change: dates are JSONEncoder's default (seconds since 2001), UUIDs
// uppercase strings, and nil optionals are left out.

public struct ArrivalAlarmStop: Codable, Equatable, Sendable {
    /// The train the rider gets off, by its index in the route. Pushes refer to stops by it.
    public let train: Int
    public let title: String
    public var fireDate: Date
    /// The AlarmKit alarm currently scheduled. Changes on every reschedule.
    public var systemAlarmId: UUID?

    public init(train: Int, title: String, fireDate: Date, systemAlarmId: UUID? = nil) {
        self.train = train
        self.title = title
        self.fireDate = fireDate
        self.systemAlarmId = systemAlarmId
    }
}

public struct ArrivalAlarmState: Codable, Equatable, Sendable {
    public let rideId: String
    /// Identifies the alarm the rider set; pushes carry it. A new lead time or new stops get a new id.
    public let alarmId: UUID
    /// Only shown on iOS 26.0, which still draws its own stop button.
    public let stopText: String
    /// One alarm for each stop the rider gets off: a transfer, the destination, or both
    public var stops: [ArrivalAlarmStop]
    /// An `ArrivalAlarmSound` id, kept so a move rings with the same sound. Nil (alarms set before) is the system's.
    public var sound: String?

    public init(rideId: String, alarmId: UUID, stopText: String, stops: [ArrivalAlarmStop], sound: String? = nil) {
        self.rideId = rideId
        self.alarmId = alarmId
        self.stopText = stopText
        self.stops = stops
        self.sound = sound
    }
}

/// An AlarmKit alarm that a schedule or a move claimed and hasn't saved yet.
public struct PendingSystemAlarm: Codable, Equatable, Sendable {
    /// Longer than a notification service extension may run, and than scheduling a few alarms takes.
    public static let lifetime: TimeInterval = 2 * 60

    public let id: UUID
    /// A schedule's claim stands until the rider sets or turns off the alarm again.
    public var intent: Int?
    /// A move's claim stands until the alarm it read changes.
    public var revision: Int?
    public var claimedAt: Date

    public init(id: UUID, intent: Int? = nil, revision: Int? = nil, claimedAt: Date) {
        self.id = id
        self.intent = intent
        self.revision = revision
        self.claimedAt = claimedAt
    }

    public func stands(in record: ArrivalAlarmRecord, at now: Date) -> Bool {
        (intent.map { $0 == record.intent } ?? true)
            && (revision.map { $0 == record.revision } ?? true)
            && now.timeIntervalSince(claimedAt) < Self.lifetime
    }
}

/// What's stored: the alarm, and what the app and the extension need to not undo each other's changes.
public struct ArrivalAlarmRecord: Codable, Equatable, Sendable {
    public var state: ArrivalAlarmState?
    /// Goes up whenever the rider sets or turns off the alarm.
    public var intent = 0
    /// Goes up whenever `state` changes.
    public var revision = 0
    public var pending: [PendingSystemAlarm] = []

    public init(state: ArrivalAlarmState? = nil, intent: Int = 0, revision: Int = 0, pending: [PendingSystemAlarm] = []) {
        self.state = state
        self.intent = intent
        self.revision = revision
        self.pending = pending
    }

    public var systemAlarmIds: [UUID] { state?.stops.compactMap(\.systemAlarmId) ?? [] }

    /// Whether every one of `ids` is claimed by a claim that still stands
    public func claims(_ ids: [UUID], at now: Date) -> Bool {
        ids.allSatisfy { id in pending.contains { $0.id == id && $0.stands(in: self, at: now) } }
    }
}

/// What became of a stop's alarm. The raw values are what `getArrivalAlarm` reported to JS.
public enum ArrivalAlarmStopStatus: String, Sendable {
    /// Waiting to ring
    case scheduled
    /// Ringing, or gone after its time. AlarmKit keeps no history, so that it rang is inferred.
    case rang
    /// Gone without ringing: alarms were turned off in Settings, or it was removed before its time.
    case missed
    /// AlarmKit couldn't say. Ask again later.
    case unknown
}

/// The sounds the alarm rings with (`arrival-alarm-sounds.ts`). The ringtones ship in the app bundle as
/// `alarm_<id>.caf`; AlarmKit plays a custom sound once and only takes one under 30 seconds, so the looping ones are
/// repeated into their file.
public enum ArrivalAlarmSound: String, CaseIterable, Sendable {
    /// The system's alarm sound
    case `default`
    case road, wedding, sleepy, snooze, morning, cancan, squeaky

    /// In the order the picker lists them
    public static let ringtones: [ArrivalAlarmSound] = [.road, .wedding, .sleepy, .snooze, .morning, .cancan, .squeaky]

    /// The file of a ringtone, or nil for the system's sound (and ids this build doesn't know)
    public static func fileName(for id: String?) -> String? {
        guard let id, let sound = ArrivalAlarmSound(rawValue: id), sound != .default else { return nil }
        return "alarm_\(id).caf"
    }
}
