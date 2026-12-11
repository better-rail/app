import Foundation

/// The `alarm` object the server adds to a push when the arrival time changed (`ArrivalAlarmPush` in
/// `targets/notification-service/ArrivalAlarm.swift`; built by `buildApnAlarmData` in apps/api `alarm-utils.ts`):
/// `{ rideId, alarmId, stops: [{ train, fireDate (Unix seconds) }], failedBody }`, beside `aps`.
public struct ArrivalAlarmPush: Sendable, Equatable {
    public let rideId: String
    public let alarmId: UUID
    /// Where each stop's alarm moves to, by train
    public let fireDates: [Int: Date]
    /// Replaces the notification body when the alarm couldn't be moved.
    public let failedBody: String?

    public init(rideId: String, alarmId: UUID, fireDates: [Int: Date], failedBody: String? = nil) {
        self.rideId = rideId
        self.alarmId = alarmId
        self.fireDates = fireDates
        self.failedBody = failedBody
    }

    /// A notification's `userInfo`; nil when it has no arrival-alarm move.
    public init?(userInfo: [AnyHashable: Any]) {
        guard let alarm = userInfo["alarm"] as? [String: Any],
            let rideId = alarm["rideId"] as? String,
            let alarmId = (alarm["alarmId"] as? String).flatMap(UUID.init(uuidString:)),
            let stops = alarm["stops"] as? [[String: Any]]
        else { return nil }

        let fireDates = stops.compactMap { stop -> (Int, Date)? in
            guard let train = (stop["train"] as? NSNumber)?.intValue,
                let fireDate = (stop["fireDate"] as? NSNumber)?.doubleValue
            else { return nil }
            return (train, Date(timeIntervalSince1970: fireDate))
        }

        self.rideId = rideId
        self.alarmId = alarmId
        self.fireDates = Dictionary(fireDates, uniquingKeysWith: { _, last in last })
        self.failedBody = alarm["failedBody"] as? String
    }
}
